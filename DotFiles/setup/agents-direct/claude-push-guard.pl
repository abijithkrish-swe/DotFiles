#!/usr/bin/perl
# -----------------------------------------------------------------------------
# claude-push-guard.pl — Claude Code PreToolUse hook (Bash, Monitor) for `git push`
#
#   pushes to feature branches, dry runs, tags   run without asking
#   a push to main or master (an approved merge) asks the user, every time
#   force pushes, deleting remote branches       blocked
#
# A regex can't do this: a plain `git push` on main pushes main. So this splits
# the command into simple commands, follows `cd`, `git -C` and `git switch`,
# looks into $(…) and `bash -c`, knows the shell's push aliases (gp, push,
# gpf …; an agent's shell loads them) and git aliases, and reads the current
# branch. When it can't tell the target, it asks.
# It sees commands, not what scripts do inside. Branch protection on GitHub is
# the rule that holds everywhere.
#
# Runs next to guard.sh; Claude Code takes the strictest answer. Decisions are
# logged like guard.sh's, to ~/.local/state/toolshelf/blocked.jsonl.
# Deployed to ~/.config/agents/. Test: sh tests/setup/setup-test.sh
# -----------------------------------------------------------------------------
use strict;
use warnings;
use JSON::PP;

my $input = do { local $/; <STDIN> } // '';
my $event = eval { JSON::PP->new->utf8->decode($input) } // {};
my $cmd = eval { $event->{tool_input}{command} } // '';
exit 0 unless $cmd =~ /git|push|\bgg?[a-z]/;

my $PROTECTED = qr/^(?:main|master)$/;
my $SUB = "\x01";                    # stands for the output of $(…) in a word
my $CURSUB = "\x02";                 # … when that output is the current branch
my (@block, @ask);

# Aliases and oh-my-zsh functions that push. '-' pushes nothing.
my %ALIAS = (
  'push' => 'git push -f', 'gp' => 'git push', 'gpv' => 'git push', 'gpd' => 'git push -n',
  'gpu' => 'git push upstream', 'gpoat' => 'git push origin --all', 'gpod' => 'git push origin --delete',
  'gpsup' => 'git push origin HEAD', 'ggpush' => 'git push origin HEAD', 'ggp' => 'git push origin',
  'ggpnp' => 'git push origin',
  map { $_ => 'git push -f' } ('gpf', 'gpf!', 'gpsupf', 'ggf', 'ggfl'),
);

sub git_out {
  my ($dir, @args) = @_;
  my $pid = open(my $fh, '-|') // return undef;
  if (!$pid) {
    open(STDERR, '>', '/dev/null');
    exec('git', '-C', $dir, @args) or exit 127;
  }
  my $out = do { local $/; <$fh> } // '';
  close $fh or return undef;
  $out =~ s/\s+$//;
  return $out;
}

