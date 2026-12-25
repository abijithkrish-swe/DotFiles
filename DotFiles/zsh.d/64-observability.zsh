# 64) observability: self-hosted SigNoz on Colima (local only)
#
#   obs_forge     casting.yaml → compose files (foundryctl, offline, pinned image)
#   obs_start     start SigNoz; waits until the UI answers
#   obs_stop      stop it (data kept)
#   obs_status    containers + health
#   obs_logs [s]  follow logs (all, or one service, e.g. signoz-signoz-0)
#   obs_down      remove the containers (data kept in docker volumes)
#   obs_rollups   create/refresh the daily rollups (counts kept past retention)
#   obs_backup    ClickHouse + Postgres → ~/.local/share/signoz/backups/<ts>, then
#                 copied to each folder in $OBS_BACKUP_DIRS (set in ~/.zshrc.local)
#   obs_restore D replace SigNoz's data with backup folder D (asks first)
#
# UI http://localhost:18080 · OTLP gRPC localhost:14317 · HTTP localhost:14318 (ports
# set in the casting's patch). Agents send to 4317/4318: the collector in front of
# OpenObserve (64-openobserve.zsh) owns those and copies to SigNoz with oo_signoz_copy on.
# Input:  ~/.config/signoz/casting.yaml (dotfiles: DotFiles/config/signoz/), every
#         image pinned by digest, telemetry to SigNoz off.
# Output: ~/.local/share/signoz/pours/ (generated; never edit, re-forge instead).
# Data:   docker volumes signoz-*; removing them is a manual, deliberate step.
# Help:   devhelp observability

# Antigravity CLI (agy) → SigNoz. agy has no settings.json key for telemetry;
# it reads these (undocumented, found in the binary, checked 2026-12-08 with
# agy 1.5.25): traces and log events over OTLP/HTTP. Events carry token usage,
# models, steps, hooks and errors; no prompt or reply text. No metrics.
# Docs/Observability.md, "Antigravity CLI".
export ANTIGRAVITY_OTEL_ENABLED=true
export ANTIGRAVITY_OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318
export ANTIGRAVITY_OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
export ANTIGRAVITY_OTEL_EXPORTER_OTLP_INSECURE=true
export ANTIGRAVITY_OTEL_TRACES_EXPORTER=otlp
export ANTIGRAVITY_OTEL_SERVICE_NAME=antigravity-cli
export ANTIGRAVITY_OTEL_RESOURCE_ATTRIBUTES=agent.config=antigravity

OBS_CASTING="${XDG_CONFIG_HOME:-$HOME/.config}/signoz/casting.yaml"
OBS_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/signoz"
OBS_COMPOSE="$OBS_HOME/pours/deployment/compose.yaml"
OBS_SIGNOZ_OTLP_HTTP=${OBS_SIGNOZ_OTLP_HTTP:-14318}   # SigNoz's own ingester (casting patch)

_obs_docker_ok() {
  (( $+commands[docker] )) || { print -u2 "obs: docker CLI not found"; return 1; }
  docker info >/dev/null 2>&1 || { print -u2 "obs: Docker isn't running (start Colima: costart)"; return 1; }
}
_obs_compose() { docker compose -p signoz -f "$OBS_COMPOSE" "$@"; }
# The UI's host port, from the generated compose (the casting's patch sets it):
# the host side of the "<host>:8080" mapping. Falls back to 18080.
_obs_ui_port() {
  local p
  p=$(grep -oE '"?[0-9]+:8080"?' "$OBS_COMPOSE" 2>/dev/null | head -1 | tr -d '"')
  print -r -- "${${p%%:*}:-18080}"
}
# SigNoz configures collectors (and so opens OTLP 14317/14318) only once an
# organization exists, i.e. after the first account is created in the UI.
_obs_needs_signup() { docker logs --since 5m signoz-signoz-0 2>&1 | grep -q 'cannot create agent without orgId'; }
_obs_signup_hint() {
  # only while OTLP is closed: old log lines linger after the account exists
  curl -sS --noproxy '*' -o /dev/null -m 3 http://localhost:$OBS_SIGNOZ_OTLP_HTTP/ 2>/dev/null && return 0
  _obs_needs_signup || return 0
  print "!!  First run: create the admin account at http://localhost:$(_obs_ui_port) (stored locally)."
  print "    Until then SigNoz doesn't configure the collector, so OTLP on 14317/14318 isn't open."
}

