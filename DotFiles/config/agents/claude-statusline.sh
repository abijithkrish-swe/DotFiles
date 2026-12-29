#!/bin/bash
# Claude Code status line (both configs; set by install_copy.sh agents from
# claude-settings.json, refreshed every 5 s and on Claude's own events).
#
#   [Opus 5.5]  wt:payments-fix  feature/payments
#   Context:███░░░░░░░ 31% (124k)   5h:██░░░░░░░░ 22%   7d:█░░░░░░░░░ 9%
#
# Line 1: the model, then where this session works:
#   - in a linked git worktree: "wt:<name>" (cyan), then its branch (orange).
#     The branch is left out when it only repeats the name (Claude's default
#     worktree-<name>, or the same name).
#   - in the main checkout: only the branch (orange).
#   - detached HEAD: "@<short sha>". Outside git: nothing.
# The worktree name comes from Claude (worktree.name for `claude --worktree`
# sessions, workspace.git_worktree for any linked worktree), else from git
# itself (--git-dir differs from --git-common-dir), so any Claude version works.
# Line 2: context use as Claude Code reports it, a percentage of the auto-compact
# window (since v2.1.336; not of the model's full window, so near 100% means it
# is about to compact), with the tokens in use. The window's own size isn't in
# the JSON: context_window_size is the model's, so don't print it here. Then the 5-hour and 7-day limits (green / yellow ≥70 /
# red ≥90) when Claude reports them.
# Lives in ~/.config/agents/ (Claude-only files there start with claude-):
# deploy backs it up and restores it, and agents can't edit that folder,
# which matters for a script Claude runs by itself every 5 s.
# Test: zsh -f tests/agents/claude-statusline-test.zsh

input=$(cat)
JQ=$(command -v jq || echo /usr/bin/jq)

# One jq call; \x1f between fields (a tab would collapse empty fields).
IFS=$'\x1f' read -r model_full cwd ctx_pct_raw ctx_used five_pct seven_pct wt_claude wt_branch_claude < <(
  "$JQ" -r '[.model.display_name // "", (.workspace.current_dir // .cwd // ""),
             (.context_window.used_percentage // 0), (.context_window.total_input_tokens // 0),
             (.rate_limits.five_hour.used_percentage // ""), (.rate_limits.seven_day.used_percentage // ""),
             (.worktree.name // .workspace.git_worktree // ""), (.worktree.branch // "")]
            | map(tostring) | join("\u001f")' <<<"$input" 2>/dev/null)

model_short="${model_full#Claude }"
[[ -z "$model_short" ]] && model_short="Unknown"

GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RED=$'\033[31m'
MILD_YELLOW=$'\033[38;5;186m'; ORANGE=$'\033[38;5;208m'; CYAN=$'\033[38;5;80m'; RESET=$'\033[0m'

# --- Where: worktree name and branch ---
branch="" wt=""
if [[ -n "$cwd" && -d "$cwd" ]] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  g=(git -C "$cwd" -c core.useBuiltinFSMonitor=false)
  branch=$("${g[@]}" symbolic-ref --short -q HEAD 2>/dev/null) \
    || branch="@$("${g[@]}" rev-parse --short HEAD 2>/dev/null)"
  [[ "$branch" == "@" ]] && branch=""          # a repo with no commits yet
  wt=$wt_claude
  if [[ -z "$wt" ]]; then
    gd=$("${g[@]}" rev-parse --absolute-git-dir 2>/dev/null)
    gc=$(cd "$cwd" && cd "$("${g[@]}" rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)
    if [[ -n "$gd" && -n "$gc" && "$(cd "$gd" && pwd -P)" != "$gc" ]]; then
      wt=$(basename "$("${g[@]}" rev-parse --show-toplevel 2>/dev/null)")
    fi
  fi
elif [[ -n "$wt_claude" ]]; then
  wt=$wt_claude branch=$wt_branch_claude       # Claude knows, git can't tell (e.g. no access)
fi

make_bar() {
  local pct="${1:-0}"
  (( pct < 0 )) && pct=0; (( pct > 100 )) && pct=100
  local filled=$(( pct * 10 / 100 )) FILL PAD
  FILL=$(printf "%${filled}s" ""); PAD=$(printf "%$(( 10 - filled ))s" "")
  echo -n "${FILL// /█}${PAD// /░}"
}
threshold_color() {
  if (( $1 >= 90 )); then echo -n "$RED"; elif (( $1 >= 70 )); then echo -n "$YELLOW"; else echo -n "$GREEN"; fi
}
fmt_tokens() {
  local n="${1:-0}"
  if (( n >= 1000000 )); then echo -n "$(( n / 1000000 ))M"
  elif (( n >= 1000 )); then echo -n "$(( n / 1000 ))k"
  else echo -n "$n"; fi
}

# --- Line 1 ---
echo -n "${MILD_YELLOW}[${model_short}]${RESET}"
if [[ -n "$wt" ]]; then
  echo -n "  ${CYAN}wt:${wt}${RESET}"
  [[ -n "$branch" && "$branch" != "$wt" && "$branch" != "worktree-$wt" ]] && echo -n "  ${ORANGE}${branch}${RESET}"
elif [[ -n "$branch" ]]; then
  echo -n "  ${ORANGE}${branch}${RESET}"
fi
echo ""

# --- Line 2 ---
ctx_pct=$(printf '%.0f' "${ctx_pct_raw:-0}" 2>/dev/null || echo 0)
(( ctx_pct < 0 )) && ctx_pct=0; (( ctx_pct > 100 )) && ctx_pct=100
echo -n "Context:$(make_bar "$ctx_pct") ${ctx_pct}%"
ctx_used=${ctx_used%.*}
if (( ${ctx_used:-0} > 0 )); then echo -n " ($(fmt_tokens "$ctx_used"))"; fi
for pair in "5h:$five_pct" "7d:$seven_pct"; do
  label=${pair%%:*} pct=${pair#*:}
  [[ -n "$pct" ]] || continue
  p=$(printf '%.0f' "$pct" 2>/dev/null || echo 0)
  echo -n "   $(threshold_color "$p")${label}:$(make_bar "$p") ${p}%${RESET}"
done
echo ""
