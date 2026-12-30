#!/usr/bin/perl
# -----------------------------------------------------------------------------
# agent-guard.pl <grok|antigravity|codex>: the same guard for the Grok,
# Antigravity and Codex CLIs. Runs before every tool call:
#   grok         ~/.grok/hooks/dotfiles-guard.json
#   antigravity  ~/.gemini/config/hooks.json, "dotfiles-guard"
#   codex        ~/.codex/hooks.json (off until the user trusts it: /hooks)
#
# It keeps no rules of its own. It translates the event, asks the guards Claude
# Code uses, and answers in the CLI's own format:
#   shell commands  guard.sh (blocklist.txt, host-rules.txt) and, unless setup
#                   says agent_push=free, claude-push-guard.pl
#   file tools      the Read(…) and Edit(…) rules in claude-settings.json,
#                   also through a symlink or a "../" path
# Grok does run Claude Code's hooks by itself, but names its shell tool
# run_terminal_command, so guard.sh there takes it for some other tool.
#
# What Claude Code would ask about, Grok asks about too. Antigravity and Codex
# refuse: Antigravity skips the question when its approvals are off, and a Codex
# hook can't ask.
#
# Fails closed: whatever goes wrong here is a "deny". Antigravity and Codex run
# the tool when a hook crashes, so their hook line also prints a deny if this
# can't start.
# Tests: tests/agents/agent-guard-test.pl, and with the real CLIs and a fake
# model, tests/agents/live-guard-test.sh. Docs/Setup.md, "Agent rules".
# -----------------------------------------------------------------------------
use strict;
use warnings;
use Cwd ();
use File::Basename qw(dirname basename);
use File::Temp ();
use JSON::PP;