obs_forge() {
  emulate -L zsh
  local img
  [[ -f "$OBS_CASTING" ]] || { print -u2 "obs: no casting at $OBS_CASTING (install_copy.sh deploy)"; return 1; }
  _obs_docker_ok || return 1
  components_ensure_loaded || return 1
  img="${CM_IMAGES[foundryctl]:-}"
  [[ "$img" =~ '@sha256:[0-9a-f]{64}$' ]] || { print -u2 "obs: no pinned '@image foundryctl' in the components manifest"; return 1; }
  mkdir -p "$OBS_HOME"
  cp "$OBS_CASTING" "$OBS_HOME/casting.yaml"
  rm -rf "$OBS_HOME/pours.new"
  # Offline (no network), as you, telemetry and update checks off.
  docker run --rm --network none --user "$(id -u):$(id -g)" -v "$OBS_HOME:/work" -w /work "$img" \
    forge -f /work/casting.yaml -p /work/pours.new --no-ledger --no-updater --format text >/dev/null \
    || { print -u2 "obs: forge failed"; rm -rf "$OBS_HOME/pours.new"; return 1; }
  if grep -E '^\s*image:' "$OBS_HOME/pours.new/deployment/compose.yaml" | grep -qv '@sha256:'; then
    print -u2 "obs: refusing: the generated compose has unpinned images:"
    grep -E '^\s*image:' "$OBS_HOME/pours.new/deployment/compose.yaml" | grep -v '@sha256:' >&2
    rm -rf "$OBS_HOME/pours.new"; return 1
  fi
  grep -q 'SIGNOZ_STATSREPORTER_ENABLED=false' "$OBS_HOME/pours.new/deployment/compose.yaml" \
    || { print -u2 "obs: refusing: the stats reporter isn't disabled in the generated compose"; rm -rf "$OBS_HOME/pours.new"; return 1; }
  rm -rf "$OBS_HOME/pours" && mv "$OBS_HOME/pours.new" "$OBS_HOME/pours"
  print "obs: forged $OBS_COMPOSE (all images pinned, telemetry off)"
  if [[ -n $(docker ps -q --filter label=com.docker.compose.project=signoz 2>/dev/null) ]]; then
    print "obs: SigNoz is running on the old config; obs_start recreates the containers (data is kept)"
  fi
}

# True when a SigNoz container exists that started before the last obs_forge.
_obs_forged_since_start() {
  local forged=$(stat -f %m "$OBS_COMPOSE" 2>/dev/null) c s t
  [[ -n $forged ]] || return 1
  for c in ${(f)"$(docker ps -aq --filter label=com.docker.compose.project=signoz 2>/dev/null)"}; do
    s=$(docker inspect -f '{{.State.StartedAt}}' $c 2>/dev/null) || continue
    t=$(TZ=UTC date -j -f '%Y-%m-%dT%H:%M:%S' "${s%%.*}" +%s 2>/dev/null) || continue
    (( t > 0 && t < forged )) && return 0
  done
  return 1
}

obs_start() {
  emulate -L zsh
  local i
  _obs_docker_ok || return 1
  [[ -f "$OBS_COMPOSE" ]] || { obs_forge || return 1; }
  if _obs_forged_since_start; then
    # obs_forge replaces the config files the containers mount. A running
    # container keeps the old, deleted file, and `up -d` alone recreates only
    # what compose.yaml changes, so a config-only change (e.g. ClickHouse's
    # memory cap) would never load. Data is in volumes; recreating keeps it.
    print "obs: the config was forged after SigNoz started; recreating the containers…"
    _obs_compose up -d --force-recreate --pull missing --quiet-pull || return 1
  else
    _obs_compose up -d --pull missing --quiet-pull || return 1
  fi
  printf 'obs: waiting for the UI'
  for i in {1..60}; do
    curl -fsS --noproxy '*' -o /dev/null http://localhost:$(_obs_ui_port)/api/v1/health 2>/dev/null && { print " — ready"; break; }
    printf '.'; sleep 3
  done
  (( i == 60 )) && print " — not answering yet (obs_status, obs_logs signoz-signoz-0)"
  print "UI   http://localhost:$(_obs_ui_port)\nOTLP grpc localhost:14317 · http localhost:14318 (agents: 4317/4318 via oo_signoz_copy on)"
  sleep 5; _obs_signup_hint
}

