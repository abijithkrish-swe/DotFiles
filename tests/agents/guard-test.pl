#!/usr/bin/perl
# usage: guard-test.pl <guard> <cases-file>   (case lines: EXPECT<TAB>command, \n = newline)
#   EXPECT is PASS, BLOCK, ASK (the hook asks the user) or ALLOW (guide mode:
#   the hook allows it and logs it for the morning report).
#   A case may start with "tool=<name> " to send another tool than Bash
#   (e.g. tool=mcp__toolshelf__run), and "cwd=<dir> " to set the event's cwd.
#   guard-cases.txt tests blocklist.txt (shared with toolshelf): run it with
#   AGENT_HOST_RULES=off. host-cases.txt tests host-rules.txt. guide-cases.txt
#   runs with TOOLSHELF_MODE_FILE set (tests/agents/guide-test.sh).
# Blocks are logged to a temporary TOOLSHELF_STATE, never your real one; the
# test checks that every BLOCK wrote exactly one log line and every ALLOW at
# least one guide-mode line.
use strict; use warnings; use JSON::PP; use IPC::Open3; use Symbol 'gensym'; use File::Temp 'tempdir';
my ($guard, $cases) = @ARGV;
$ENV{TOOLSHELF_STATE} = tempdir(CLEANUP => 1);
open my $fh, '<', $cases or die $!;
my ($ok, $bad, $blocks, $allows) = (0, 0, 0, 0);
while (<$fh>) {
  chomp; next unless /\S/;
  my ($want, $cmd) = split /\t/, $_, 2;
  my $tool = $cmd =~ s/^tool=(\S+)\s+// ? $1 : 'Bash';
  my $cwd = $cmd =~ s/^cwd=(\S+)\s+// ? $1 : '/test';
  $cmd =~ s/\\n/\n/g;
  my $pid = open3(my $in, my $out, my $err = gensym, $guard);
  print $in encode_json({ tool_name => $tool, tool_input => { command => $cmd }, cwd => $cwd }); close $in;
  my $o = do { local $/; <$out> } // '';
  my $e = do { local $/; <$err> } // ''; waitpid $pid, 0; my $rc = $? >> 8;
  my $got = $rc == 2 ? 'BLOCK'
    : $o =~ /"permissionDecision":"ask"/ ? 'ASK'
    : $o =~ /"permissionDecision":"allow"/ ? 'ALLOW' : 'PASS';
  ($e) = $o =~ /"permissionDecisionReason":"toolshelf [^:]*: (.*?)"/ if $got eq 'ASK' || $got eq 'ALLOW';
  $blocks++ if $got eq 'BLOCK';
  # only allows that overrode a rule are logged (plain commands are just allowed)
  $allows++ if $got eq 'ALLOW' && $tool eq 'Bash' && $o =~ /allowed and logged/;
  my $mark = $got eq $want ? 'ok ' : 'XX '; $got eq $want ? $ok++ : $bad++;
  (my $show = ($tool eq 'Bash' ? '' : "[$tool] ") . $cmd) =~ s/\n/⏎/g;
  my ($why) = $e =~ /guard: (.*?)\.\n/;
  printf "%s %-5s %-62s %s\n", $mark, $got, substr($show, 0, 62), $got eq 'BLOCK' ? ($why // $e) : ($got eq 'ALLOW' ? $e : '');
}

# blocked.jsonl: one valid record per block; guide-mode records separately
my $log = "$ENV{TOOLSHELF_STATE}/blocked.jsonl";
my @recs = -e $log ? do { open my $l, '<', $log or die $!; map { decode_json($_) } <$l> } : ();
my @valid = grep { $_->{source} eq 'guard' && $_->{reason} && $_->{command} && $_->{cwd} } @recs;
my $logged = grep { !$_->{guide} } @valid;
my $guided = grep { $_->{guide} && ($_->{action} // '') eq 'allowed' } @valid;
if ($logged == $blocks) { $ok++; printf "ok  LOG   %d blocks logged to blocked.jsonl\n", $logged }
else { $bad++; printf "XX  LOG   %d blocks, but %d valid log records\n", $blocks, $logged }
if ($guided >= $allows) { $ok++; printf "ok  LOG   %d guide-mode allows logged (%d records)\n", $allows, $guided }
else { $bad++; printf "XX  LOG   %d guide-mode allows, but %d guide records\n", $allows, $guided }

print "\n$ok passed, $bad failed\n";
exit($bad ? 1 : 0);
