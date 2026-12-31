#!/bin/zsh -f
# DotFiles/config/agents/claude-statusline.sh against real git worktrees in a
# temp repo, with the JSON Claude Code sends. Prints each line (the preview).
# Run through toolshelf: zsh -f tests/agents/claude-statusline-test.zsh
R=${0:A:h}/../..
SL=$R/DotFiles/config/agents/claude-statusline.sh
T=${TMPDIR:-/tmp}/statusline-test; rm -rf $T; mkdir -p $T
pass=0 fail=0
ok() { if eval "$2"; then (( ++pass )); print "ok   $1"; else (( ++fail )); print "FAIL $1"; fi; }
plain() { sed $'s/\033\\[[0-9;]*m//g'; }
G=(git -c user.name=t -c user.email=t@t -c init.defaultBranch=main)

# The repo: main checkout on main, a hand-made worktree on feature/payments,
# a Claude-style worktree (.claude/worktrees/my-feature on worktree-my-feature),
# and a detached one.
$G init -q $T/repo && $G -C $T/repo commit -q --allow-empty -m init
$G -C $T/repo worktree add -q -b feature/payments $T/payments-fix
$G -C $T/repo worktree add -q -b worktree-my-feature $T/repo/.claude/worktrees/my-feature
$G -C $T/repo worktree add -q --detach $T/detached
mkdir -p $T/plain

run() {  # dir [extra json] → both lines, colours kept
  local extra=${2:-}
  print -r -- "{\"model\":{\"display_name\":\"Opus 5.5\"},\"workspace\":{\"current_dir\":\"$1\"$extra},\"context_window\":{\"used_percentage\":31.4,\"context_window_size\":1000000},\"rate_limits\":{\"five_hour\":{\"used_percentage\":22},\"seven_day\":{\"used_percentage\":74}}${3:-}}" | bash $SL
}
show() { print "   --- $1"; print -r -- "$2" | sed 's/^/   /'; }

out=$(run $T/repo);                 show "main checkout" "$out"
ok "main checkout: branch only"            '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]  main" ]]'
out=$(run $T/payments-fix);         show "git worktree add (own branch)" "$out"
ok "worktree: wt:name then its branch"     '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]  wt:payments-fix  feature/payments" ]]'
out=$(run $T/payments-fix/ ',"git_worktree":"payments-fix"');
ok "same with the git_worktree field from Claude"  '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]  wt:payments-fix  feature/payments" ]]'
out=$(run $T/repo/.claude/worktrees/my-feature "" ',"worktree":{"name":"my-feature","branch":"worktree-my-feature"}')
show "claude --worktree my-feature" "$out"
ok "claude --worktree: name once (branch is worktree-<name>)" '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]  wt:my-feature" ]]'
$G -C $T/repo/.claude/worktrees/my-feature checkout -q -b fix/login
out=$(run $T/repo/.claude/worktrees/my-feature "" ',"worktree":{"name":"my-feature","branch":"worktree-my-feature"}')
show "same worktree, switched to fix/login" "$out"
ok "branch switched inside the worktree shows" '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]  wt:my-feature  fix/login" ]]'
out=$(run $T/detached);             show "detached HEAD in a worktree" "$out"
ok "detached: @sha"                        '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]  wt:detached  @"[0-9a-f]* ]]'
out=$(run $T/plain);                show "outside git" "$out"
ok "outside git: model only"               '[[ $(print -r -- $out | plain | head -1) == "[Opus 5.5]" ]]'
ok "line 2: context and limits"            '[[ $(print -r -- $out | plain | tail -1) == "Context:███░░░░░░░ 31%/1M   5h:██░░░░░░░░ 22%   7d:███████░░░ 74%" ]]'
ok "7d at 74% is yellow"                   '[[ $out == *$'"'"'\033[33m7d:'"'"'* ]]'
out=$(print '{}' | bash $SL)
ok "empty input: no crash, still two lines" '[[ $(print -r -- $out | wc -l | tr -d " ") == 2 ]]'
s=$(date +%s%N 2>/dev/null); s0=$SECONDS
for i in {1..10}; do run $T/payments-fix >/dev/null; done
print "   10 runs in $(( SECONDS - s0 )) s"
ok "fast enough for a 5 s refresh (10 runs < 5 s)" '(( SECONDS - s0 < 5 ))'