obs_stop()   { _obs_docker_ok && _obs_compose stop; }
obs_down()   { _obs_docker_ok && _obs_compose down; }   # volumes (data) are kept
obs_logs()   { _obs_docker_ok && _obs_compose logs -f --tail 100 "$@"; }
obs_status() {
  _obs_docker_ok || return 1
  [[ -f "$OBS_COMPOSE" ]] || { print "obs: not forged yet (obs_forge)"; return 0; }
  _obs_compose ps --format 'table {{.Service}}\t{{.State}}\t{{.Status}}'
  if curl -fsS --noproxy '*' -o /dev/null http://localhost:$(_obs_ui_port)/api/v1/health 2>/dev/null; then
    print "UI: http://localhost:$(_obs_ui_port) (healthy)"
  else
    print "UI: not answering"
  fi
  if curl -sS --noproxy '*' -o /dev/null -m 3 http://localhost:$OBS_SIGNOZ_OTLP_HTTP/ 2>/dev/null; then
    print "OTLP: http localhost:$OBS_SIGNOZ_OTLP_HTTP answering"
  else
    print "OTLP: http localhost:$OBS_SIGNOZ_OTLP_HTTP not answering"
  fi
  _obs_signup_hint
}

# --- History: rollups, backup, restore -------------------------------------------
# Docs/Observability.md, "Keeping history". Container names are Foundry's; the
# tests point them at a throwaway stack.
OBS_CH=${OBS_CH:-signoz-telemetrystore-clickhouse-0-0}
OBS_PG=${OBS_PG:-signoz-metastore-postgres-0}
OBS_ROLLUPS="${XDG_CONFIG_HOME:-$HOME/.config}/signoz/rollups"
OBS_BACKUP_LOCAL=${OBS_BACKUP_LOCAL:-$OBS_HOME/backups}
# Extra copies, e.g. a local folder symlinked into iCloud, or a disk; set in ~/.zshrc.local:
#   OBS_BACKUP_DIRS=(~/Personal/Backups/signoz /Volumes/Backup/signoz)
(( ${+OBS_BACKUP_DIRS} )) || typeset -ga OBS_BACKUP_DIRS=()
OBS_BACKUP_KEEP=${OBS_BACKUP_KEEP:-8}
_obs_ch()   { docker exec -i "$OBS_CH" clickhouse-client --multiquery "$@"; }
_obs_ch_q() { docker exec "$OBS_CH" clickhouse-client -q "$1"; }
_obs_running() { [[ $(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null) == true ]]; }

# One view's SELECT from schema.sql, with its 3-day window line replaced by $2.
_obs_rollup_select() {
  awk -v v="rollup.$1_mv" -v r="$2" '
    $0 ~ ("VIEW IF NOT EXISTS " v "$") { f = 1; next }
    f && /APPEND TO/ { next }
    f { if ($0 ~ /-- window$/) sub(/WHERE .* -- window$/, "WHERE " r); print }
    f && /;[[:space:]]*$/ { exit }' "$OBS_ROLLUPS/schema.sql"
}

