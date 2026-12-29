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
my $tool = $event->{tool_name} // 'Bash';

# --- mode: bouncer (default) or guide --------------------------------------
# ~/.config/agents/mode, written only by the user's `toolshelf_mode` (agents
# can't edit ~/.config/agents, and the command itself is blocklisted):
#   mode=guide   until=<epoch>   project=<dir> (repeatable; none = all projects)
# In guide mode a rule's block or ask becomes "allowed and logged" for the
# morning report, except rules tagged [always] (secrets, the guardrails, sudo).
# Expired or unreadable means bouncer. Docs/AgentComponents.md, "Guide mode".
sub guide_active {
  my $f = $ENV{TOOLSHELF_MODE_FILE}
    || ($ENV{XDG_CONFIG_HOME} || "$ENV{HOME}/.config") . "/agents/mode";
  open(my $mf, '<', $f) or return 0;
  my (%m, @projects);
  while (<$mf>) {
    chomp;
    next unless /^\s*(\w+)\s*=\s*(.*?)\s*$/;
    if ($1 eq 'project') { push @projects, $2 } else { $m{$1} = $2 }
  }
  close $mf;
  return 0 unless ($m{mode} // '') eq 'guide' && ($m{until} // 0) =~ /^\d+$/ && $m{until} > time;
  return 1 unless @projects;
  my $cwd = $event->{cwd} // '';
  for my $p (@projects) { $p =~ s{/+$}{}; return 1 if $cwd eq $p || index($cwd, "$p/") == 0 }
  return 0;
}
my $guide = guide_active();

# Tells Claude Code to run the tool without asking (guide mode only).
sub allow_now {
  my ($why) = @_;
  print JSON::PP->new->utf8->encode({ hookSpecificOutput => {
    hookEventName => 'PreToolUse', permissionDecision => 'allow',
    permissionDecisionReason => "toolshelf guide mode: $why",
  } }), "\n";
  exit 0;
}

# toolshelf run (the hook's other matcher): the guard owns its approval, not a
# settings "ask" rule, because Claude Code lets an ask rule win over a hook's
# allow (2.1.341: guide mode still prompted). Bouncer mode: ask the user, even
# in auto mode. Guide mode: run without asking. toolshelf still checks and logs.
if ($tool ne 'Bash' && $tool ne 'Monitor') {   # Monitor runs shell commands too
  allow_now("$tool runs without asking; toolshelf checks and logs it") if $guide;
  if ($tool eq 'mcp__toolshelf__run') {
    print JSON::PP->new->utf8->encode({ hookSpecificOutput => {
      hookEventName => 'PreToolUse', permissionDecision => 'ask',
      permissionDecisionReason => "toolshelf guard: approve this toolshelf run (guide mode skips this question)",
    } }), "\n";
  }
  exit 0;
}
exit 0 if $cmd eq '';

# One JSON line per blocked command (or, in guide mode, per command that
# would have been blocked), for toolshelf_report and the guide-mode report.
# Best effort: a logging failure never changes the decision.
sub record_block {
  my ($reason, $match, $allowed) = @_;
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
      ($allowed ? (guide => JSON::PP::true, action => 'allowed') : ()),
    };
    open(my $log, '>>', "$dir/blocked.jsonl") or die;
    print $log JSON::PP->new->utf8->canonical->encode($rec), "\n";
    close $log;
  };
}
my $hint = 'If it is really needed, ask the user to run it themselves. For a missing '
  . 'tool version, use the toolshelf request_component tool.';   # a device's list can replace it: "#!hint <text>"
my @overridden;   # guide mode: [reason, match] of rules that would have applied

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
  my ($reason, $match, $always) = @_;
  record_block($reason, $match);
  print STDERR "Blocked by toolshelf guard: $reason.\n"
    . "Matched: $match\n"
    . ($guide && $always ? "(Guide mode is on, but it never relaxes this rule.)\n" : "")
    . "$hint\n";
  exit 2;
}

# A rule applies: block, or in guide mode note it and go on (unless [always]).
sub apply {
  my ($reason, $match, $always) = @_;
  if ($guide && !$always) { push @overridden, [$reason, $match]; return }
  block($reason, $match, $always);
}

while (my $line = <$fh>) {
  chomp $line;
  if ($line =~ /^#!hint\s+(.+)/) { $hint = $1; next }
  next if $line =~ /^\s*(#|$)/;
  my ($re, $reason) = split / ## /, $line, 2;
  $re =~ s/\s+$//;
  $reason //= 'blocked by policy';
  my $always = $reason =~ s/^\[always\]\s*//;
  my $rx = eval { qr/$re/ } or next;
  apply($reason, $&, $always) if $code =~ $rx;
}
close $fh;

# Guide mode, nothing [always] matched: log what would have applied, and
# allow the command either way, so Claude Code's own permission check (auto
# mode can still ask) never stops a night run. Commands no rule matched aren't
# logged here (Claude Code's telemetry has every command).
sub finish_guide {
  return unless $guide;
  if (@overridden) {
    record_block($_->[0], $_->[1], 1) for @overridden;
    allow_now("allowed and logged for the morning report: $overridden[0][0]");
  }
  allow_now("guide mode: runs without asking");
}

# --- host rules: this shell only (toolshelf run doesn't read them) ----------
# AGENT_HOST_RULES=off turns them off on a machine where the agent has full
# access. Why each rule exists: Docs/AgentComponents.md, "Host rules".
if (lc($ENV{AGENT_HOST_RULES} // '') eq 'off') { finish_guide(); exit 0 }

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

# {TOOLS}: this device's tool folder (setup's components_dir), in any spelling.
my $tools_dir = '~/Components';
if (open(my $df, '<', ($ENV{XDG_CONFIG_HOME} || "$ENV{HOME}/.config") . '/dotfiles/device.conf')) {
  while (<$df>) { $tools_dir = $1 if /^components_dir=(\S+)/ }
}
$tools_dir =~ s{^~(?=/)}{$ENV{HOME}};
my $tools_rx = '(?:\$\{?COMPONENTS\}?|' . (index($tools_dir, "$ENV{HOME}/") == 0
  ? '(?:~|\$\{?HOME\}?|' . quotemeta($ENV{HOME}) . ')' . quotemeta(substr($tools_dir, length $ENV{HOME}))
  : quotemeta($tools_dir)) . ')';

my @ask;
while (my $line = <$hf>) {
  chomp $line;
  next if $line =~ /^\s*(#|$)/;
  my ($re, $reason) = split / ## /, $line, 2;
  $re =~ s/\s+$//;
  $reason //= 'blocked by policy';
  my $is_ask = $re =~ s/^ask://;
  my $raw = $re =~ s/^raw://;          # match with quoted text left in
  $re =~ s/\{CMD\}/$cmd_start/g;
  $re =~ s/\{TOOLS\}/$tools_rx/g;
  my $rx = eval { qr/$re/m } or next;
  next unless ($raw ? $code : $host_code) =~ $rx;
  (my $m = $&) =~ s/^[\s;&|(`]+//;
  if ($guide) { push @overridden, [$reason, $m]; next }   # block or ask: noted
  if ($is_ask) { push @ask, "$reason (matched: $m)"; next }
  block($reason, $m);
}
close $hf;
finish_guide();

# ask: Claude Code shows the user a confirmation, even in auto mode.
if (@ask) {
  print JSON::PP->new->utf8->encode({ hookSpecificOutput => {
    hookEventName            => 'PreToolUse',
    permissionDecision       => 'ask',
    permissionDecisionReason => "toolshelf guard: $ask[0]",
  } }), "\n";
}
exit 0;
