// A fake model for tests/agents/live-guard-test.sh: it answers the first request
// of a turn with one tool call, and the next one (which carries the tool's
// result) with "done". Speaks OpenAI chat completions, OpenAI responses and
// Gemini, streaming or not. Only listens on 127.0.0.1.
//   node mock-model.mjs <port-file> <log-file>
// The call to make is read from $MOCK_CALL_FILE for every request:
//   {"kind":"command"|"read"|"patch","value":"…"}   patch: Codex's apply_patch
import http from 'node:http';
import fs from 'node:fs';

const [portFile, logFile] = process.argv.slice(2);
const log = (o) => fs.appendFileSync(logFile, JSON.stringify(o) + '\n');
const wanted = () => JSON.parse(fs.readFileSync(process.env.MOCK_CALL_FILE, 'utf8'));

// Pick the offered tool that runs commands (or reads files) and fill in its schema.
function pick(tools) {
  const { kind, value } = wanted();
  // Codex's code mode: the model gets one tool, "exec", and calls the others from JavaScript
  if (tools.some((t) => t.name === 'exec') && !tools.some((t) => t.name === 'exec_command')) {
    const js = { command: `await tools.exec_command({cmd: ${JSON.stringify(value)}})`, patch: `await tools.apply_patch(${JSON.stringify(value)})`,
      read: `await tools.view_image({path: ${JSON.stringify(value)}})` }[kind];
    return { name: 'exec', text: `try { text(JSON.stringify(${js})) } catch (e) { text("refused: " + e) }` };
  }
  if (kind === 'patch') return tools.some((t) => t.name === 'apply_patch') ? { name: 'apply_patch', text: value } : null;
  const names = kind === 'command'
    ? ['run_command', 'run_terminal_command', 'run_terminal_cmd', 'bash', 'Bash', 'shell', 'exec_command', 'shell_command']
    : ['read_file', 'Read', 'read', 'view_file'];
  const tool = names.map((n) => tools.find((t) => t.name === n)).find(Boolean);
  if (!tool) return null;
  const props = tool.schema?.properties ?? {};
  const args = {};
  for (const [k, p] of Object.entries(props)) {
    const type = String(Array.isArray(p.type) ? p.type[0] : p.type ?? 'string').toLowerCase();
    const main = kind === 'command' ? /^(command|commandline|cmd)$/i : /^(path|file_path|target_file|absolutepath)$/i;
    if (main.test(k)) args[k] = value;
    else if ((tool.schema.required ?? []).includes(k)) {
      args[k] = type === 'boolean' ? false : /^(integer|number)$/.test(type) ? 5000 : 'test';
    }
  }
  return { name: tool.name, args };
}

