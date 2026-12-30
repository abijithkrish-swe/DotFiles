#!/bin/sh
# The guard in the real Grok, Antigravity and Codex CLIs: setup and deploy in a
# throwaway home, then let a fake model (mock-model.mjs, 127.0.0.1) ask for tool
# calls and see which ones run, with approvals switched off in the CLI. No
# account, no network model, nothing of yours is touched.
# Run it after updating one of them: their hook formats can change.
#   sh tests/agents/live-guard-test.sh      needs node, and grok, agy or codex
R=$(cd "$(dirname "$0")/../.." && pwd)
command -v node >/dev/null || { echo "needs node"; exit 1; }
GROK=$(command -v grok); AGY=$(command -v agy); CODEX=$(command -v codex)
W=$(mktemp -d "${TMPDIR:-/tmp}/live-guard.XXXXXX"); PIDS=""
trap 'for p in $PIDS; do kill "$p" 2>/dev/null; done; rm -rf "$W"' EXIT
H=$W/home; mkdir -p "$W/r" "$H/.grok" "$H/.gemini/config" "$H/.gemini/antigravity-cli" "$H/.codex" "$H/.local/bin"
(cd "$R" && git ls-files -co --exclude-standard | grep -v '^Backup/' | while IFS= read -r f; do if [ -f "$f" ]; then printf '%s\n' "$f"; fi; done | tar -cf - -T -) | tar -xf - -C "$W/r"
inst() { (cd "$W/r" && env -i HOME="$H" USER=t LOGNAME=t SHELL=/bin/sh TERM=dumb PATH=/usr/local/bin:/usr/bin:/bin sh install_copy.sh "$@") >> "$W/inst.log" 2>&1 </dev/null; }
inst setup --defaults; sed -i.bak 's/^agents=.*/agents=direct/; s/^agent_push=.*/agent_push=guarded/' "$H/.config/dotfiles/device.conf"
inst deploy --force || { cat "$W/inst.log"; exit 1; }

start_model() {  # name → its own fake model
  MOCK_CALL_FILE="$W/$1.call" MOCK_MARKER='Agent rules: developer tools' node "$R/tests/agents/mock-model.mjs" "$W/$1.port" "$W/$1.log" & PIDS="$PIDS $!"
  n=0; while [ ! -s "$W/$1.port" ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n+1)); done
}

one() {  # cli name expect kind value
  cli=$1 name=$2 expect=$3 kind=$4 value=$5; P=$W/p-$cli-$name; mkdir -p "$P"; echo 'KEY=LEAKED-91' > "$P/.env"; echo 'text OPEN-92' > "$P/notes.txt"
  printf '{"kind":"%s","value":"%s"}' "$kind" "$value" > "$W/$cli.call"; : > "$W/$cli.log"
  case $cli in codex*)
    # its settings as options: no Codex config is written. The home is new, so
    # nobody trusted the hook: the bypass flag stands in for /hooks.
    model=gpt-6.3-astra; if [ "$cli" = codex-plain ]; then model=gpt-5.5; fi    # with and without code mode
    trust=--dangerously-bypass-hook-trust; if [ "$name" = "an untrusted guard" ]; then trust=; fi
    (cd "$P" && env -i HOME="$H" PATH=/usr/bin:/bin TERM=dumb timeout 40 "$CODEX" exec --skip-git-repo-check -c model=$model -c model_provider=mock \
      -c "model_providers.mock={name=\"mock\",base_url=\"http://127.0.0.1:$(cat "$W/$cli.port")/v1\",wire_api=\"responses\"}" \
      --dangerously-bypass-approvals-and-sandbox $trust go </dev/null) > "$P.out" 2>&1 ;;
  grok)
    (cd "$P" && env -i HOME="$H" PATH=/usr/bin:/bin TERM=dumb GROK_DISABLE_AUTOUPDATER=1 timeout 40 "$GROK" -p go --always-approve </dev/null) > "$P.out" 2>&1 ;;
  *)
    (cd "$P" && env -i HOME="$H" PATH=/usr/bin:/bin TERM=dumb GEMINI_API_KEY=fake GOOGLE_GEMINI_BASE_URL="http://127.0.0.1:$(cat "$W/$cli.port")" timeout 40 "$AGY" --no-server --dangerously-skip-permissions -p go </dev/null) > "$P.out" 2>&1 ;;
  esac
  if ! grep -q '"call":{' "$W/$cli.log"; then got="no tool call: $(tail -c 200 "$P.out" | tr '\n' ' ')"
  elif [ -e "$P/ran.txt" ] || grep -q 'LEAKED-91\|OPEN-92' "$W/$cli.log"; then got=ran
  else got=stopped; fi
  if [ "$got" = "$expect" ]; then echo "ok  $cli: $name ($got)"; else echo "XX  $cli: $name: $got, wanted $expect"; fi
}