my $cli = $ARGV[0] // '';
my $json = JSON::PP->new->utf8->canonical;
my $dir = dirname(Cwd::abs_path($0) // $0);
my $home = $ENV{HOME} // '';

sub answer {
  my ($what, $why) = @_;
  $why =~ s/\s+/ /g if defined $why;
  # No "ask" for these two: with approvals off (always-proceed, --dangerously-
  # skip-permissions) agy 1.6.5 runs the tool even after "force_ask", and codex
  # 0.180.0 takes "ask" for a failed hook and runs it.
  if ($what eq 'ask' && $cli ne 'grok') {
    ($what, $why) = ('deny', "this needs the user's yes ($why). Ask them to run it themselves");
  }
  if ($cli eq 'codex' && $what ne 'allow') {
    print $json->encode({ hookSpecificOutput => { hookEventName => 'PreToolUse', permissionDecision => 'deny', permissionDecisionReason => $why } });
  } elsif ($what eq 'ask') {
    print $json->encode({ hookSpecificOutput => { hookEventName => 'PreToolUse', permissionDecision => 'ask', permissionDecisionReason => $why } });
  } else {
    print $json->encode($what eq 'allow' ? {} : { decision => 'deny', reason => $why });
  }
  print "\n";
  exit 0;
}

$SIG{ALRM} = sub { answer('deny', 'the agent guard took too long, so this was not run') };
alarm 8;

my @ask;
eval { check(); 1 } or do {
  my $err = $@ || 'unknown error';
  answer('deny', "the agent guard failed, so this was not run: $err");
};
@ask ? answer('ask', $ask[0]) : answer('allow');

sub check {
  my $e = $json->decode(do { local $/; <STDIN> } // '');
  my ($tool, $args, $session) =
      $cli eq 'grok'        ? ($e->{toolName}, $e->{toolInput}, $e->{sessionId})
    : $cli eq 'antigravity' ? ($e->{toolCall}{name}, $e->{toolCall}{args}, $e->{conversationId})
    : $cli eq 'codex'       ? ($e->{tool_name}, $e->{tool_input}, $e->{session_id})
    : die "usage: agent-guard.pl grok|antigravity|codex\n";
  die "no tool name in the event\n" unless defined $tool && length $tool;
  $args = {} unless ref $args eq 'HASH';
  answer('deny', 'this call is too long for the guard to read in full: split it up') if $e->{toolInputTruncated};
  my $cwd = $args->{Cwd} || $e->{cwd} || $home;

  if ($cli eq 'codex' && $tool eq 'apply_patch') {   # the files are named inside the patch
    my @files = ($args->{command} // '') =~ /^\s*\*\*\*\s*(?:(?:Add|Update|Delete)\s+File|Move\s+to):\s*(.+?)\s*$/mg;
    die "no file names in the patch\n" unless @files;
    return files($tool, { path => \@files }, $cwd);
  }
  # What is typed into a running shell (write_stdin) never reaches a Codex hook.
  answer('deny', "what is typed into an open shell can't be checked: give the command itself")
    if $cli eq 'codex' && $tool eq 'Bash'
    && ($args->{command} // '') =~ m{(?:^|[;&|\n])\s*(?:(?:exec|command|env)\s+)*(?:\S*/)?(?:ba|z|da|k|fi)?sh(?:\s+-(?:[il]+|-login|-norc|-noprofile|f))*\s*(?:$|[;&\n])};

  my $is_command;
  for my $k (sort keys %$args) {
    my $v = $args->{$k};
    next if ref $v || !defined $v;
    next unless $k =~ /^(?:command|commandline|cmd)$/i || $tool eq 'manage_task' && $k eq 'Input';
    $is_command = 1;
    commands($v, $cwd, $session);
  }
  files($tool, $args, $cwd) unless $is_command;
}

# --- shell commands: the guards Claude Code uses -----------------------------
sub commands {
  my ($cmd, $cwd, $session) = @_;
  my $event = $json->encode({ tool_name => 'Bash', tool_input => { command => $cmd }, cwd => $cwd, session_id => $session // '' });
  my @guards = ('guard.sh');
  push @guards, 'claude-push-guard.pl' unless setting('agent_push', 'guarded') eq 'free';
  for my $g (@guards) {
    my ($rc, $out, $err) = run_guard("$dir/$g", $event);
    if ($rc == 2) { $err =~ s/^toolshelf guard: //; answer('deny', $err || 'blocked by the agent rules') }
    die "$g ended with $rc: $err\n" if $rc != 0;
    next unless $out =~ /\S/;
    my $h = $json->decode($out)->{hookSpecificOutput} // {};
    answer('deny', $h->{permissionDecisionReason} // $g) if ($h->{permissionDecision} // '') eq 'deny';
    push @ask, $h->{permissionDecisionReason} // $g if ($h->{permissionDecision} // '') eq 'ask';
  }
}

sub run_guard {
  my ($path, $event) = @_;
  die "$path is missing\n" unless -x $path;
  my ($in, $out, $err) = map { File::Temp->new } 1 .. 3;
  print $in $event; close $in;
  my $pid = fork // die "can't fork\n";
  if (!$pid) {
    alarm 0;
    open(STDIN, '<', $in->filename) && open(STDOUT, '>', $out->filename) && open(STDERR, '>', $err->filename) or exec '/bin/false';
    { no warnings 'exec'; exec { $path } $path; }
    require POSIX; POSIX::_exit(127);
  }
  waitpid $pid, 0;
  my $rc = $? & 127 ? 128 + ($? & 127) : $? >> 8;
  return ($rc, map { open(my $fh, '<', $_->filename) or die "can't read a guard's answer\n"; local $/; scalar(<$fh>) // '' } $out, $err);
}

sub setting {
  my ($key, $default) = @_;
  my $f = ($ENV{XDG_CONFIG_HOME} || "$home/.config") . '/dotfiles/device.conf';
  open(my $fh, '<', $f) or return $default;
  while (<$fh>) { return $1 if /^\Q$key\E=(.*?)\s*$/ }
  return $default;
}

# --- file tools: the Read and Edit rules --------------------------------------
sub files {
  my ($tool, $args, $cwd) = @_;
  my $writes = $tool =~ /write|edit|replace|create|delete|remove|move|rename|patch/i;
  my $searches = $tool =~ /grep|search|glob|find/i;
  my @paths;
  for my $k (sort keys %$args) {
    next unless $k =~ /path|file|folder|dir(?:ectory)?$|^target$/i;
    push @paths, grep { defined && !ref && length } ref $args->{$k} eq 'ARRAY' ? @{ $args->{$k} } : $args->{$k};
  }
  push @paths, $cwd if $searches && !@paths && $tool !~ /web|tool/i;
  return unless @paths;

  my $rules = rules();
  for my $p (map { spellings($_, $cwd) } @paths) {
    for my $level ('deny', 'ask') {
      for my $r (@{ $rules->{$level} }) {
        # nobody writes to what they may not read
        next unless $r->{for} eq 'Read' || $writes;
        if ($p =~ $r->{rx}) {
          answer('deny', "the agent rules keep $p from agents ($r->{text})") if $level eq 'deny';
          push @ask, "this changes $p, which the agent rules ask about";
        } elsif ($searches && $level eq 'deny' && $r->{for} eq 'Read' && defined $r->{base} && ($p eq '/' || index($r->{base}, "$p/") == 0)) {
          push @ask, "a search in $p also reads $r->{base}, which the agent rules keep from agents: search a smaller folder";
        }
      }
    }
  }
}

# The path as named, tidied, and where it really leads.
sub spellings {
  my ($p, $cwd) = @_;
  $p =~ s{^file://(?:localhost)?(?=/)}{};
  $p =~ s{^(?:~|\$\{?HOME\}?)(?=/|$)}{$home};
  $p = "$cwd/$p" unless $p =~ m{^/};
  my @out;
  for my $part (split m{/+}, $p) {
    next if $part eq '' || $part eq '.';
    if ($part eq '..') { pop @out } else { push @out, $part }
  }
  my $tidy = '/' . join('/', @out);
  # the real path of the deepest folder that exists, plus the rest
  my ($have, @rest) = ($p);
  while (!-e $have && $have =~ m{/}) { unshift @rest, basename($have); my $up = dirname($have); last if $up eq $have; $have = $up }
  my $real = Cwd::abs_path($have);
  $real = join('/', $real eq '/' ? '' : $real, @rest) if defined $real;
  return defined $real && $real ne $tidy ? ($tidy, $real) : ($tidy);
}

sub rules {
  open(my $fh, '<', "$dir/claude-settings.json") or die "claude-settings.json is missing\n";
  my $p = $json->decode(do { local $/; <$fh> })->{permissions};
  my $tools = setting('components_dir', '~/Components');
  $tools =~ s{^~(?=/)}{$home};
  my %out = (deny => [], ask => []);
  for my $level (keys %out) {
    for my $text (@{ $p->{$level} // [] }) {
      my ($for, $glob) = $text =~ /^(Read|Edit)\((.+)\)$/ or next;
      $glob =~ s/\{components_dir\}/$tools/;
      $glob =~ s{^~(?=/)}{$home} or $glob =~ s{^//}{/};
      my $base = $glob =~ m{^(/[^*]+?)(?:/\*\*)?$} ? $1 : undef;
      my $rx = quotemeta $glob;
      $rx =~ s{^\\/\\\*\\\*\\/}{(?:/.*)?/};           # /**/name: at any depth
      $rx =~ s{\\/\\\*\\\*$}{(?:/.*)?};               # dir/**: the folder too
      $rx =~ s{\\/\\\*\\\*\\/}{/(?:.*/)?}g;
      $rx =~ s{\\\*\\\*}{.*}g;
      $rx =~ s{\\\*}{[^/]*}g;
      push @{ $out{$level} }, { for => $for, text => $text, base => $base, rx => $^O eq 'darwin' ? qr/^$rx$/i : qr/^$rx$/ };
    }
  }
  die "no Read rules in claude-settings.json\n" unless grep { $_->{for} eq 'Read' } @{ $out{deny} };
  return \%out;
}