# --- "reviewing <branch>": this session's locked code-review worktree only
export XDG_CACHE_HOME=$T/cache            # the 5 s cache, kept out of ~
SID=11111111-2222-3333-4444-555555555555
rrun() {  # dir [session_id|-] → line 1, plain; "-" = no session_id field
  local sid=${2:-$SID} f=""; [[ $sid != - ]] && f=",\"session_id\":\"$sid\""
  rm -rf $XDG_CACHE_HOME
  print -r -- "{\"model\":{\"display_name\":\"Opus 5.5\"},\"workspace\":{\"current_dir\":\"$1\"}$f}" | bash $SL | plain | head -1
}
RV=$T/repo-review-test-branch
$G -C $T/repo worktree add -q --detach $RV HEAD
lock() { $G -C $T/repo worktree unlock $RV 2>/dev/null; [[ -n $1 ]] && $G -C $T/repo worktree lock --reason "$1" $RV; }
lock "code-review $(date +%s) $SID"
show "review locked by this session" "$(rrun $T/repo)"
ok "review: this session's lock shows"       '[[ $(rrun $T/repo) == "[Opus 5.5]  main  reviewing test-branch" ]]'
ok "review: shows from a linked worktree too" '[[ $(rrun $T/payments-fix) == "[Opus 5.5]  wt:payments-fix  feature/payments  reviewing test-branch" ]]'
ok "review: another session sees nothing"    '[[ $(rrun $T/repo other-session) == "[Opus 5.5]  main" ]]'
ok "review: no session_id → nothing"         '[[ $(rrun $T/repo -) == "[Opus 5.5]  main" ]]'
lock "code-review $(date +%s) some-other-session"
ok "review: lock of another session → nothing" '[[ $(rrun $T/repo) == "[Opus 5.5]  main" ]]'
lock "code-review $(date +%s)"
ok "review: old lock without id → nothing"   '[[ $(rrun $T/repo) == "[Opus 5.5]  main" ]]'
lock "code-review $(date +%s) $SID extra"
ok "review: extra words → nothing (exact)"   '[[ $(rrun $T/repo) == "[Opus 5.5]  main" ]]'
lock "code-review $(date +%s) ${SID}x"
ok "review: id must match exactly"           '[[ $(rrun $T/repo) == "[Opus 5.5]  main" ]]'
lock ""
ok "review: unlocked → nothing"              '[[ $(rrun $T/repo) == "[Opus 5.5]  main" ]]'
$G -C $T/repo worktree remove $RV
RV2=$T/repo-review-feat-x-2
$G -C $T/repo worktree add -q --detach $RV2 HEAD
$G -C $T/repo worktree lock --reason "code-review 1767000000 $SID" $RV2
ok "review: -2 suffix kept as is"            '[[ $(rrun $T/repo) == "[Opus 5.5]  main  reviewing feat-x-2" ]]'
$G -C $T/repo worktree unlock $RV2; $G -C $T/repo worktree remove $RV2
RV3=$T/repo-review-a-very-long-branch-name-for-the-new-billing-flow
$G -C $T/repo worktree add -q --detach $RV3 HEAD
$G -C $T/repo worktree lock --reason "code-review 1767000000 $SID" $RV3
ok "review: long name cut to 30 with …"      '[[ $(rrun $T/repo) == "[Opus 5.5]  main  reviewing a-very-long-branch-name-for-t…" ]]'
# read only: the lock is untouched after status line runs
reason_before=$($G -C $T/repo worktree list --porcelain | grep '^locked')
for i in 1 2 3; do rrun $T/repo >/dev/null; done
ok "review: status line changes no lock"     '[[ $($G -C $T/repo worktree list --porcelain | grep "^locked") == "$reason_before" ]]'
ok "review: outside git → model only"        '[[ $(rrun $T/plain) == "[Opus 5.5]" ]]'
ok "review: unwritable cache still works"    '[[ $(XDG_CACHE_HOME=/dev/null/x rrun $T/repo) == *"reviewing a-very-long"* ]]'
# one git worktree list per 5 s per session: a counting git shim
mkdir -p $T/shim; real_git=$(whence -p git)
print -r -- "#!/bin/sh
[ \"\$3\" = worktree ] && echo x >> $T/shim/calls
[ \"\$3\" = worktree ] && [ -n \"\$SLOW_GIT\" ] && exec sleep 5
exec $real_git \"\$@\"" > $T/shim/git; chmod +x $T/shim/git
zmodload zsh/datetime
js="{\"model\":{\"display_name\":\"Opus 5.5\"},\"workspace\":{\"current_dir\":\"$T/repo\"},\"session_id\":\"$SID\"}"
rm -rf $XDG_CACHE_HOME $T/shim/calls
for i in 1 2 3; do print -r -- $js | PATH=$T/shim:$PATH bash $SL >/dev/null; done
ok "review: cached (3 refreshes → 1 git worktree list)" '[[ $(wc -l < $T/shim/calls | tr -d " ") == 1 ]]'
rm -rf $XDG_CACHE_HOME; s0=$EPOCHREALTIME
out=$(print -r -- $js | SLOW_GIT=1 PATH=$T/shim:$PATH bash $SL | plain | head -1)
el=$(( EPOCHREALTIME - s0 ))
print "   slow git: line 1 in ${el%%.??????*} s: $out"
ok "review: hung git times out (< 2 s), line intact" '(( el < 2 )) && [[ $out == "[Opus 5.5]  main" ]]'
$G -C $T/repo worktree unlock $RV3; $G -C $T/repo worktree remove $RV3
ok "review: repo with no review worktrees → nothing" '[[ $(rrun $T/repo) == "[Opus 5.5]  main" ]]'

print "$pass passed, $fail failed"
(( fail == 0 ))
