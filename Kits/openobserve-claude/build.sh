#!/bin/sh
# Builds the teammate kit: dist/openobserve-claude-kit.zip.
# Sources: this folder, plus files kept in one place in the repo:
#   hooks/claude-folder-hook.sh   ← DotFiles/config/agents/claude-folder-hook.sh
#   openobserve/openobserve.env   ← DotFiles/config/openobserve/openobserve.env (own header)
#   dashboards/ai-spend.json      ← DotFiles/config/dashboards/openobserve-kit/ (node build.mjs)
# Run from anywhere: sh Kits/openobserve-claude/build.sh
set -eu
KIT=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$KIT/../.." && pwd)
OUT=$KIT/dist
STAGE=$OUT/openobserve-claude-kit
rm -rf "$STAGE" "$OUT/openobserve-claude-kit.zip"
mkdir -p "$STAGE/hooks" "$STAGE/openobserve" "$STAGE/dashboards"

cp "$KIT/README.md" "$KIT/claude-settings.example.json" "$KIT/lookup.sh" "$KIT/set-token.sh" "$STAGE/"
cp "$KIT/openobserve/run.sh" "$KIT/openobserve/com.openobserve.server.plist" "$STAGE/openobserve/"
cp "$REPO/DotFiles/config/agents/claude-folder-hook.sh" "$STAGE/hooks/"
cp "$REPO/DotFiles/config/dashboards/openobserve-kit/ai-spend.json" "$STAGE/dashboards/"
{
  echo "# OpenObserve settings for the openobserve-claude kit (no secrets)."
  echo "# Read by run.sh at every start: after an edit, restart it:"
  echo "#   launchctl kickstart -k gui/\$(id -u)/com.openobserve.server"
  sed '1,/^$/d' "$REPO/DotFiles/config/openobserve/openobserve.env"
} > "$STAGE/openobserve/openobserve.env"
printf 'folder,project\n/nonexistent,\n' > "$STAGE/project_lookup.csv"
# The hook's comments point at this repo's docs; the README covers it in the kit.
sed -i '' 's|Docs/Observability.md, "Project names".|README.md, "Naming projects".|' "$STAGE/hooks/claude-folder-hook.sh"
chmod +x "$STAGE/lookup.sh" "$STAGE/set-token.sh" "$STAGE/hooks/claude-folder-hook.sh" "$STAGE/openobserve/run.sh"

( cd "$OUT" && zip -qr -X openobserve-claude-kit.zip openobserve-claude-kit )
echo "kit: $OUT/openobserve-claude-kit.zip"
( cd "$OUT" && unzip -l openobserve-claude-kit.zip | awk 'NR>3 && $4 != "" {print "  " $4}' | sed '$d' )
