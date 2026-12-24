#!/bin/sh
# Mission Control's own script for adding its "observe" hooks to one Claude
# Code config's settings.json. Copied unchanged from the Mission Control repo:
#   docs/v2/guides/new-device.md, section 4 (branch m10-daily-use-2, 2d2cfdd)
# Don't edit it here: change it there and copy it again. install_copy.sh
# (verb mission-control, offered by agents) runs it once per Claude config,
# with MC_DIR, CLAUDE_CONFIG_DIR and, if needed, MC_NODE set.
set -eu
mc_dir="${MC_DIR:-$HOME/Projects/mission-control}"
guild="${MC_GUILD_ID:-personal}"
settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"

[ -x "$mc_dir/mc" ] || exit 0        # no Mission Control on this device
command -v jq >/dev/null || { echo "jq is missing, Mission Control hooks not added" >&2; exit 1; }
mkdir -p "$(dirname "$settings")"
[ -s "$settings" ] || echo '{}' > "$settings"

new=$("$mc_dir/mc" observe --print-hooks --guild "$guild")
tmp=$(mktemp "$settings.XXXXXX")
jq --argjson new "$new" '
  def ours: (.command // "") | test("apps/cli/src/main\\.ts observe|/mc observe");
  .hooks = ((.hooks // {})
    | map_values(map(.hooks |= map(select(ours | not))) | map(select(.hooks | length > 0)))
    | with_entries(select(.value | length > 0)))
  | reduce ($new.hooks | to_entries[]) as $e (.; .hooks[$e.key] += $e.value)
' "$settings" > "$tmp"
cp -p "$settings" "$settings.before-mc"
cat "$tmp" > "$settings"
rm -f "$tmp"