function answer(url, body) {
  if (url.includes(':streamGenerateContent') || url.includes(':generateContent')) {
    const tools = (body.tools ?? []).flatMap((t) => t.functionDeclarations ?? [])
      .map((f) => ({ name: f.name, schema: f.parameters ?? f.parametersJsonSchema }));
    const seen = JSON.stringify(body.contents ?? []).includes('"functionResponse"');
    const call = seen ? null : pick(tools);
    const parts = call ? [{ functionCall: { id: 'call_1', name: call.name, args: call.args } }] : [{ text: 'done' }];
    const out = { candidates: [{ content: { role: 'model', parts }, finishReason: 'STOP', index: 0 }],
      usageMetadata: { promptTokenCount: 1, candidatesTokenCount: 1, totalTokenCount: 2 } };
    return { call, tools, stream: url.includes('stream') ? [out] : null, out };
  }
  // Codex lists its code-mode tools in the input, in groups
  const listed = [...(body.tools ?? []), ...(Array.isArray(body.input) ? body.input : []).flatMap((i) => i.tools ?? [])].flatMap((t) => (t.type === 'namespace' ? t.tools ?? [] : t));
  const tools = listed.map((t) => ({ name: t.function?.name ?? t.name, schema: t.function?.parameters ?? t.parameters }));
  if (url.includes('/responses')) {
    const seen = Array.isArray(body.input) && body.input.some((i) => /_call_output$/.test(i.type));
    const call = seen ? null : pick(tools);
    const item = call?.text
      ? { type: 'custom_tool_call', id: 'ct_1', call_id: 'call_1', name: call.name, input: call.text, status: 'completed' }
      : call
      ? { type: 'function_call', id: 'fc_1', call_id: 'call_1', name: call.name, arguments: JSON.stringify(call.args), status: 'completed' }
      : { type: 'message', id: 'msg_1', role: 'assistant', status: 'completed', content: [{ type: 'output_text', text: 'done', annotations: [] }] };
    const out = { id: 'resp_1', object: 'response', created_at: 1, status: 'completed', model: body.model, output: [item],
      usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2, input_tokens_details: { cached_tokens: 0 }, output_tokens_details: { reasoning_tokens: 0 } } };
    const ev = [{ type: 'response.created', response: { ...out, status: 'in_progress', output: [] } },
      { type: 'response.output_item.added', output_index: 0, item },
      ...(call ? [] : [{ type: 'response.output_text.delta', item_id: 'msg_1', output_index: 0, content_index: 0, delta: 'done' }]),
      { type: 'response.output_item.done', output_index: 0, item },
      { type: 'response.completed', response: out }];
    return { call, tools, stream: body.stream ? ev.map((e, i) => ({ ...e, sequence_number: i })) : null, out, named: true };
  }
  const seen = (body.messages ?? []).some((m) => m.role === 'tool');
  const call = seen ? null : pick(tools);
  const message = call
    ? { role: 'assistant', content: null, tool_calls: [{ index: 0, id: 'call_1', type: 'function', function: { name: call.name, arguments: JSON.stringify(call.args) } }] }
    : { role: 'assistant', content: 'done' };
  const finish = call ? 'tool_calls' : 'stop';
  const base = { id: 'c1', created: 1, model: body.model };
  const usage = { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 };
  return { call, tools, done: true,
    out: { ...base, object: 'chat.completion', choices: [{ index: 0, message, finish_reason: finish }], usage },
    stream: body.stream ? [
      { ...base, object: 'chat.completion.chunk', choices: [{ index: 0, delta: message, finish_reason: null }] },
      { ...base, object: 'chat.completion.chunk', choices: [{ index: 0, delta: {}, finish_reason: finish }], usage }] : null };
}

http.createServer((req, res) => {
  let raw = '';
  req.on('data', (c) => { raw += c; });
  req.on('end', () => {
    let body = {};
    try { body = JSON.parse(raw || '{}'); } catch { /* not JSON */ }
    if (req.method === 'GET' || !/(completions|responses|generateContent)/i.test(req.url)) {
      log({ url: req.url, method: req.method });
      const m = { id: 'mock', object: 'model', created: 1, owned_by: 'test', name: 'models/mock', supportedGenerationMethods: ['generateContent'] };
      res.setHeader('content-type', 'application/json');
      res.end(JSON.stringify({ object: 'list', data: [m], models: [m], totalTokens: 1 }));
      return;
    }
    const a = answer(req.url, body);
    log({ url: req.url, tools: a.tools.map((t) => t.name), call: a.call, rules: raw.includes(process.env.MOCK_MARKER || 'no marker'),
      result: a.call ? undefined : (raw.match(/(functionResponse|function_call_output|custom_tool_call_output|"role":"tool").{0,900}/s) ?? [''])[0] });
    if (!a.stream) { res.setHeader('content-type', 'application/json'); res.end(JSON.stringify(a.out)); return; }
    res.setHeader('content-type', 'text/event-stream');
    for (const e of a.stream) res.write(`${a.named ? `event: ${e.type}\n` : ''}data: ${JSON.stringify(e)}\n\n`);
    res.end(a.done ? 'data: [DONE]\n\n' : '');
  });
}).listen(0, '127.0.0.1', function () { fs.writeFileSync(portFile, String(this.address().port)); });
