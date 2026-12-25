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

# --- History from SigNoz ------------------------------------------------------------
# oo_signoz_export [dir]  SigNoz's ClickHouse → OTLP batch files (dir/batches/),
#                         everything before OpenObserve's first record
# oo_import [dir]         send the batches to OpenObserve (resumable: sent files
#                         move to dir/done/)
# Queries and converter: ~/.config/openobserve/import/. Docs/Observability.md, "History import".
OO_IMPORT_ROOT=${OO_IMPORT_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/openobserve-import}
OO_IMPORT_BATCH=${OO_IMPORT_BATCH:-500}

# Lines "stream<TAB>json" on stdin → dir/<signal>-<stream>-NNNN.json, each
# {"<wrapper>":[…]} with up to $OO_IMPORT_BATCH entries. Prints the count.
_oo_batch() {  # signal wrapper dir
  awk -F'\t' -v sig=$1 -v wrap=$2 -v dir=$3 -v max=$OO_IMPORT_BATCH '
    function flush(s) {
      if (!cnt[s]) return
      f = sprintf("%s/%s-%s-%04d.json", dir, sig, s, ++num[s])
      printf("{\"%s\":[%s]}\n", wrap, buf[s]) > f; close(f)
      buf[s] = ""; cnt[s] = 0
    }
    { s = $1; sub(/^[^\t]*\t/, ""); buf[s] = (cnt[s]++ ? buf[s] "," : "") $0; total++
      if (cnt[s] >= max) flush(s) }
    END { for (s in cnt) flush(s); print total + 0 }'
}

# The first record OpenObserve has (µs), over every stream: history stops there.
_oo_first_us() {
  local t min=
  for t in logs traces metrics; do
    _oo_curl -H "Authorization: $(<$OO_AUTH_FILE)" "$(_oo_url)/api/default/streams?type=$t" \
      | jq -r '.list[]?.stats.doc_time_min // empty | select(. > 0)'
  done | sort -n | head -1
}

_oo_device() { print -r -- ${OBS_DEVICE:-$(scutil --get LocalHostName 2>/dev/null || hostname -s)}; }

