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
  print -r -- "{\"model\":{\"display_name\":\"Opus 5.5\"},\"workspace\":{\"current_dir\":\"$1\"$extra},\"context_window\":{\"used_percentage\":31.4,\"context_window_size\":1000000,\"total_input_tokens\":124300},\"rate_limits\":{\"five_hour\":{\"used_percentage\":22},\"seven_day\":{\"used_percentage\":74}}${3:-}}" | bash $SL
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
ok "line 2: context and limits"            '[[ $(print -r -- $out | plain | tail -1) == "Context:███░░░░░░░ 31% (124k)   5h:██░░░░░░░░ 22%   7d:███████░░░ 74%" ]]'
ok "the model's full window size isn't shown" '[[ $out != *1M* ]]'
ok "7d at 74% is yellow"                   '[[ $out == *$'"'"'\033[33m7d:'"'"'* ]]'
out=$(print '{}' | bash $SL)
ok "empty input: no crash, still two lines" '[[ $(print -r -- $out | wc -l | tr -d " ") == 2 ]]'
s=$(date +%s%N 2>/dev/null); s0=$SECONDS
for i in {1..10}; do run $T/payments-fix >/dev/null; done
print "   10 runs in $(( SECONDS - s0 )) s"
ok "fast enough for a 5 s refresh (10 runs < 5 s)" '(( SECONDS - s0 < 5 ))'

print "$pass passed, $fail failed"
(( fail == 0 ))
