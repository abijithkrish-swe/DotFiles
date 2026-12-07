#!/bin/bash
# Antigravity CLI status line, styled like the Claude Code one
# (~/.claude/statusline-command.sh):
#   line 1: [model effort]  branch                                  $cost
#   line 2: Context:██░░░░░░░░ 20%/1M   weekly:███░░░░░░░ 30% ↻2d  …
# Antigravity passes its session state as JSON on stdin and shows stdout
# (https://antigravity.google/docs/cli/statusline/). It reruns this on every
# state change (at most every 300 ms) and kills it after 5 s, so: one jq call.
# Quotas are buckets keyed by ID (e.g. gemini-weekly); there is no fixed
# 5-hour field, so every bucket gets a bar. Deployed to ~/.config/antigravity/.
# Enable it in ~/.gemini/antigravity-cli/settings.json (the user's to edit):
#   "statusLine": { "type": "command",
#                   "command": "bash ~/.config/antigravity/statusline.sh",
#                   "enabled": true }
# (`bash …` so it works even if deploy drops the executable bit.) Test:
#   echo '{"model":{"display_name":"Gemini"},"context_window":{"used_percentage":20}}' | bash statusline.sh
input=$(cat)

# One jq pass. Line 1: model, effort, cwd, ctx %, ctx size, cost.
# Then one line per quota bucket: label, used %, reset seconds.
# Fields are joined with US (0x1f), not tabs: read merges empty tab-separated
# fields (a null model would shift every field after it).
US=$'\x1f'
parsed=$(jq -r '
  ( [ (.model.display_name // ""), (.model.effort // ""),
      (.workspace.current_dir // .cwd // ""),
      (.context_window.used_percentage // 0), (.context_window.context_window_size // 0),
      (.cost.total_usd // "") ] | map(tostring) | join("\u001f") ),
  ( (.quota // {}) | to_entries[]
    | select(.value.disabled != true and (.value.remaining_fraction != null))
    | [ (.key | sub("^gemini-"; "")),
        (((1 - .value.remaining_fraction) * 100) | round),
        (.value.reset_in_seconds // "") ] | map(tostring) | join("\u001f") )
' <<<"$input" 2>/dev/null)

IFS="$US" read -r model effort cwd ctx_pct_raw ctx_size cost <<<"$(head -1 <<<"$parsed")"

GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RED=$'\033[31m'; DIM=$'\033[2m'
MILD_YELLOW=$'\033[38;5;186m'; ORANGE=$'\033[38;5;208m'; RESET=$'\033[0m'

make_bar() {
  local pct="${1:-0}"; (( pct < 0 )) && pct=0; (( pct > 100 )) && pct=100
  local filled=$(( pct * 10 / 100 )); local empty=$(( 10 - filled ))
  local FILL PAD; FILL=$(printf "%${filled}s" ""); PAD=$(printf "%${empty}s" "")
  echo -n "${FILL// /█}${PAD// /░}"
}
threshold_color() {
  local pct="${1:-0}"
  if (( pct >= 90 )); then echo -n "$RED"; elif (( pct >= 70 )); then echo -n "$YELLOW"; else echo -n "$GREEN"; fi
}
fmt_tokens() {
  local n="${1:-0}"
  if (( n >= 1000000 )); then echo -n "$(( n / 1000000 ))M"
  elif (( n >= 1000 )); then echo -n "$(( n / 1000 ))k"
  else echo -n "$n"; fi
}
fmt_reset() {   # seconds -> 45m / 3h / 2d
  local s="${1%%.*}"; [[ -z "$s" || "$s" -le 0 ]] 2>/dev/null && return
  if (( s >= 86400 )); then echo -n "↻$(( s / 86400 ))d"
  elif (( s >= 3600 )); then echo -n "↻$(( s / 3600 ))h"
  else echo -n "↻$(( (s + 59) / 60 ))m"; fi
}

branch=""
if [[ -n "$cwd" ]] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cwd" -c core.useBuiltinFSMonitor=false symbolic-ref --short HEAD 2>/dev/null)
fi

[[ -z "$model" ]] && model="…"
label="$model"; [[ -n "$effort" ]] && label="$model $effort"

# --- line 1: [model effort]  branch  $cost ---
echo -n "${MILD_YELLOW}[${label}]${RESET}"
[[ -n "$branch" ]] && echo -n "  ${ORANGE}${branch}${RESET}"
[[ -n "$cost" ]] && printf "  ${DIM}\$%.2f${RESET}" "$cost"
echo ""

# --- line 2: context + one bar per quota bucket ---
ctx_pct=$(printf '%.0f' "${ctx_pct_raw:-0}" 2>/dev/null || echo 0)
echo -n "Context:$(make_bar "$ctx_pct") ${ctx_pct}%"
(( ${ctx_size:-0} > 0 )) && echo -n "/$(fmt_tokens "$ctx_size")"
while IFS="$US" read -r name used reset; do
  [[ -z "$name" ]] && continue
  c=$(threshold_color "$used"); r=$(fmt_reset "$reset")
  echo -n "   ${c}${name}:$(make_bar "$used") ${used}%${RESET}${r:+ ${DIM}${r}${RESET}}"
done <<<"$(tail -n +2 <<<"$parsed")"
echo ""