# Drop heredoc bodies that are data (commit messages, files), as guard.sh does.
my $shell_rx = qr/(?:^|[\s;&|(`])(?:sh|bash|zsh|eval)(?:\s|$)/;
sub strip_heredocs {
  my @lines = split /\n/, $_[0], -1;
  my @out;
  for (my $i = 0; $i < @lines; $i++) {
    push @out, $lines[$i];
    if ($lines[$i] =~ /<<-?\s*(['"]?)(\w+)\1/ && $lines[$i] !~ $shell_rx) {
      my $tag = $2;
      my $j = $i + 1;
      $j++ while $j < @lines && $lines[$j] !~ /^\s*\Q$tag\E\s*$/;
      $i = $j;
    }
  }
  return join "\n", @out;
}

# Index just after the ) that closes a $( opened before $i.
sub close_paren {
  my ($s, $i) = @_;
  my $depth = 1;
  while ($i < length $s) {
    my $c = substr($s, $i, 1);
    if ($c eq '\\') { $i += 2; next }
    if ($c eq "'") { my $e = index($s, "'", $i + 1); $i = $e < 0 ? length $s : $e + 1; next }
    if ($c eq '(') { $depth++ }
    if ($c eq ')' && --$depth == 0) { return $i + 1 }
    $i++;
  }
  return length $s;
}

# Text of a command substitution: check it, and return its placeholder.
sub substitution {
  my ($inner, $st) = @_;
  run_text($inner, { %$st });
  return $CURSUB if $inner =~ /^\s*(?:git_current_branch|git\s+branch\s+--show-current|git\s+rev-parse\s+--abbrev-ref\s+HEAD|git\s+symbolic-ref\s+(?:-q\s+)?--short\s+HEAD)\s*$/;
  return $SUB;
}

# Split into simple commands and check each. $st: { dir => …, branches => [] }
sub run_text {
  my ($s, $st) = @_;
  my (@words, $w, $skip);
  my $end_word = sub {
    if (defined $w) { if ($skip) { $skip = 0 } else { push @words, $w } }
    undef $w;
  };
  my $end_cmd = sub { $end_word->(); $skip = 0; simple([@words], $st) if @words; @words = () };
  my $i = 0;
  while ($i < length $s) {
    my $c = substr($s, $i, 1);
    if ($c eq '\\') { $w .= substr($s, $i + 1, 1) if substr($s, $i + 1, 1) ne "\n"; $i += 2; next }
    if ($c eq "'") {
      my $e = index($s, "'", $i + 1); $e = length $s if $e < 0;
      $w = ($w // '') . substr($s, $i + 1, $e - $i - 1); $i = $e + 1; next;
    }
    if ($c eq '"') {
      $w //= ''; $i++;
      while ($i < length $s && (my $d = substr($s, $i, 1)) ne '"') {
        if ($d eq '\\') { $w .= substr($s, $i + 1, 1); $i += 2; next }
        if (substr($s, $i, 2) eq '$(') {
          my $e = close_paren($s, $i + 2);
          $w .= substitution(substr($s, $i + 2, $e - $i - 3), $st); $i = $e; next;
        }
        if ($d eq '`') {
          my $e = index($s, '`', $i + 1); $e = length $s if $e < 0;
          $w .= substitution(substr($s, $i + 1, $e - $i - 1), $st); $i = $e + 1; next;
        }
        $w .= $d; $i++;
      }
      $i++; next;
    }
    if (substr($s, $i, 2) eq '$(') {
      my $e = close_paren($s, $i + 2);
      $w = ($w // '') . substitution(substr($s, $i + 2, $e - $i - 3), $st); $i = $e; next;
    }
    if ($c eq '`') {
      my $e = index($s, '`', $i + 1); $e = length $s if $e < 0;
      $w = ($w // '') . substitution(substr($s, $i + 1, $e - $i - 1), $st); $i = $e + 1; next;
    }
    if ($c eq '#' && !defined $w) { my $e = index($s, "\n", $i); $i = $e < 0 ? length $s : $e; next }
    if ($c eq '>' || $c eq '<' || ($c eq '&' && substr($s, $i + 1, 1) eq '>')) {   # redirection
      undef $w if defined $w && $w =~ /^\d+$/;
      $end_word->();
      substr($s, $i) =~ /^([<>&|-]+)/; $i += length $1; $skip = 1; next;
    }
    if ($c =~ /[;&|(){}\n]/ && !($c =~ /[{}]/ && defined $w)) { $end_cmd->(); $i++; next }
    if ($c =~ /\s/) { $end_word->(); $i++; next }
    $w = ($w // '') . $c; $i++;
  }
  $end_cmd->();
}

sub go_dir {
  my ($from, $to) = @_;
  return undef if !defined $to || $to =~ /[\$$SUB$CURSUB]/ && $to !~ /^\$HOME(?=\/|$)/;
  $to =~ s/^(?:~|\$HOME)(?=\/|$)/$ENV{HOME}/;
  return $to if $to =~ m{^/};
  return defined $from ? "$from/$to" : undef;
}

# One simple command: its words, quotes removed.
sub simple {
  my ($words, $st) = @_;
  my @w = @$words;
  while (@w) {
    if ($w[0] =~ /^[A-Za-z_]\w*=/ || $w[0] =~ /^(?:then|do|else|elif|if|while|until|!|time|command|exec|nohup|builtin|noglob)$/) { shift @w; next }
    if ($w[0] =~ m{^(?:\S*/)?(?:env|nice|xargs|setsid|stdbuf|sudo)$}) { shift @w; shift @w while @w && $w[0] =~ /^-/; next }
    if ($w[0] =~ m{^(?:\S*/)?timeout$}) { shift @w; shift @w while @w && $w[0] =~ /^-/; shift @w; next }
    last;
  }
  return unless @w;
  my $name = $w[0];
  if ($name =~ m{^(?:\S*/)?(?:sh|bash|zsh|dash)$}) {
    for my $k (1 .. $#w) { if ($w[$k] =~ /^-\w*c$/) { run_text($w[$k + 1] // '', { %$st }); last } }
    return;
  }
  if ($name eq 'eval') { run_text(join(' ', @w[1 .. $#w]), $st); return }
  if ($name eq 'cd' || $name eq 'pushd') {
    my @a = grep { !/^-./ } @w[1 .. $#w];
    $st->{dir} = @a ? go_dir($st->{dir}, $a[0]) : $ENV{HOME};
    $st->{branches} = [];
    return;
  }
  if (my $full = $ALIAS{$name}) { @w = ((split / /, $full), @w[1 .. $#w]) }
  return unless $w[0] =~ m{^(?:\S*/)?git$};
  git_cmd([@w[1 .. $#w]], $st, 0);
}

sub git_cmd {
  my ($args, $st, $depth) = @_;
  my @a = @$args;
  my $dir = $st->{dir};
  while (@a && $a[0] =~ /^-/) {
    my $o = shift @a;
    if ($o eq '-C') { $dir = go_dir($dir, shift @a) }
    elsif ($o eq '--git-dir' || $o eq '--work-tree') { shift @a; $dir = undef }
    elsif ($o =~ /^--(?:git-dir|work-tree)=/) { $dir = undef }
    elsif ($o eq '-c' || $o eq '--namespace') {
      my $v = shift @a // '';
      push @ask, 'this command defines a git alias, so the push target is unclear' if $v =~ /^alias\./ && $cmd =~ /push/;
    }
  }
  return unless @a;
  my $sub = shift @a;
  if ($sub eq 'push') { check_push(\@a, $dir, $st); return }
  if ($sub eq 'send-pack') { push @ask, 'git send-pack writes to a remote directly'; return }
  if ($sub eq 'switch' || $sub eq 'checkout') {
    my ($name, $new);
    while (@a) {
      my $x = shift @a;
      last if $x eq '--';
      if ($x =~ /^(?:-[bBcC]|--create|--orphan)$/) { $name = shift @a; $new = 1; last }
      next if $x =~ /^-./;
      $name = $x; last;
    }
    return unless defined $name;
    # a file name isn't a branch: only follow names that are
    if ($new || $name =~ $PROTECTED || $name =~ /^-$|[\$$SUB$CURSUB]/
        || defined $dir && (defined git_out($dir, 'show-ref', '--verify', "refs/heads/$name")
                         || defined git_out($dir, 'show-ref', '--verify', "refs/remotes/origin/$name"))) {
      $st->{branches} = [$name =~ /^-$|[\$$SUB$CURSUB]/ ? undef : $name];
    }
    return;
  }
  return if $depth > 3 || !defined $dir || $sub !~ /^[\w-]+$/;
  return if $sub =~ /^(?:add|am|apply|branch|clone|commit|diff|fetch|init|log|merge|pull|rebase|remote|reset|restore|rev-parse|show|stash|status|tag|worktree|config|grep|blame|ls-files)$/;
  my $al = git_out($dir, 'config', '--get', "alias.$sub") // return;
  if ($al =~ s/^!//) { run_text($al . ' ' . join(' ', @a), { %$st, dir => $dir }) }
  else { git_cmd([(split ' ', $al), @a], { %$st, dir => $dir }, $depth + 1) }
}

sub check_push {
  my ($args, $dir, $st) = @_;
  my @a = @$args;
  return if grep { $_ eq '--dry-run' || /^-[a-zA-Z]*n[a-zA-Z]*$/ } @a;
  my (@pos, $delete, $all);
  while (@a) {
    my $o = shift @a;
    if ($o eq '--') { push @pos, @a; last }
    if ($o =~ /^(?:-o|--push-option|--repo|--receive-pack|--exec)$/) { shift @a; next }
    if ($o =~ /^--force/ || $o eq '--mirror' || $o =~ /^-[a-zA-Z]*f[a-zA-Z]*$/) { push @block, "force pushes rewrite the remote branch ($o)"; return }
    if ($o eq '--delete' || $o =~ /^-[a-zA-Z]*d[a-zA-Z]*$/ || $o eq '--prune') { push @block, "this deletes remote branches ($o)"; return }
    if ($o eq '--all' || $o eq '--branches') { $all = 1; next }
    next if $o =~ /^-/;
    push @pos, $o;
  }
  if ($all) { push @ask, 'this pushes every branch, main included'; return }
  shift @pos;                        # the remote

  # the branch(es) HEAD can mean here: one switched to earlier in this command,
  # else the current one, and where @{push} points
  my $current = sub {
    my @b = @{ $st->{branches} };
    return @b if @b;
    return (undef) unless defined $dir;
    my $h = git_out($dir, 'symbolic-ref', '--short', 'HEAD') // return ();   # detached or no repo: git refuses
    my $p = git_out($dir, 'rev-parse', '--abbrev-ref', '@{push}') // '';
    $p =~ s{^[^/]+/}{};
    return ($h, length $p ? $p : ());
  };

  my @targets;
  @targets = $current->() unless @pos;
  while (@pos) {
    my $r = shift @pos;
    if ($r eq 'tag') { shift @pos; next }
    if ($r =~ /^\+/) { push @block, "force pushes rewrite the remote branch ($r)"; return }
    if ($r =~ /^:./) { push @block, "this deletes a remote branch ($r)"; return }
    (my $dst = $r) =~ s/^.*://;
    $dst =~ s{^refs/heads/}{};
    if ($dst eq 'HEAD' || $dst eq '@' || $dst eq $CURSUB) { push @targets, $current->() }
    elsif ($dst eq '' || $dst =~ /[\$*$SUB$CURSUB]/) { push @targets, undef }
    else { push @targets, $dst }
  }
  if (my ($m) = grep { defined && $_ =~ $PROTECTED } @targets) { push @ask, "this pushes to $m: only for a merge the user approved" }
  elsif (grep { !defined } @targets) { push @ask, "can't tell which branch this pushes to" }
}

sub record {
  my ($reason) = @_;
  eval {
    my $dir = $ENV{TOOLSHELF_STATE} || ($ENV{XDG_STATE_HOME} || "$ENV{HOME}/.local/state") . '/toolshelf';
    mkdir $dir unless -d $dir;
    my @t = gmtime;
    open(my $log, '>>', "$dir/blocked.jsonl") or die;
    print $log JSON::PP->new->utf8->canonical->encode({
      ts => sprintf('%04d-%02d-%02dT%02d:%02d:%02dZ', $t[5] + 1900, $t[4] + 1, @t[3, 2, 1, 0]),
      source => 'guard', reason => $reason, match => 'git push', command => substr($cmd, 0, 2000),
      cwd => $event->{cwd} // '', session => $event->{session_id} // '' }), "\n";
    close $log;
  };
}

my $done = eval { run_text(strip_heredocs($cmd), { dir => $event->{cwd}, branches => [] }); 1 };
push @ask, 'the push check failed on this command' if !$done && $cmd =~ /push/;

if (@block) {
  record($block[0]);
  print STDERR "Blocked by push guard: $block[0].\nPush a new commit to a feature branch instead, or ask the user to run this themselves.\n";
  exit 2;
}
if (@ask) {
  print JSON::PP->new->utf8->canonical->encode({ hookSpecificOutput => {
    hookEventName => 'PreToolUse', permissionDecision => 'ask',
    permissionDecisionReason => "push guard: $ask[0]" } }), "\n";
}
exit 0;