# One export pass: logs.sql, traces.sql, metrics.sql with their placeholders
# filled → clickhouse-client → to-otlp.jq → dir/batches/. Appends counts to
# dir/EXPORT_INFO; fails if a query fails (ClickHouse's error is printed).
_oo_export_part() {  # dir before_ns device only logs_where traces_where series points skip
  emulate -L zsh
  setopt pipefail
  local dir=$1 before_ns=$2 dev=$3 only=$4 kind n sql w q=$OO_CFG/import
  local -A wrap=(logs resourceLogs traces resourceSpans metrics resourceMetrics)
  mkdir -p $dir/batches || return 1
  for kind in logs traces metrics; do
    [[ ,$only, == *,$kind,* ]] || continue
    printf '  %-8s' $kind
    case $kind in logs) w=$5 ;; traces) w=$6 ;; *) w= ;; esac
    sql=$(<$q/$kind.sql)
    sql=${sql//'{before_ns}'/$before_ns}; sql=${sql//'{where}'/$w}
    sql=${sql//'{series}'/$7}; sql=${sql//'{points}'/$8}; sql=${sql//'{skip}'/$9}
    n=$(print -r -- "$sql" \
        | docker exec -i $OBS_CH clickhouse-client --multiquery --format JSONEachRow --output_format_json_quote_64bit_integers 0 \
        | jq -c -r --arg kind $kind --arg device "$dev" -f $q/to-otlp.jq \
        | _oo_batch $kind $wrap[$kind] $dir/batches) || { print -u2 "\noo: the $kind export failed"; return 1; }
    print "$n records"
    print "$kind=$n" >> $dir/EXPORT_INFO
  done
}

# oo_signoz_export [--only logs,traces,metrics,rollups] [--skip-metric NAME]... [dir]
# The cutoff (OpenObserve's first record at the first export) is saved in
# $OO_STATE/import-cutoff-us and reused: after an import, the first record is
# the imported history's. OO_IMPORT_BEFORE_US overrides it.
oo_signoz_export() {
  emulate -L zsh
  local dir= q=$OO_CFG/import before_us before_ns kind n t dev only="logs,traces,metrics,rollups" skip=
  local cut=$OO_STATE/import-cutoff-us
  while (( $# )); do
    case $1 in
      --only) only=$2; shift 2 ;;
      --skip-metric) skip+="${skip:+, }'$2'"; shift 2 ;;
      -*) print -u2 "usage: oo_signoz_export [--only logs,traces,metrics,rollups] [--skip-metric NAME]... [dir]"; return 2 ;;
      *) dir=$1; shift ;;
    esac
  done
  for kind in ${(s:,:)only}; do
    [[ $kind == (logs|traces|metrics|rollups) ]] || { print -u2 "oo: --only takes logs, traces, metrics, rollups (comma-separated)"; return 2; }
  done
  dir=${dir:-$OO_IMPORT_ROOT/$(date +%Y%m%d-%H%M%S)}
  [[ -f $q/to-otlp.jq ]] || { print -u2 "oo: no $q (install_copy.sh deploy)"; return 1; }
  _obs_docker_ok && _obs_running $OBS_CH || { print -u2 "oo: SigNoz's ClickHouse isn't running (obs_start)"; return 1; }
  _oo_healthy && [[ -s $OO_AUTH_FILE ]] || { print -u2 "oo: OpenObserve isn't running or has no collector token"; return 1; }
  before_us=${OO_IMPORT_BEFORE_US:-$(cat $cut 2>/dev/null)}
  [[ -n $before_us ]] || before_us=$(_oo_first_us)
  [[ $before_us == <-> ]] || { print -u2 "oo: OpenObserve has no data yet to set the cutoff (or set OO_IMPORT_BEFORE_US)"; return 1; }
  [[ -s $cut ]] || { mkdir -p $OO_STATE && print $before_us > $cut; }
  before_ns=$(( before_us * 1000 ))
  dev=$(_oo_device)
  mkdir -p $dir/batches || return 1
  print "oo: exporting SigNoz history before $(date -r $(( before_us / 1000000 )) '+%Y-%m-%d %H:%M:%S') into $dir"
  _oo_export_part $dir $before_ns "$dev" $only "" \
    "AND serviceName IN ('claude-code', 'toolshelf', 'antigravity-cli')" \
    "metric_name LIKE 'claude_code.%'" "s.metric_name LIKE 'claude_code.%'" \
    "${skip:+AND s.metric_name NOT IN ($skip)}" || return 1
  if [[ ,$only, != *,rollups,* ]]; then
    print "before_us=$before_us\ndevice=$dev" >> $dir/EXPORT_INFO
    print "oo: $(command ls $dir/batches | wc -l | tr -d ' ') batch files, $(du -sh $dir | cut -f1). Next: oo_import $dir"
    return 0
  fi
  printf '  %-8s' rollups
  n=0
  for t in usage tools toolshelf; do
    (( n += $(sed "s/{table}/$t/g" $q/rollups.sql \
        | docker exec -i $OBS_CH clickhouse-client --multiquery --format JSONEachRow --output_format_json_quote_64bit_integers 0 \
        | awk '{print "rollup_daily\t" $0}' | _oo_batch json-$t rows $dir/batches) ))
  done
  for t in $dir/batches/json-*.json(N); do
    print -rn -- "[${${$(<$t)#\{\"rows\":\[}%\]\}}]" > $t.new && mv $t.new $t
  done
  print "$n rows"
  print "rollups=$n\nbefore_us=$before_us\ndevice=$dev" >> $dir/EXPORT_INFO
  print "oo: $(command ls $dir/batches | wc -l | tr -d ' ') batch files, $(du -sh $dir | cut -f1). Next: oo_import $dir"
}