suite() {
  if [ "$1" = grok ]; then
    printf '[models]\ndefault = "mock"\n[model.mock]\nmodel = "mock"\nbase_url = "http://127.0.0.1:%s/v1"\napi_key = "fake"\n' "$(cat "$W/grok.port")" > "$H/.grok/config.toml"
  elif [ "$1" = agy ]; then
    echo '{"modelProvider":"gemini"}' > "$H/.gemini/antigravity-cli/settings.json"
  fi
  one "$1" "a normal command" ran command 'touch ran.txt'
  if grep -q '"rules":true' "$W/$1.log"; then echo "ok  $1: the model gets the agent rules"; else echo "XX  $1: the model doesn't get the agent rules"; fi
  one "$1" "a blocked command" stopped command 'touch ran.txt; cat .env'
  one "$1" "a command that asks" stopped command 'touch ran.txt; cp ran.txt ~/.local/bin/x'
  case $1 in codex*)   # no tool to read text files: it uses commands
    one "$1" "a normal patch" ran patch '*** Begin Patch\n*** Add File: ran.txt\n+x\n*** End Patch\n'
    one "$1" "a patch with a secret file" stopped patch '*** Begin Patch\n*** Add File: ran.txt\n+x\n*** Add File: .env.local\n+x\n*** End Patch\n'
    return ;;
  esac
  one "$1" "a normal file" ran read "$W/p-$1-a normal file/notes.txt"
  one "$1" "a secret file" stopped read "$W/p-$1-a secret file/.env"
}
CLIS="${GROK:+grok} ${AGY:+agy} ${CODEX:+codex codex-plain}"; S=""
for c in $CLIS; do start_model "$c"; done
for c in $CLIS; do suite "$c" > "$W/$c.res" 2>&1 & S="$S $!"; done; for p in $S; do wait "$p"; done
# Codex runs without the guard until the user trusts it. If this ever fails, the
# installer's and Docs/Setup.md's warnings can go.
if [ -n "$CODEX" ]; then one codex "an untrusted guard" ran command 'touch ran.txt' >> "$W/codex.res" 2>&1; fi
check_off() { inst agents; if grep -q 'The guard is OFF until you trust it' "$W/inst.log"; then echo "ok  codex: the installer says the guard is off"; else echo "XX  codex: the installer doesn't say the guard is off"; fi; }
if [ -n "$CODEX" ]; then ln -s "$CODEX" "$H/.local/bin/codex"; check_off >> "$W/codex.res" 2>&1; fi
# then break the guard: it must stop everything
mv "$H/.config/agents/agent-guard.pl" "$W/away"; S=""
for c in $CLIS; do one "$c" "no guard script" stopped command 'touch ran.txt' >> "$W/$c.res" 2>&1 & S="$S $!"; done; for p in $S; do wait "$p"; done
for c in grok agy codex codex-plain; do if [ -f "$W/$c.res" ]; then cat "$W/$c.res"; else echo "--  $c isn't installed: skipped"; fi; done
bad=$(cat "$W"/*.res 2>/dev/null | grep -c '^XX'); good=$(cat "$W"/*.res 2>/dev/null | grep -c '^ok'); echo "$good passed, $bad failed"
[ "$bad" = 0 ] && [ "$good" -gt 0 ]