# Create the rollup tables and views (idempotent). The first time (or with
# --backfill) also fill every day still in SigNoz: Claude's metrics for the
# days whose logs are gone, logs and traces for the rest.
obs_rollups() {
  emulate -L zsh
  local backfill=0 first t v src
  [[ $1 == --backfill ]] && backfill=1
  _obs_docker_ok || return 1
  _obs_running $OBS_CH || { print -u2 "obs: $OBS_CH isn't running (obs_start)"; return 1; }
  [[ -f $OBS_ROLLUPS/schema.sql ]] || { print -u2 "obs: no $OBS_ROLLUPS/schema.sql (install_copy.sh deploy)"; return 1; }
  # Decided before creating: a new refreshable view runs once right away.
  [[ $(_obs_ch_q "SELECT count() FROM system.tables WHERE database = 'rollup' AND name = 'usage_daily'") == 0 ]] && backfill=1
  _obs_ch < $OBS_ROLLUPS/schema.sql || { print -u2 "obs: creating the rollups failed"; return 1; }
  if (( ! backfill )); then
    print "obs: rollups in place; the views refresh every hour (obs_rollups --backfill refills every day)"
  else
    first=$(_obs_ch_q "SELECT toDate(min(fromUnixTimestamp64Nano(timestamp)), 'Asia/Kolkata') FROM signoz_logs.distributed_logs_v2")
    print "obs: filling the rollups (logs from $first; Claude metrics up to $first)…"
    sed "s/{first_log_day}/$first/" $OBS_ROLLUPS/backfill-metrics.sql | _obs_ch || return 1
    # The first day with logs may be partial (retention drops whole parts): from the next day on.
    for v in usage_daily tools_daily; do
      { print "INSERT INTO rollup.$v"; _obs_rollup_select $v "day > toDate('$first')"; } | _obs_ch || return 1
    done
    first=$(_obs_ch_q "SELECT toDate(min(timestamp), 'Asia/Kolkata') FROM signoz_traces.distributed_signoz_index_v3")
    { print "INSERT INTO rollup.toolshelf_daily"; _obs_rollup_select toolshelf_daily "day > toDate('$first')"; } | _obs_ch || return 1
  fi
  _obs_ch_q "SELECT concat(rpad(table, 18, ' '), toString(sum(rows)), ' rows, ', formatReadableSize(sum(bytes_on_disk)))
             FROM system.parts WHERE active AND database = 'rollup' GROUP BY table ORDER BY table"
  _obs_ch_q "SELECT concat('usage_daily: ', toString(min(day)), ' → ', toString(max(day))) FROM rollup.usage_daily"
}