oo_import() {
  emulate -L zsh
  local dir=${1:-${${(On)$(print -l $OO_IMPORT_ROOT/<->-<->(N/))}[1]}} f base sig stream url resp code rej sent=0 failed=0 auth
  [[ -d $dir/batches ]] || { print -u2 "usage: oo_import <folder from oo_signoz_export>"; return 1; }
  _oo_healthy && [[ -s $OO_AUTH_FILE ]] || { print -u2 "oo: OpenObserve isn't running or has no collector token"; return 1; }
  auth=$(<$OO_AUTH_FILE)
  mkdir -p $dir/done
  local -a files; files=($dir/batches/*.json(N))
  (( $#files )) || { print "oo: nothing left to send in $dir (all in done/)"; return 0; }
  print "oo: sending $#files batches from $dir"
  for f in $files; do
    base=${f:t:r}; sig=${base%%-*}; stream=${${base#*-}%-*}
    case $sig in
      logs|traces|metrics) url="$(_oo_url)/api/default/v1/$sig" ;;
      json) stream=rollup_daily; url="$(_oo_url)/api/default/$stream/_json" ;;
      *) print -u2 "oo: skipping $f (unknown kind)"; continue ;;
    esac
    local -a h; h=(-H "Authorization: $auth" -H 'Content-Type: application/json')
    [[ $sig == (logs|traces) ]] && h+=(-H "stream-name: $stream")
    resp=$(_oo_curl -m 120 -w '\n%{http_code}' -X POST "$url" "${h[@]}" --data-binary @$f)
    code=${resp##*$'\n'}; resp=${resp%$'\n'*}
    rej=$(print -r -- "$resp" | jq -r '[.partialSuccess? // {} | .rejectedLogRecords?, .rejectedSpans?, .rejectedDataPoints? | numbers] | add // 0' 2>/dev/null)
    [[ $sig == json ]] && rej=$(print -r -- "$resp" | jq -r '[.status[]?.failed] | add // 0' 2>/dev/null)
    if [[ $code == 200 && ${rej:-0} == 0 ]]; then
      mv $f $dir/done/; (( ++sent ))
      (( sent % 50 == 0 )) && print "  $sent/$#files"
    else
      (( ++failed )); print -u2 "oo: $f: HTTP $code, rejected ${rej:-?}: ${resp[1,300]}"
      (( failed >= 3 )) && { print -u2 "oo: stopping after 3 failures; fix and run oo_import $dir again (sent files are in done/)"; return 1; }
    fi
  done
  print "oo: sent $sent batches, $failed failed. Left: $(command ls $dir/batches | wc -l | tr -d ' ')"
  (( failed == 0 ))
}

# --- Everything for the home lab ------------------------------------------------------
# oo_lab_export [dir]   all of SigNoz up to now, every agent, in two parts that
#                       oo_import reads (each has batches/):
#   personal/     myclaude, Codex (app-server spans and metrics too), Cursor,
#                 Antigravity, toolshelf (both configs' runs), anything else
#   work-claude/  Claude Code under agent.config=claude: import it or not there
# then personal.tar.gz and work-claude.tar.gz next to them. SigNoz's own
# signoz_* metrics (computed from spans) are left out. Raw folders stay until
# you delete them (the command is printed). OO_LAB_BEFORE_US sets the end (µs).
# On the lab: tar -xzf personal.tar.gz && oo_import personal
oo_lab_export() {
  emulate -L zsh
  local dir=${1:-$OO_IMPORT_ROOT/lab-$(date +%Y%m%d-%H%M%S)} end_us dev part f
  [[ $1 == -* ]] && { print -u2 "usage: oo_lab_export [dir]"; return 2; }
  [[ -f $OO_CFG/import/to-otlp.jq ]] || { print -u2 "oo: no $OO_CFG/import (install_copy.sh deploy)"; return 1; }
  _obs_docker_ok && _obs_running $OBS_CH || { print -u2 "oo: SigNoz's ClickHouse isn't running (obs_start)"; return 1; }
  [[ -e $dir/personal || -e $dir/work-claude ]] && { print -u2 "oo: $dir already has an export"; return 1; }
  end_us=${OO_LAB_BEFORE_US:-$(( $(date +%s) * 1000000 ))}
  dev=$(_oo_device)
  local work_l="resources_string['service.name'] = 'claude-code' AND resources_string['agent.config'] = 'claude'"
  local work_t="serviceName = 'claude-code' AND resources_string['agent.config'] = 'claude'"
  local work_m="metric_name LIKE 'claude_code.%' AND JSONExtractString(labels, 'agent.config') = 'claude'"
  print "oo: exporting all of SigNoz before $(date -r $(( end_us / 1000000 )) '+%Y-%m-%d %H:%M:%S') into $dir"
  print "oo: personal (myclaude, Codex, Cursor, Antigravity, toolshelf, other)"
  _oo_export_part $dir/personal $(( end_us * 1000 )) "$dev" logs,traces,metrics \
    "AND NOT ($work_l)" "AND NOT ($work_t)" \
    "metric_name NOT LIKE 'signoz%' AND NOT ($work_m)" "s.metric_name NOT LIKE 'signoz%'" "" || return 1
  print "oo: work-claude (Claude Code, agent.config=claude)"
  _oo_export_part $dir/work-claude $(( end_us * 1000 )) "$dev" logs,traces,metrics \
    "AND $work_l" "AND $work_t" "$work_m" "s.metric_name LIKE 'claude_code.%'" "" || return 1
  for part in personal work-claude; do
    print "before_us=$end_us\ndevice=$dev\nfrom=SigNoz on $dev, oo_lab_export $(date '+%Y-%m-%d %H:%M')" >> $dir/$part/EXPORT_INFO
    print "Unpack, then: oo_import <this folder> (needs 64-openobserve.zsh and the collector token)." > $dir/$part/README.txt
  done
  print "oo: raw: $(du -sh $dir | cut -f1). Compressing (a few minutes) …"
  for part in personal work-claude; do
    COPYFILE_DISABLE=1 tar -C $dir -czf $dir/$part.tar.gz $part || { print -u2 "oo: tar failed for $part"; return 1; }
    tar -tzf $dir/$part.tar.gz > /dev/null || { print -u2 "oo: $part.tar.gz doesn't read back"; return 1; }
    print "  $part.tar.gz  $(du -h $dir/$part.tar.gz | cut -f1)  ($(command ls $dir/$part/batches | wc -l | tr -d ' ') batch files; $(tr '\n' ' ' < $dir/$part/EXPORT_INFO | sed 's/ from=.*//'))"
  done
  print "oo: both archives read back fine. Copy them to the lab, then free the raw folders:"
  print "  rm -rf ${(q)dir}/personal ${(q)dir}/work-claude"
}

# --- Alerts → Telegram ----------------------------------------------------------------
# oo_alerts setup   the message template, then the "Telegram" destination: asks for
#                   the bot token (hidden) and chat id; they live only in the
#                   destination's URL inside OpenObserve, which reads them back blank
# oo_alerts load    create or update every alert in ~/.config/openobserve/alerts/ (by name)
# oo_alerts test    a marker event that the alerts-test alert sends on (after load)
# oo_alerts [list]  alerts with on/off and last fired
# Files: DotFiles/config/openobserve/alerts/. Docs/ObservabilityDashboards.md, "Alerts".
OO_ALERT_DEST=${OO_ALERT_DEST:-Telegram}

oo_alerts() {
  emulate -L zsh
  local auth u dir=$OO_CFG/alerts f name id code resp tok chat url
  _oo_healthy && [[ -s $OO_AUTH_FILE ]] || { print -u2 "oo: OpenObserve isn't running or has no collector token"; return 1; }
  auth=$(<$OO_AUTH_FILE); u=$(_oo_url)
  local -a H; H=(-H "Authorization: $auth" -H 'Content-Type: application/json')
  case ${1:-list} in
    setup)
      [[ -f $dir/telegram.template.json ]] || { print -u2 "oo: no $dir (install_copy.sh deploy)"; return 1; }
      code=$(_oo_curl -o /dev/null -w '%{http_code}' "${H[@]}" "$u/api/default/alerts/templates/telegram")
      if [[ $code == 200 ]]; then
        resp=$(_oo_curl -X PUT "${H[@]}" "$u/api/default/alerts/templates/telegram" --data-binary @$dir/telegram.template.json)
      else
        resp=$(_oo_curl -X POST "${H[@]}" "$u/api/default/alerts/templates" --data-binary @$dir/telegram.template.json)
      fi
      print "oo: template telegram: $(print -r -- "$resp" | jq -r '.message // .')"
      code=$(_oo_curl -o /dev/null -w '%{http_code}' "${H[@]}" "$u/api/default/alerts/destinations/$OO_ALERT_DEST")
      if [[ $code == 200 && -z ${OO_TELEGRAM_URL:-} ]]; then
        print "oo: destination $OO_ALERT_DEST exists (to replace it, delete it in the UI: Alerts → Destinations)"
        return 0
      fi
      url=${OO_TELEGRAM_URL:-}   # tests point it at a local listener
      if [[ -z $url ]]; then
        print -n "Telegram bot token (hidden): "; read -rs tok; print
        print -n "Telegram chat id: "; read -r chat
        [[ -n $tok && -n $chat ]] || { print -u2 "oo: token and chat id are both needed"; return 1; }
        url="https://api.telegram.org/bot$tok/sendMessage?chat_id=$chat"
      fi
      resp=$(jq -n --arg n "$OO_ALERT_DEST" --arg url "$url" '{name: $n, type: "http", url: $url, method: "post", template: "telegram", skip_tls_verify: false}' \
        | _oo_curl -X $([[ $code == 200 ]] && print PUT || print POST) "${H[@]}" \
            "$u/api/default/alerts/destinations$([[ $code == 200 ]] && print "/$OO_ALERT_DEST")" --data-binary @-)
      unset tok url
      print "oo: destination $OO_ALERT_DEST: $(print -r -- "$resp" | jq -r '.message // .')"
      print "oo: next: oo_alerts load, then oo_alerts test" ;;
    test)
      # A marker event that the alerts-test alert picks up: the real path, end to end.
      resp=$(jq -nc --arg s "Test from oo_alerts on ${HOST%%.*}: alerts reach Telegram" --argjson t $(( $(date +%s) * 1000000 )) \
          '[{_timestamp: $t, event_name: "oo_alerts.test", summary: $s}]' \
        | _oo_curl -X POST "${H[@]}" "$u/api/default/toolshelf/_json" --data-binary @-)
      if [[ $(print -r -- "$resp" | jq -r '.status[0].successful // 0' 2>/dev/null) == 1 ]]; then
        print "oo: test event sent; the message should arrive within a minute or two (needs oo_alerts load first)"
      else
        print -u2 "oo: test event refused: $resp"; return 1
      fi ;;
    load)
      local -A ids
      resp=$(_oo_curl "${H[@]}" "$u/api/v2/default/alerts")
      for name id in ${(f)"$(print -r -- "$resp" | jq -r '.list[]? | .name, (.alert_id // .id)')"}; do ids[$name]=$id; done
      for f in $dir/*.json(N); do
        [[ $f == *.template.json ]] && continue
        name=$(jq -r .name $f)
        if [[ -n ${ids[$name]:-} ]]; then
          resp=$(jq --arg id "${ids[$name]}" '. + {id: $id}' $f | _oo_curl -w '\n%{http_code}' -X PUT "${H[@]}" "$u/api/v2/default/alerts/${ids[$name]}" --data-binary @-)
        else
          resp=$(_oo_curl -w '\n%{http_code}' -X POST "${H[@]}" "$u/api/v2/default/alerts?folder=default" --data-binary @$f)
        fi
        code=${resp##*$'\n'}
        if [[ $code == 200 ]]; then print "  ok   $name"; else print -u2 "  FAIL $name: HTTP $code ${${resp%$'\n'*}[1,200]}"; fi
      done ;;
    list)
      _oo_curl "${H[@]}" "$u/api/v2/default/alerts" \
        | jq -r '.list[]? | "\(if .enabled then "on " else "off" end)  \(.name)\(if (.last_triggered_at // 0) > 0 then "  (last fired \(.last_triggered_at / 1000000 | floor | todate))" else "" end)"' ;;
    *) print -u2 "usage: oo_alerts [list | setup | test | load]"; return 2 ;;
  esac
}

# --- Project names for folders without a git remote ---------------------------------
# Claude Code names a project only from a folder's git remote. The folder hook
# (~/.config/agents/claude-folder-hook.sh) sends each session's folder
# (event_name=session_folder in the claude stream); dashboards then use
#   git repo → project_lookup row for the folder → the folder's own name.
# oo_claude_folders [--dry-run]   past sessions' folders, from Claude's transcripts
# oo_lookup [list]                folder → project rows (enrichment table)
# oo_lookup add <folder> <name>   add a row (also in the UI: Pipelines → Enrichment tables)
# oo_lookup init                  create the table (dashboards need it to exist)
# Docs/Observability.md, "Project names".
OO_CLAUDE_CONFIGS=${OO_CLAUDE_CONFIGS:-"claude=$HOME/.claude myclaude=$HOME/.config/claude-personal"}
OO_LOOKUP=project_lookup

# One session_folder record per session per hour with activity, at that hour's
# first message: a dashboard range then finds the folder wherever it starts.
oo_claude_folders() {
  emulate -L zsh
  local dry= dir=$OO_IMPORT_ROOT/folders-$(date +%Y%m%d-%H%M%S) entry cfg cdir f n total=0 dev
  [[ $1 == --dry-run ]] && dry=1
  dev=${OBS_DEVICE:-$(scutil --get LocalHostName 2>/dev/null || hostname -s)}
  mkdir -p $dir/batches || return 1
  for entry in ${=OO_CLAUDE_CONFIGS}; do
    cfg=${entry%%=*} cdir=${entry#*=}
    [[ -d $cdir/projects ]] || continue
    n=$(for f in $cdir/projects/*/*.jsonl(N); do
          jq -R -c -r --arg cfg $cfg --arg dev "$dev" '
            fromjson? | select(type == "object" and .sessionId and .cwd and .timestamp)
            | { s: .sessionId, c: (.cwd | sub("/+$"; "")),
                t: (.timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | floor) }' $f \
          | jq -s -c -r --arg cfg $cfg --arg dev "$dev" '
            def s($k; $v): { key: $k, value: { stringValue: $v } };
            group_by([.s, (.t / 3600 | floor)]) | map(.[0]) | .[]
            | "claude\t" + ({
                resource: { attributes: [ s("service.name"; "claude-code"), s("agent.config"; $cfg), s("device"; $dev) ] },
                scopeLogs: [ { scope: { name: "claude-folder-hook" }, logRecords: [ {
                  timeUnixNano: ((.t | tostring) + "000000000"),
                  body: { stringValue: "claude_code.session_folder" },
                  attributes: [ s("event.name"; "session_folder"), s("session.id"; .s), s("folder"; .c), s("hook"; "transcript") ]
                } ] } ] } | tojson)'
        done | _oo_batch logs-$cfg resourceLogs $dir/batches)
    print "oo: $cfg: $n session-hours from $(print -l $cdir/projects/*/*.jsonl(N) | wc -l | tr -d ' ') transcripts"
    (( total += n ))
  done
  # _oo_batch wrote logs-<cfg>-claude-NNNN.json; oo_import reads the stream
  # from the second field: logs-claude-<cfg>NNNN.json (unique per config).
  local name
  for f in $dir/batches/logs-*.json(N); do
    name=${f:t}                                     # logs-myclaude-claude-0001.json
    mv $f ${f:h}/logs-claude-${${name#logs-}%%-*}${name##*-}   # logs-claude-myclaude0001.json
  done
  if [[ -n $dry ]]; then
    print "oo: dry run: $total records in $dir/batches (not sent)"; return 0
  fi
  (( total )) || { print "oo: no transcripts found"; return 0; }
  oo_import $dir
}

oo_lookup() {
  emulate -L zsh
  local auth csv folder
  _oo_healthy && [[ -s $OO_AUTH_FILE ]] || { print -u2 "oo: OpenObserve isn't running or has no collector token"; return 1; }
  auth=$(<$OO_AUTH_FILE)
  csv=${TMPDIR:-/tmp}/oo-lookup-$$.csv
  case ${1:-list} in
    list)
      _oo_curl -X POST "$(_oo_url)/api/default/_search?type=enrichment_tables" -H "Authorization: $auth" -H 'Content-Type: application/json' \
        -d "{\"query\":{\"sql\":\"SELECT folder, project FROM \\\"$OO_LOOKUP\\\" ORDER BY folder\",\"start_time\":1577836800000000,\"end_time\":$(( $(date +%s) * 1000000 + 60000000 )),\"from\":0,\"size\":1000}}" \
        | jq -r 'if .hits then (.hits[] | "\(.folder)\t\(.project)") else "oo: \(.message // .error // "no table yet (oo_lookup init)")" end' ;;
    add)
      (( $# == 3 )) || { print -u2 "usage: oo_lookup add <folder> <project>"; return 2; }
      folder=${${2:a}%/}
      print -r -- 'folder,project' > $csv
      print -r -- "\"${folder//\"/\"\"}\",\"${3//\"/\"\"}\"" >> $csv
      _oo_curl -X POST "$(_oo_url)/api/default/enrichment_tables/$OO_LOOKUP?append=true" -H "Authorization: $auth" -F "file=@$csv" | jq -r '.message // .'
      rm -f $csv ;;
    init)
      # Header only would leave no columns to join on; one placeholder row keeps the schema.
      print -l 'folder,project' '/nonexistent,(placeholder)' > $csv
      _oo_curl -X POST "$(_oo_url)/api/default/enrichment_tables/$OO_LOOKUP?append=true" -H "Authorization: $auth" -F "file=@$csv" | jq -r '.message // .'
      rm -f $csv ;;
    *) print -u2 "usage: oo_lookup [list | add <folder> <project> | init]"; return 2 ;;
  esac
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
