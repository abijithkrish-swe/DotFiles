#!/bin/bash
# set-token.sh: puts the service account's login into Claude Code's settings
# without showing it, after checking it against OpenObserve.
#
#   ./set-token.sh      asks for the email and the token (hidden)
#
# Run it after merging claude-settings.example.json (README step 5), and
# again after rotating the token. It writes
#   OTEL_EXPORTER_OTLP_HEADERS = "Authorization=Basic <base64 of email:token>"
# into ~/.claude/settings.json (or $CLAUDE_CONFIG_DIR), with a real space:
# Claude Code sends "%20" as is, and the server refuses it (HTTP 401).
# The old file is kept as settings.json.bak; both are made private (600).
# The token never reaches argv, shell history or the screen; the login check
# gives curl the header on stdin. OO_URL / OO_ORG choose the server.
# Thanks to Sudhakar's install report (2026-12-26) for this script's first draft.
set -eu
umask 077
URL=${OO_URL:-http://127.0.0.1:5080}
ORG=${OO_ORG:-default}
DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
S=$DIR/settings.json
JQ=$(command -v jq || echo /usr/bin/jq)
[[ -x "$JQ" ]] || { echo "set-token.sh: needs jq (macOS 15 has /usr/bin/jq)" >&2; exit 1; }
[[ -f "$S" ]] || { echo "set-token.sh: no $S: merge claude-settings.example.json first (step 5)" >&2; exit 1; }
"$JQ" -e '.env.OTEL_EXPORTER_OTLP_LOGS_ENDPOINT' "$S" >/dev/null 2>&1 \
  || { echo "set-token.sh: $S has no OTEL settings yet: merge claude-settings.example.json first" >&2; exit 1; }

read -r -p "Service account email [claude@obs.local]: " email
email=${email:-claude@obs.local}
read -r -s -p "Token (hidden): " token; echo
[[ -n "$token" ]] || { echo "No token entered." >&2; exit 1; }
b64=$(printf '%s:%s' "$email" "$token" | base64 | tr -d '\n')
len=${#token}; unset token

code=$(printf 'header = "Authorization: Basic %s"\n' "$b64" \
  | curl -K - -s -o /dev/null -w '%{http_code}' --noproxy '*' -m 10 "$URL/api/$ORG/streams" || true)
if [[ "$code" != 200 ]]; then
  echo "Login check failed (HTTP ${code:-none}) for '$email' (the token entered has $len characters)." >&2
  [[ "$code" == 000 || -z "$code" ]] && echo "Is OpenObserve running? curl -s $URL/healthz" >&2
  echo "Settings not changed." >&2
  exit 1
fi

cp -p "$S" "$S.bak"
B="$b64" "$JQ" '.env.OTEL_EXPORTER_OTLP_HEADERS = "Authorization=Basic " + env.B' "$S" > "$S.new"
mv "$S.new" "$S"
chmod 600 "$S" "$S.bak"
echo "Login verified and saved in $S (old file: settings.json.bak)."
if "$JQ" -e '.env.OTEL_EXPORTER_OTLP_HEADERS' "$DIR/settings.local.json" >/dev/null 2>&1; then
  echo "Note: $DIR/settings.local.json also sets OTEL_EXPORTER_OTLP_HEADERS and wins over this. Remove it there." >&2
fi
echo "Now restart every open Claude Code session: running ones keep the old login."