# Back up everything SigNoz keeps: ClickHouse (telemetry, rollups) as one zip
# (ClickHouse BACKUP, consistent while running), Postgres (account, dashboards,
# alerts, channels) as a pg_dump, and the image pins + casting a restore needs.
# Then copy the folder to every $OBS_BACKUP_DIRS entry and keep the newest
# $OBS_BACKUP_KEEP there and locally. An entry may itself be (or sit under) a
# symlink to a cloud folder: writing through it lands the files in the cloud.
# The reverse doesn't work: cloud sync skips symlinks placed inside it.
obs_backup() {
  emulate -L zsh
  local ts=$(date +%Y%m%d-%H%M%S) name dir dbs d target
  _obs_docker_ok || return 1
  _obs_running $OBS_CH && _obs_running $OBS_PG || { print -u2 "obs: SigNoz isn't running (obs_start)"; return 1; }
  name=signoz-$ts dir=$OBS_BACKUP_LOCAL/$name
  mkdir -p $dir || return 1
  dbs=$(_obs_ch_q "SELECT arrayStringConcat(groupArray(concat('DATABASE ', name)), ', ') FROM system.databases WHERE name LIKE 'signoz%' OR name = 'rollup'")
  [[ -n $dbs ]] || { print -u2 "obs: no SigNoz databases found"; return 1; }
  print "obs: backing up ClickHouse ($dbs)…"
  _obs_ch_q "BACKUP $dbs TO Disk('backups', '$name.zip')" >/dev/null || { rm -rf $dir; print -u2 "obs: ClickHouse backup failed"; return 1; }
  docker cp -q $OBS_CH:/var/lib/clickhouse/backups/$name.zip $dir/clickhouse.zip
  local rc=$?
  docker exec $OBS_CH rm -f /var/lib/clickhouse/backups/$name.zip
  (( rc == 0 )) || { rm -rf $dir; print -u2 "obs: copying the backup out failed"; return 1; }
  print "obs: backing up Postgres…"
  docker exec $OBS_PG pg_dump -U signoz -d signoz -Fc > $dir/postgres.dump || { rm -rf $dir; print -u2 "obs: pg_dump failed"; return 1; }
  {
    print "created=$(date '+%Y-%m-%d %H:%M:%S %z')"
    print "clickhouse_image=$(docker inspect -f '{{.Config.Image}}' $OBS_CH)"
    print "postgres_image=$(docker inspect -f '{{.Config.Image}}' $OBS_PG)"
    print "databases=$dbs"
  } > $dir/BACKUP_INFO
  _obs_row_counts > $dir/row_counts.tsv
  [[ -f $OBS_CASTING ]] && cp $OBS_CASTING $dir/casting.yaml
  print "obs: $dir ($(du -sh $dir | cut -f1))"
  local vols=${OBS_VOLUMES:-/Volumes} disk
  for target in $OBS_BACKUP_DIRS; do
    # A disk that isn't plugged in is skipped; any other folder is created.
    if [[ $target == $vols/* ]]; then
      disk=$vols/${${target#$vols/}%%/*}
      [[ -d $disk ]] || { print -u2 "obs: skipped $target ($disk isn't mounted)"; continue; }
    fi
    mkdir -p $target && cp -R $dir $target/ && print "obs: copied to $target/$name" \
      || print -u2 "obs: copying to $target failed"
    _obs_prune $target
  done
  _obs_prune $OBS_BACKUP_LOCAL
  if (( ! $#OBS_BACKUP_DIRS )); then
    print "obs: this backup is only on this Mac. To also copy it elsewhere (a folder"
    print "     symlinked into iCloud, a disk), add a line like this to ~/.zshrc.local:"
    print "       OBS_BACKUP_DIRS=(~/Personal/Backups/signoz /Volumes/MyDisk/signoz)"
    print "     then open a new terminal and run obs_backup again."
  fi
  return 0
}
_obs_prune() {
  local -a old; old=($1/signoz-<->-<->(N/On))
  (( $#old > OBS_BACKUP_KEEP )) && rm -rf -- ${old[OBS_BACKUP_KEEP+1,-1]}
  return 0
}

# Replace SigNoz's data with a backup folder from obs_backup (on this Mac or a
# new one: obs_forge && obs_start first, same pinned images). Stops the
# ingester and the UI, drops each backed-up database (SYNC, so Keeper forgets
# its replicas) and restores it, restores Postgres, then starts them again.
obs_restore() {
  emulate -L zsh
  local dir=${1:A} name=restore-$(date +%Y%m%d-%H%M%S) db img
  [[ -n $1 && -f $dir/clickhouse.zip && -f $dir/postgres.dump ]] \
    || { print -u2 "usage: obs_restore <backup folder with clickhouse.zip and postgres.dump>"; return 1; }
  _obs_docker_ok || return 1
  _obs_running $OBS_CH && _obs_running $OBS_PG || { print -u2 "obs: start SigNoz first (obs_start)"; return 1; }
  img=$(sed -n 's/^clickhouse_image=//p' $dir/BACKUP_INFO 2>/dev/null)
  if [[ -n $img && $img != $(docker inspect -f '{{.Config.Image}}' $OBS_CH) ]]; then
    print -u2 "obs: the backup is from $img, but ClickHouse here runs $(docker inspect -f '{{.Config.Image}}' $OBS_CH)."
    print -u2 "     Restore with the same version (the casting in the backup has the pins), then upgrade."
    return 1
  fi
  # databases=DATABASE a, DATABASE b → (a b)
  local list=$(sed -n 's/^databases=//p' $dir/BACKUP_INFO)
  list=${list//DATABASE /}
  local -a dbs; dbs=(${(s:, :)list})
  (( $#dbs )) || { print -u2 "obs: $dir/BACKUP_INFO lists no databases"; return 1; }
  print "This replaces ALL SigNoz data here (${(j:, :)dbs}, plus accounts, dashboards and alerts)"
  print "with the backup from $(sed -n 's/^created=//p' $dir/BACKUP_INFO)."
  if [[ -z $OBS_RESTORE_YES ]]; then
    read -q "?Continue? [y/N] " || { print "\nobs: nothing changed"; return 1; }
    print
  fi
  local bdir=/var/lib/clickhouse/backups pre=pre-$name
  # docker cp leaves the file owned by you, unreadable to ClickHouse's user.
  docker cp -q $dir/clickhouse.zip $OBS_CH:$bdir/$name.zip \
    && docker exec -u 0 $OBS_CH chown clickhouse:clickhouse $bdir/$name.zip \
    || { print -u2 "obs: copying the backup into ClickHouse failed; nothing changed"; return 1; }
  print "obs: stopping the ingester and the UI…"
  _obs_compose stop ingester signoz-signoz-0 >/dev/null 2>&1
  # Safety net: the current data, so a failed restore puts it back as it was.
  local -a have; have=(${(f)"$(_obs_ch_q "SELECT name FROM system.databases WHERE name IN ('${(j:',':)dbs}')")"})
  if (( $#have )); then
    _obs_ch_q "BACKUP DATABASE ${(j:, DATABASE :)have} TO Disk('backups', '$pre.zip')" >/dev/null || {
      print -u2 "obs: couldn't save the current data first; nothing changed"
      docker exec $OBS_CH rm -f $bdir/$name.zip; _obs_compose start signoz-signoz-0 ingester >/dev/null 2>&1; return 1; }
  fi
  _obs_restore_dbs() {  # archive, databases…
    local zip=$1 d; shift
    for d in "$@"; do _obs_ch_q "DROP DATABASE IF EXISTS $d SYNC" || return 1; done
    _obs_ch_q "RESTORE DATABASE ${(j:, DATABASE :)@} FROM Disk('backups', '$zip')" >/dev/null
  }
  print "obs: restoring ClickHouse…"
  if ! _obs_restore_dbs $name.zip $dbs; then
    print -u2 "obs: RESTORE failed; putting the previous data back…"
    if (( $#have )) && _obs_restore_dbs $pre.zip $have; then
      print -u2 "obs: the previous data is back; nothing changed (backup: $dir)"
      docker exec $OBS_CH rm -f $bdir/$name.zip $bdir/$pre.zip
    else
      print -u2 "obs: putting it back failed too. The data from before is in ClickHouse at $bdir/$pre.zip:"
      print -u2 "     RESTORE DATABASE ${(j:, DATABASE :)have} FROM Disk('backups', '$pre.zip')"
    fi
    _obs_compose start signoz-signoz-0 ingester >/dev/null 2>&1
    return 1
  fi
  docker exec $OBS_CH rm -f $bdir/$name.zip $bdir/$pre.zip
  print "obs: restoring Postgres…"
  docker exec -i $OBS_PG pg_restore -U signoz -d signoz --clean --if-exists --no-owner < $dir/postgres.dump \
    || print -u2 "obs: pg_restore reported problems (often harmless notices); check the UI"
  # Checked before the ingester starts again (it writes at once).
  if _obs_row_counts | diff -q - $dir/row_counts.tsv >/dev/null; then
    print "obs: restored; row counts match the backup"
  else
    print "obs: restored, but row counts differ from the backup's row_counts.tsv:"
    _obs_row_counts | diff - $dir/row_counts.tsv | sed 's/^/  /'
  fi
  _obs_compose start signoz-signoz-0 ingester >/dev/null 2>&1
  return 0
}
# Rows per SigNoz table (not rollup: its views refresh on their own and append
# rows that merge away later, so raw counts there move without new data).
_obs_row_counts() {
  _obs_ch_q "SELECT concat(database, '.', table, '\t', toString(sum(rows))) FROM system.parts
             WHERE active AND database LIKE 'signoz%' GROUP BY database, table ORDER BY 1"
}
