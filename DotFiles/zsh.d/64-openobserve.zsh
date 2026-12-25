# 64) OpenObserve: native telemetry store (no Docker), with an OpenTelemetry
# Collector in front of it. Both are components (manifest: openobserve,
# otelcol) started by launchd at login.
#
#   oo_setup         first run: asks for the admin login once, makes a service
#                    account for the collector, installs both launchd agents
#   oo_start / oo_stop / oo_restart
#   oo_status        both services, memory, ports, disk
#   oo_logs [oo|collector]
#   oo_signoz_copy on|off|status   also send everything to SigNoz (14317)
#   oo_new_token     new collector token (asks for the admin login)
#   oo_uninstall     remove the launchd agents (data and token kept)
#
# Agents send to 127.0.0.1:4317/4318 as before; the collector adds the login
# and splits logs and traces into one stream per agent.
# UI http://localhost:5080. Config: ~/.config/openobserve/ (DotFiles/config/openobserve/).
# Data: ~/.local/share/openobserve. Token: ~/.config/secrets/openobserve-ingest.
# Help: devhelp obs. Docs/Observability.md, "OpenObserve".

OO_CFG=${OO_CFG:-${XDG_CONFIG_HOME:-$HOME/.config}/openobserve}
OO_DATA_DIR=${OO_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/openobserve}
OO_STATE=${OO_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/openobserve}
OO_AUTH_FILE=${OO_AUTH_FILE:-$HOME/.config/secrets/openobserve-ingest}
OO_LAUNCH_DIR=${OO_LAUNCH_DIR:-$HOME/Library/LaunchAgents}
OO_INGEST_USER=${OO_INGEST_USER:-collector@obs.local}
# toolshelf's telemetry_* tools (agents read telemetry, copy dashboards); agents never see it.
OO_AGENT_USER=${OO_AGENT_USER:-agents@obs.local}
OO_AGENT_KEY_FILE=${OO_AGENT_KEY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/toolshelf/openobserve-agents}
OO_LABEL_OO=com.dotfiles.openobserve
OO_LABEL_OC=com.dotfiles.otelcol

_oo_port() { local p; p=$(sed -n 's/^ZO_HTTP_PORT=//p' "$OO_CFG/openobserve.env" 2>/dev/null); print -r -- "${OO_HTTP_PORT:-${p:-5080}}"; }
_oo_url()  { print -r -- "http://127.0.0.1:$(_oo_port)"; }
_oo_curl() { curl -sS --noproxy '*' -m 15 "$@"; }
_oo_healthy() { _oo_curl -o /dev/null -f "$(_oo_url)/healthz" 2>/dev/null; }
_oo_wait_healthy() {  # seconds
  local i
  for i in {1..${1:-60}}; do _oo_healthy && return 0; sleep 1; done
  return 1
}
_oo_b64() { print -rn -- "$1" | base64 | tr -d '\n'; }

# Sets OO_BIN and OC_BIN from the manifest's default versions.
_oo_bins() {
  components_resolve openobserve || return 1; OO_BIN="$CM_BIN_DIR/openobserve"
  components_resolve otelcol || return 1;     OC_BIN="$CM_BIN_DIR/otelcol-contrib"
}
_oo_config_ok() {
  local f
  for f in openobserve.env collector.yaml run.sh; do
    [[ -f $OO_CFG/$f ]] || { print -u2 "oo: no $OO_CFG/$f (install_copy.sh deploy)"; return 1; }
  done
}

