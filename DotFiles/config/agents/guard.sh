#!/usr/bin/perl
# -----------------------------------------------------------------------------
# guard.sh — Claude Code PreToolUse hook (matcher: Bash)
#
# Blocks shell commands that match the agents blocklist (the same list the
# toolshelf MCP `run` tool enforces). Exit 2 blocks the call; stderr is shown
# to Claude so it can explain or use request_component instead.
#
# Heredoc bodies (file content written with cat <<EOF etc.) are not matched,
# so writing docs that mention `brew install` is fine. A heredoc fed to a
# shell or interpreter (bash <<EOF, cat <<EOF | sh) is matched as code.
#
# Blocklist: $TOOLSHELF_BLOCKLIST or ~/.config/agents/blocklist.txt
# Host rules (this shell only; python/node/in-place edits blocked, changing
# docker commands ask): $TOOLSHELF_HOST_RULES or ~/.config/agents/host-rules.txt.
# AGENT_HOST_RULES=off skips the host rules on a full-access machine.
# Fails closed: a missing or unreadable rules file blocks every Bash command.
# Each block is logged to ~/.local/state/toolshelf/blocked.jsonl
# ($TOOLSHELF_STATE overrides); review with toolshelf_report.
# Deployed to ~/.config/agents/guard.sh. Design: Docs/AgentComponents.md
# -----------------------------------------------------------------------------
use strict;
use warnings;
use JSON::PP;

binmode(STDERR, ':encoding(UTF-8)');

my $blocklist = $ENV{TOOLSHELF_BLOCKLIST}
  || ($ENV{XDG_CONFIG_HOME} || "$ENV{HOME}/.config") . "/agents/blocklist.txt";

my $input = do { local $/; <STDIN> } // '';
my $event = eval { JSON::PP->new->utf8->decode($input) } // {};
my $cmd = eval { $event->{tool_input}{command} } // '';
exit 0 if $cmd eq '';

# One JSON line per blocked command, for toolshelf_report. Best effort: a
# logging failure never changes the decision.
sub record_block {
  my ($reason, $match) = @_;
  eval {
    my $dir = $ENV{TOOLSHELF_STATE}
      || ($ENV{XDG_STATE_HOME} || "$ENV{HOME}/.local/state") . "/toolshelf";
    mkdir $dir unless -d $dir;
    my @t = gmtime;
    my $rec = {
      ts      => sprintf('%04d-%02d-%02dT%02d:%02d:%02dZ', $t[5] + 1900, $t[4] + 1, @t[3, 2, 1, 0]),
      source  => 'guard',
      reason  => $reason,
      match   => $match,
      command => substr($cmd, 0, 2000),
      cwd     => $event->{cwd} // '',
      session => $event->{session_id} // '',
    };
    open(my $log, '>>', "$dir/blocked.jsonl") or die;
    print $log JSON::PP->new->utf8->canonical->encode($rec), "\n";
    close $log;
  };
}

# Drop heredoc bodies that are data, keep ones that are executed.
my $shell_rx = qr/(?:^|[\s;&|(`])(?:sh|bash|zsh|python3?|perl|ruby|node|eval|source|\.)(?:\s|$)|\|\s*(?:sudo\s+)?(?:sh|bash|zsh)\b/;
my @out;
my @lines = split /\n/, $cmd, -1;
for (my $i = 0; $i < @lines; $i++) {
  my $line = $lines[$i];
  push @out, $line;
  while ($line =~ /<<-?\s*(['"]?)(\w+)\1/g) {
    my $tag = $2;
    next if $line =~ $shell_rx;        # executed heredoc: keep its body
    my $j = $i + 1;
    $j++ while $j < @lines && $lines[$j] !~ /^\s*\Q$tag\E\s*$/;
    $i = $j;                           # skip body through terminator
    last;
  }
}
my $code = join "\n", @out;

open(my $fh, '<:encoding(UTF-8)', $blocklist) or do {
  print STDERR "toolshelf guard: blocklist $blocklist is missing; refusing Bash "
    . "commands until it is deployed (install_copy.sh deploy).\n";
  exit 2;
};

sub block {
  my ($reason, $match) = @_;
  record_block($reason, $match);
  print STDERR "Blocked by toolshelf guard: $reason.\n"
    . "Matched: $match\n"
    . "If it is really needed, ask the user to run it themselves. For a missing "
    . "tool version, use the toolshelf request_component tool.\n";
  exit 2;
}

while (my $line = <$fh>) {
  chomp $line;
  next if $line =~ /^\s*(#|$)/;
  my ($re, $reason) = split / ## /, $line, 2;
  $re =~ s/\s+$//;
  $reason //= 'blocked by policy';
  my $rx = eval { qr/$re/ } or next;
  block($reason, $&) if $code =~ $rx;
}
close $fh;

# --- host rules: this shell only (toolshelf run doesn't read them) ----------
# AGENT_HOST_RULES=off turns them off on a machine where the agent has full
# access. Why each rule exists: Docs/AgentComponents.md, "Host rules".
exit 0 if lc($ENV{AGENT_HOST_RULES} // '') eq 'off';

my $host_rules = $ENV{TOOLSHELF_HOST_RULES}
  || ($ENV{XDG_CONFIG_HOME} || "$ENV{HOME}/.config") . "/agents/host-rules.txt";
open(my $hf, '<:encoding(UTF-8)', $host_rules) or do {
  print STDERR "toolshelf guard: $host_rules is missing; refusing Bash commands "
    . "until it is deployed (install_copy.sh deploy), or set AGENT_HOST_RULES=off.\n";
  exit 2;
};

# Quoted strings are data here (commit messages, echo text): blank them.
# One left-to-right pass, so a ' inside "…" (or " inside '…') pairs correctly.
(my $host_code = $code) =~ s/('[^']*'|"(?:[^"\\]|\\.)*")/substr($1, 0, 1) x 2/ge;
# {CMD}: the start of a command, after any VAR=value / env / time … words.
my $cmd_start = '(?:^|[;&|(`\n]|\$\()\s*'
  . '(?:(?:[A-Za-z_]\w*=\S*|(?:\S*/)?env(?:\s+-\S+)*|time|command|exec|nohup|xargs(?:\s+-\S+)*)\s+)*';

my @ask;
while (my $line = <$hf>) {
  chomp $line;
  next if $line =~ /^\s*(#|$)/;
  my ($re, $reason) = split / ## /, $line, 2;
  $re =~ s/\s+$//;
  $reason //= 'blocked by policy';
  my $is_ask = $re =~ s/^ask://;
  $re =~ s/\{CMD\}/$cmd_start/g;
  my $rx = eval { qr/$re/m } or next;
  next unless $host_code =~ $rx;
  (my $m = $&) =~ s/^[\s;&|(`]+//;
  if ($is_ask) { push @ask, "$reason (matched: $m)"; next }
  block($reason, $m);
}
close $hf;

# ask: Claude Code shows the user a confirmation, even in auto mode.
if (@ask) {
  print JSON::PP->new->utf8->encode({ hookSpecificOutput => {
    hookEventName            => 'PreToolUse',
    permissionDecision       => 'ask',
    permissionDecisionReason => "toolshelf guard: $ask[0]",
  } }), "\n";
}
exit 0;
