#!/usr/bin/perl
# DotFiles/setup/agents-direct/agent-guard.pl in a home where the direct rules
# are deployed: tests/setup/setup-test.sh runs it.
#   HOME=<throwaway home> perl agent-guard-test.pl <cases file> <project folder in that home>
use strict; use warnings; use JSON::PP; use IPC::Open3; use Symbol 'gensym'; use File::Temp 'tempdir';
my ($cases, $cwd) = @ARGV;
my $H = $ENV{HOME};
my $guard = "$H/.config/agents/agent-guard.pl";
$ENV{TOOLSHELF_STATE} = tempdir(CLEANUP => 1);
my ($ok, $bad) = (0, 0);

sub say_result { my ($good, $what) = @_; $good ? $ok++ : $bad++; printf "%s %s\n", $good ? 'ok ' : 'XX ', $what }

sub ask_guard {
  my ($cli, $event) = @_;
  my $pid = open3(my $in, my $out, my $err = gensym, $guard, $cli);
  print $in ref $event ? encode_json($event) : $event; close $in;
  my $o = do { local $/; <$out> } // ''; my $e = do { local $/; <$err> } // '';
  waitpid $pid, 0;
  my $a = eval { decode_json($o) } or return "NO JSON (rc " . ($? >> 8) . ") $o$e";
  return "RC " . ($? >> 8) if $?;
  my $d = $a->{decision} // $a->{hookSpecificOutput}{permissionDecision} // '';
  my $why = $a->{reason} // $a->{hookSpecificOutput}{permissionDecisionReason} // '';
  return 'ASK', $why if $cli ne 'grok' && $d eq 'deny' && $why =~ /needs the user's yes/;   # these two can't ask
  return 'BLOCK', $why if $d eq 'deny' && length $why;
  return 'ASK', $why if $cli eq 'grok' && $d eq 'ask' && length $why;
  return 'PASS' if $o eq "{}\n";
  return "ODD $o";
}

my %TOOLS = (
  grok => { cmd => ['run_terminal_command', 'command'], read => ['read_file', 'target_file'], write => ['write', 'file_path'],
    list => ['list_dir', 'target_directory'], grep => ['grep', 'path'], other => ['todo_write', 'text'] },
  antigravity => { cmd => ['run_command', 'CommandLine'], read => ['read_file', 'Path'], write => ['edit_file', 'Path'],
    task => ['manage_task', 'Input'], other => ['send_message', 'Message'] },
  codex => { cmd => ['Bash', 'command'], shell => ['Bash', 'command'], read => ['view_image', 'path'], write => ['apply_patch', 'command'],
    other => ['update_plan', 'explanation'] },
);
sub event {
  my ($cli, $kind, $value) = @_;
  my $t = $TOOLS{$cli}{$kind} or return;
  $value = "*** Begin Patch\n*** Add File: ok.txt\n+x\n*** Update File: $value\n@@\n-a\n+b\n*** End Patch\n" if $t->[0] eq 'apply_patch';
  my $args = { $t->[1] => $value, description => 'see ~/.config/agents' };   # text that isn't a path must not matter
  return $cli eq 'grok' ? { hookEventName => 'pre_tool_use', toolName => $t->[0], toolInput => $args, cwd => $cwd, sessionId => 's' }
    : $cli eq 'codex' ? { hook_event_name => 'PreToolUse', tool_name => $t->[0], tool_input => $args, cwd => $cwd, session_id => 's' }
    : { hookEventName => 'PreToolUse', toolCall => { name => $t->[0], args => $args }, cwd => $cwd, conversationId => 's' };
}

my $tools = "$H/Components";
if (open my $c, '<', "$H/.config/dotfiles/device.conf") { while (<$c>) { ($tools = $1) =~ s/^~/$H/ if /^components_dir=(\S+)/ } }
open my $fh, '<', $cases or die $!;
while (<$fh>) {
  chomp; next if /^#|^\s*$/;
  my ($want, $kind, $value) = split /\t/, $_, 3;
  $value =~ s/\@HOME\@/$H/g; $value =~ s/\@TOOLS\@/$tools/g;
  for my $cli (sort keys %TOOLS) {
    my $e = event($cli, $kind, $value) or next;
    my ($got, $why) = ask_guard($cli, $e);
    say_result($got eq $want, sprintf('%-11s %-5s %-5s %-46.46s %s', $cli, $got, $kind, $value, $got eq $want ? '' : "wanted $want: " . ($why // '')));
  }
}

# whatever goes wrong is a deny
for my $cli (sort keys %TOOLS) {
  my $good = event($cli, 'cmd', 'npm test');
  say_result((ask_guard($cli, ''))[0] eq 'BLOCK', "$cli: an empty event is denied");
  say_result((ask_guard($cli, 'not json'))[0] eq 'BLOCK', "$cli: a broken event is denied");
  say_result((ask_guard($cli, { cwd => $cwd }))[0] eq 'BLOCK', "$cli: an event without a tool is denied");
  for my $f ('guard.sh', 'claude-push-guard.pl', 'blocklist.txt', 'claude-settings.json') {
    rename "$H/.config/agents/$f", "$H/.config/agents/$f.off" or die $!;
    my $e = $f eq 'claude-settings.json' ? event($cli, 'read', 'src/index.ts') : $good;
    say_result((ask_guard($cli, $e))[0] eq 'BLOCK', "$cli: without $f it denies");
    rename "$H/.config/agents/$f.off", "$H/.config/agents/$f" or die $!;
  }
  say_result((ask_guard($cli, $good))[0] eq 'PASS', "$cli: and passes again with them back");
}
my $cut = event('grok', 'cmd', 'npm test'); $cut->{toolInputTruncated} = JSON::PP::true;
say_result((ask_guard('grok', $cut))[0] eq 'BLOCK', 'grok: a cut-off command is denied');
for my $p (["*** Begin Patch\n*** Update File: a.txt\n*** Move to: .env\n*** End Patch", 'a move onto a secret file'], ["*** Begin Patch\n*** End Patch", 'a patch without files']) {
  my $e = event('codex', 'cmd', $p->[0]); $e->{tool_name} = 'apply_patch';
  say_result((ask_guard('codex', $e))[0] eq 'BLOCK', "codex: $p->[1] is denied");
}

print "$ok passed, $bad failed\n";
exit($bad ? 1 : 0);