# OpenObserve requires: 8–128 characters, lower, upper, digit and a special
# character; it refuses to start otherwise.
_oo_password_ok() {
  local p=$1
  (( ${#p} >= 8 && ${#p} <= 128 )) && [[ $p == *[a-z]* && $p == *[A-Z]* && $p == *[0-9]* && $p == *[^a-zA-Z0-9]* ]]
}

# Asks for the admin login; sets OO_ADMIN_AUTH ("Basic …"). Never printed.
# With "new", asks twice and checks OpenObserve's password rules.
_oo_ask_admin() {
  local email pw pw2
  read -r "email?OpenObserve admin email: " || return 1
  [[ $email == ?*@?*.?* ]] || { print -u2 "oo: that doesn't look like an email"; return 1; }
  read -rs "pw?Password: " || return 1; print
  if [[ $1 == new ]]; then
    _oo_password_ok "$pw" || { print -u2 "oo: needs 8–128 characters with a lower case letter, an upper case letter, a digit and a special character"; return 1; }
    read -rs "pw2?Again: " || return 1; print
    [[ $pw == "$pw2" ]] || { print -u2 "oo: the two passwords differ"; return 1; }
    OO_ADMIN_EMAIL=$email OO_ADMIN_PW=$pw
  fi
  OO_ADMIN_AUTH="Basic $(_oo_b64 "$email:$pw")"
}

# The collector's login (service account $OO_INGEST_USER → $OO_AUTH_FILE).
_oo_ingest_login() { _oo_sa_login "$OO_INGEST_USER" "$OO_AUTH_FILE" collector; }
# toolshelf's key for agents (telemetry_* tools): $OO_AGENT_USER → $OO_AGENT_KEY_FILE.
_oo_agent_login()  { _oo_sa_login "$OO_AGENT_USER" "$OO_AGENT_KEY_FILE" "agents (toolshelf)"; }

# Creates service account $1, or gives it a new token if it exists, and
# writes "Basic base64(user:token)" to file $2 (mode 600). $3 names it.
# Needs OO_ADMIN_AUTH and a running OpenObserve.
_oo_sa_login() {
  emulate -L zsh
  local OO_INGEST_USER=$1 OO_AUTH_FILE=$2 label=$3
  local api="$(_oo_url)/api/default/service_accounts" resp token
  resp=$(_oo_curl -H "Authorization: $OO_ADMIN_AUTH" "$api") || return 1
  if print -r -- "$resp" | jq -e --arg u "$OO_INGEST_USER" '(.data // .) | arrays | any(.email == $u)' >/dev/null 2>&1; then
    resp=$(_oo_curl -X PUT -H "Authorization: $OO_ADMIN_AUTH" -H 'Content-Type: application/json' \
      "$api/$OO_INGEST_USER?rotateToken=true" -d '{}')
  else
    resp=$(_oo_curl -X POST -H "Authorization: $OO_ADMIN_AUTH" -H 'Content-Type: application/json' \
      "$api" -d "{\"email\":\"$OO_INGEST_USER\",\"first_name\":\"${OO_INGEST_USER%%@*}\",\"last_name\":\"service\"}")
  fi
  token=$(print -r -- "$resp" | jq -r '.token // empty' 2>/dev/null)
  if [[ -z $token ]]; then
    print -u2 "oo: OpenObserve gave no token: $(print -r -- "$resp" | jq -r '.message // empty' 2>/dev/null || print 'unreadable reply')"
    return 1
  fi
  ( umask 077; mkdir -p "${OO_AUTH_FILE:h}" \
      && print -rn -- "Basic $(_oo_b64 "$OO_INGEST_USER:$token")" > "$OO_AUTH_FILE.new" \
      && mv -f "$OO_AUTH_FILE.new" "$OO_AUTH_FILE" ) || { print -u2 "oo: couldn't write $OO_AUTH_FILE"; return 1; }
  print "oo: $label login saved in $OO_AUTH_FILE (service account $OO_INGEST_USER)"
}

# First start of an empty data dir: OpenObserve creates the admin from
# ZO_ROOT_USER_* (needed only this once; never stored). Runs it outside
# launchd just long enough to make the collector's login, then stops it.
_oo_first_run() {
  emulate -L zsh
  local pid rc=0
  mkdir -p "$OO_STATE"
  print "oo: first start (creating the admin account)…"
  ( export ZO_ROOT_USER_EMAIL=$OO_ADMIN_EMAIL ZO_ROOT_USER_PASSWORD=$OO_ADMIN_PW OO_DATA_DIR
    exec /bin/sh "$OO_CFG/run.sh" openobserve "$OO_BIN" ) >> "$OO_STATE/openobserve.log" 2>&1 &
  pid=$!
  unset OO_ADMIN_PW
  if _oo_wait_healthy 90; then
    _oo_ingest_login || rc=1
  else
    print -u2 "oo: OpenObserve didn't start; see $OO_STATE/openobserve.log"; rc=1
  fi
  kill $pid 2>/dev/null; wait $pid 2>/dev/null
  return $rc
}

_oo_plist() {  # label kind binary
  local log="$OO_STATE/${2}.log"
  [[ $2 == openobserve ]] || log="$OO_STATE/collector.log"
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$1</string>
  <key>ProgramArguments</key><array>
    <string>/bin/sh</string><string>$OO_CFG/run.sh</string><string>$2</string><string>$3</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$log</string>
  <key>StandardErrorPath</key><string>$log</string>
</dict></plist>
EOF
}
_oo_loaded() { launchctl print "gui/$UID/$1" >/dev/null 2>&1; }
_oo_pid()    { launchctl print "gui/$UID/$1" 2>/dev/null | awk '$1 == "pid" {print $3; exit}'; }
# Stop a job and wait until launchd has let go of it: bootout returns while
# the process is still shutting down, and a bootstrap right after then fails
# (seen 2026-12-25: OpenObserve left unloaded after oo_setup).
_oo_unload() {  # label
  local i
  _oo_loaded $1 || return 0
  launchctl bootout "gui/$UID/$1" 2>/dev/null
  for i in {1..40}; do _oo_loaded $1 || return 0; sleep 0.25; done
  print -u2 "oo: $1 is still stopping after 10 s"
  return 1
}
_oo_load() {  # label
  local i
  _oo_unload $1 || return 1
  for i in 1 2 3 4 5; do
    launchctl bootstrap "gui/$UID" "$OO_LAUNCH_DIR/$1.plist" 2>/dev/null && return 0
    sleep 1
  done
  launchctl bootstrap "gui/$UID" "$OO_LAUNCH_DIR/$1.plist"   # shows launchd's error
}
# Who listens on a TCP port (empty if nobody).
_oo_listener() { lsof -nP -iTCP:$1 -sTCP:LISTEN 2>/dev/null | awk 'NR==2 {print $1" (pid "$2")"}'; }

oo_setup() {
  emulate -L zsh
  local p who
  if [[ $1 == --agent-token ]]; then
    # toolshelf's key: agents query telemetry and copy dashboards through it.
    _oo_healthy || { print -u2 "oo: OpenObserve isn't running (oo_setup first, or oo_start)"; return 1; }
    print "A key for toolshelf's telemetry tools (service account $OO_AGENT_USER)."
    print "Agents use it only through toolshelf: queries, and reading/writing dashboards and alerts."
    _oo_ask_admin && _oo_agent_login
    return
  fi
  [[ -z $1 ]] || { print -u2 "usage: oo_setup [--agent-token]"; return 1; }
  _oo_config_ok && _oo_bins || return 1
  (( $+commands[jq] )) || { print -u2 "oo: needs jq"; return 1; }
  mkdir -p "$OO_STATE" "$OO_LAUNCH_DIR" "$OO_DATA_DIR"
  if [[ -z $(command ls -A "$OO_DATA_DIR" 2>/dev/null) ]]; then
    _oo_unload $OO_LABEL_OO || return 1
    who=$(_oo_listener $(_oo_port))
    [[ -z $who ]] || { print -u2 "oo: port $(_oo_port) is taken by $who"; return 1; }
    print "OpenObserve: choose the admin login (kept only in OpenObserve; you log in to the UI with it)."
    _oo_ask_admin new && _oo_first_run || return 1
  elif [[ ! -s $OO_AUTH_FILE ]]; then
    print "oo: the data exists but the collector has no login yet."
    _oo_plist $OO_LABEL_OO openobserve "$OO_BIN" > "$OO_LAUNCH_DIR/$OO_LABEL_OO.plist"
    _oo_loaded $OO_LABEL_OO || _oo_load $OO_LABEL_OO
    _oo_wait_healthy 60 || { print -u2 "oo: OpenObserve isn't answering (oo_logs oo)"; return 1; }
    _oo_ask_admin && _oo_ingest_login || return 1
  fi
  _oo_plist $OO_LABEL_OO openobserve "$OO_BIN" > "$OO_LAUNCH_DIR/$OO_LABEL_OO.plist"
  _oo_plist $OO_LABEL_OC collector "$OC_BIN" > "$OO_LAUNCH_DIR/$OO_LABEL_OC.plist"
  _oo_load $OO_LABEL_OO || return 1
  _oo_wait_healthy 60 || { print -u2 "oo: OpenObserve isn't answering (oo_logs oo)"; return 1; }
  # The collector needs 4317/4318; SigNoz's ingester had them before.
  _oo_unload $OO_LABEL_OC || return 1
  for p in 4317 4318; do
    who=$(_oo_listener $p)
    if [[ -n $who ]]; then
      print -u2 "oo: port $p is taken by $who. If that's SigNoz, move it to 14317/14318:"
      print -u2 "    obs_forge && obs_start   (or obs_stop), then oo_start"
      print "OpenObserve is running (UI http://localhost:$(_oo_port)); the collector isn't."
      return 1
    fi
  done
  _oo_load $OO_LABEL_OC || return 1
  sleep 3
  oo_status
}

oo_start() {
  emulate -L zsh
  local l
  for l in $OO_LABEL_OO $OO_LABEL_OC; do
    [[ -f $OO_LAUNCH_DIR/$l.plist ]] || { print -u2 "oo: not set up yet (oo_setup)"; return 1; }
    if _oo_loaded $l; then launchctl kickstart "gui/$UID/$l"; else launchctl bootstrap "gui/$UID" "$OO_LAUNCH_DIR/$l.plist"; fi
  done
  _oo_wait_healthy 60 && print "oo: running (UI http://localhost:$(_oo_port))" || print -u2 "oo: not answering yet (oo_logs oo)"
}
# Stopped until oo_start (or the next login). Agents' data sent meanwhile is lost.
oo_stop() {
  local l
  for l in $OO_LABEL_OC $OO_LABEL_OO; do _oo_unload $l; done
  print "oo: stopped (data kept; oo_start to start again)"
}
oo_restart() {
  local l
  for l in $OO_LABEL_OO $OO_LABEL_OC; do _oo_loaded $l && launchctl kickstart -k "gui/$UID/$l"; done
  _oo_wait_healthy 60 && print "oo: restarted" || print -u2 "oo: not answering yet (oo_logs oo)"
}

oo_status() {
  emulate -L zsh
  local l name pid rss p who
  for l in $OO_LABEL_OO $OO_LABEL_OC; do
    name=${${l#com.dotfiles.}/otelcol/collector}
    if ! _oo_loaded $l; then printf '%-12s not loaded\n' $name; continue; fi
    pid=$(_oo_pid $l)
    if [[ -n $pid ]]; then
      rss=$(ps -o rss= -p $pid 2>/dev/null | awk '{printf "%.0f MB", $1/1024}')
      printf '%-12s running  pid %-6s %s\n' $name $pid "$rss"
    else
      printf '%-12s loaded, not running (oo_logs %s)\n' $name ${name/openobserve/oo}
    fi
  done
  _oo_healthy && print "UI:          http://localhost:$(_oo_port) (healthy)" || print "UI:          not answering"
  for p in 4317 4318; do
    who=$(_oo_listener $p); printf 'OTLP %s:   %s\n' $p "${who:-nobody listening}"
  done
  [[ -f $OO_STATE/signoz-copy ]] && print "SigNoz copy: on (127.0.0.1:14317)" || print "SigNoz copy: off"
  [[ -d $OO_DATA_DIR ]] && print "Data:        $(du -sh "$OO_DATA_DIR" 2>/dev/null | cut -f1) in $OO_DATA_DIR"
  [[ -s $OO_AUTH_FILE ]] || print "Token:       missing (oo_setup or oo_new_token)"
  return 0
}

oo_logs() {
  case ${1:-oo} in
    oo|openobserve) tail -n 100 -f "$OO_STATE/openobserve.log" ;;
    collector|oc)   tail -n 100 -f "$OO_STATE/collector.log" ;;
    *) print -u2 "usage: oo_logs [oo|collector]"; return 1 ;;
  esac
}

# While both run: SigNoz gets a copy of everything, to compare the two.
oo_signoz_copy() {
  case ${1:-status} in
    on)  mkdir -p "$OO_STATE" && touch "$OO_STATE/signoz-copy" ;;
    off) rm -f "$OO_STATE/signoz-copy" ;;
    status) [[ -f $OO_STATE/signoz-copy ]] && print "SigNoz copy: on" || print "SigNoz copy: off"; return 0 ;;
    *) print -u2 "usage: oo_signoz_copy on|off|status"; return 1 ;;
  esac
  _oo_loaded $OO_LABEL_OC && launchctl kickstart -k "gui/$UID/$OO_LABEL_OC"
  oo_signoz_copy status
}

# A new token (e.g. if the old one leaked); the old one stops working.
# Default: the collector's. --agents: toolshelf's (telemetry_* tools).
oo_new_token() {
  emulate -L zsh
  _oo_healthy || { print -u2 "oo: OpenObserve isn't running (oo_start)"; return 1; }
  if [[ $1 == --agents ]]; then _oo_ask_admin && _oo_agent_login; return; fi
  _oo_ask_admin && _oo_ingest_login || return 1
  _oo_loaded $OO_LABEL_OC && launchctl kickstart -k "gui/$UID/$OO_LABEL_OC"
  print "oo: the collector uses the new token"
}

oo_uninstall() {
  local l
  for l in $OO_LABEL_OC $OO_LABEL_OO; do
    _oo_unload $l
    rm -f "$OO_LAUNCH_DIR/$l.plist"
  done
  print "oo: launchd agents removed. Kept: data ($OO_DATA_DIR), token ($OO_AUTH_FILE)."
  print "    Delete those by hand only when you no longer want the data."
}
