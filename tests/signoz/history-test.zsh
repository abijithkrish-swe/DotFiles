#!/bin/zsh -f
# obs_rollups, obs_backup and obs_restore end to end, against a throwaway stack
# (never the live SigNoz): ClickHouse Keeper, ClickHouse with the config forged
# from the repo's casting (memory caps, backups disk), and Postgres, all from
# the pinned images, on their own --internal Docker network with no volumes.
# The SigNoz tables are stand-ins with the columns the rollups read, replicated
# and distributed like SigNoz's, holding a few known events.
# Needs Colima running. Run: zsh -f tests/signoz/history-test.zsh   (~1 min)
cd ${0:A:h}/../.. || exit 1
REPO=$PWD
command -v docker >/dev/null && docker info >/dev/null 2>&1 || { echo "skip: Docker isn't running"; exit 0; }
FOUNDRY=$(awk '$1 == "@image" && $2 == "foundryctl" {print $3}' DotFiles/config/components/components.conf)
CH_IMG=$(awk '/telemetrystore:/ {f=1} f && /image:/ {print $2; exit}' DotFiles/config/signoz/casting.yaml)
KEEPER_IMG=$(awk '/telemetrykeeper:/ {f=1} f && /image:/ {print $2; exit}' DotFiles/config/signoz/casting.yaml)
PG_IMG=$(awk '/metastore:/ {f=1} f && /image:/ {print $2; exit}' DotFiles/config/signoz/casting.yaml)

# Under $HOME: Colima shares it with the VM, so bind mounts work.
T=$(mktemp -d $HOME/.cache/obs-history-test.XXXXXX)
ID=${T:t:e}; NET=obs-test-$ID; CH=obs-test-ch-$ID; KP=obs-test-keeper-$ID; PG=obs-test-pg-$ID
cleanup() { docker rm -f $CH $KP $PG >/dev/null 2>&1; docker network rm $NET >/dev/null 2>&1; rm -rf $T; }
trap cleanup EXIT

ok=0 bad=0
check() { if eval "$2"; then ((++ok)); echo "ok  $1"; else ((++bad)); echo "XX  $1"; fi; }

# --- the stack -------------------------------------------------------------------
cp DotFiles/config/signoz/casting.yaml $T/
docker run --rm --network none --user "$(id -u):$(id -g)" -v "$T:/work" -w /work $FOUNDRY \
  forge -f /work/casting.yaml -p /work/pours --no-ledger --no-updater --format text >/dev/null || { echo "forge failed"; exit 1; }
D=$T/pours/deployment
docker network create --internal $NET >/dev/null
docker run -d --name $KP --network $NET --network-alias signoz-telemetrykeeper-clickhousekeeper-0 \
  -v $D/telemetrykeeper/clickhousekeeper/keeper-0.yaml:/etc/clickhouse-keeper/keeper.yaml:ro \
  --entrypoint /usr/bin/clickhouse-keeper $KEEPER_IMG --config-file=/etc/clickhouse-keeper/keeper.yaml >/dev/null
docker run -d --name $CH --network $NET --network-alias signoz-telemetrystore-clickhouse-0-0 \
  -e CLICKHOUSE_SKIP_USER_SETUP=1 -e CLICKHOUSE_CONFIG=/etc/clickhouse-server/config-0-0.yaml \
  -v $D/telemetrystore/clickhouse/config-0-0.yaml:/etc/clickhouse-server/config-0-0.yaml:ro $CH_IMG >/dev/null
docker run -d --name $PG --network $NET -e POSTGRES_DB=signoz -e POSTGRES_USER=signoz -e POSTGRES_PASSWORD=signoz $PG_IMG >/dev/null
for i in {1..60}; do
  docker exec $CH clickhouse-client -q "SELECT count() FROM system.zookeeper WHERE path = '/'" >/dev/null 2>&1 \
    && docker exec $PG pg_isready -U signoz -d signoz >/dev/null 2>&1 && break
  sleep 1
done

# A fake home for the obs_* paths; docker keeps its real config (Colima context).
export DOCKER_CONFIG=${DOCKER_CONFIG:-$HOME/.docker}
export HOME=$T XDG_CONFIG_HOME=$T/.config XDG_DATA_HOME=$T/.local/share
mkdir -p $XDG_CONFIG_HOME/signoz && cp -R $REPO/DotFiles/config/signoz/rollups $XDG_CONFIG_HOME/signoz/
OBS_CH=$CH OBS_PG=$PG OBS_BACKUP_LOCAL=$T/local OBS_BACKUP_KEEP=2
# The user's layout: ~/Personal/Backups is a symlink to a folder in iCloud Drive
# (signoz/ inside it not made yet); one disk mounted, one not.
mkdir -p "$T/iCloud/Personal/Backups" "$T/Personal" "$T/Volumes/Disk1"; ln -s "$T/iCloud/Personal/Backups" "$T/Personal/Backups"
OBS_VOLUMES=$T/Volumes
typeset -ga OBS_BACKUP_DIRS=("$T/Personal/Backups/signoz" "$T/Volumes/Disk1/signoz" "$T/Volumes/Unplugged/signoz")
source $REPO/DotFiles/zsh.d/64-observability.zsh
_obs_compose() { print -r -- "$*" >> $T/compose.log; }   # the UI/ingester aren't part of this stack
q() { docker exec $CH clickhouse-client -q "$1"; }
mq() { docker exec -i $CH clickhouse-client --multiquery; }

check "memory cap from the forged config" "[[ \$(q \"SELECT value FROM system.server_settings WHERE name='max_server_memory_usage'\") == 2684354560 ]]"

# --- stand-in SigNoz tables: replicated + distributed, like the real ones --------
mq <<'SQL'
CREATE DATABASE signoz_logs; CREATE DATABASE signoz_traces; CREATE DATABASE signoz_metrics;
CREATE TABLE signoz_logs.logs_v2 (timestamp UInt64, ts_bucket_start UInt64, resources_string Map(String, String),
  attributes_string Map(String, String), attributes_number Map(String, Float64))
  ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/signoz_logs/logs_v2', '{replica}') ORDER BY timestamp;
CREATE TABLE signoz_logs.distributed_logs_v2 AS signoz_logs.logs_v2 ENGINE = Distributed('cluster', 'signoz_logs', 'logs_v2');
CREATE TABLE signoz_traces.signoz_index_v3 (timestamp DateTime64(9), ts_bucket_start UInt64, resources_string Map(String, String),
  attributes_string Map(String, String), name String, has_error Bool, duration_nano UInt64)
  ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/signoz_traces/signoz_index_v3', '{replica}') ORDER BY timestamp;
CREATE TABLE signoz_traces.distributed_signoz_index_v3 AS signoz_traces.signoz_index_v3 ENGINE = Distributed('cluster', 'signoz_traces', 'signoz_index_v3');
CREATE TABLE signoz_metrics.samples_v4 (metric_name String, fingerprint UInt64, unix_milli Int64, value Float64)
  ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/signoz_metrics/samples_v4', '{replica}') ORDER BY (metric_name, fingerprint, unix_milli);
CREATE TABLE signoz_metrics.distributed_samples_v4 AS signoz_metrics.samples_v4 ENGINE = Distributed('cluster', 'signoz_metrics', 'samples_v4');
CREATE TABLE signoz_metrics.time_series_v4 (metric_name String, fingerprint UInt64, unix_milli Int64, labels String)
  ENGINE = ReplicatedMergeTree('/clickhouse/tables/{shard}/signoz_metrics/time_series_v4', '{replica}') ORDER BY (metric_name, fingerprint);
CREATE TABLE signoz_metrics.distributed_time_series_v4 AS signoz_metrics.time_series_v4 ENGINE = Distributed('cluster', 'signoz_metrics', 'time_series_v4');
SQL
# Logs: day -3 (the first, maybe partial, day) and day -1 and today. Claude
# api_request $1.50 + $2.50 on day -1, $9 on day -3 (must not be counted from
# logs: metrics cover that day), a prompt, a Bash tool call, a Cursor stop.
nano() { print $(( $(date -j -v-${1}d -v12H -v0M -v0S +%s) * 1000000000 )); }
bucket() { print $(( $(date -j -v-${1}d -v12H -v0M -v0S +%s) / 1800 * 1800 )); }
ins() {  # days_ago service config event extra_attrs extra_numbers
  print -r -- "INSERT INTO signoz_logs.logs_v2 VALUES ($(nano $1), $(bucket $1), {'service.name':'$2','agent.config':'$3'}, map('event.name','$4','session.id','s-$1','vcs.repository.name','repoA','model','m1'$5), map('x',0$6));"
}
{
  ins 3 claude-code claude api_request "" ",'cost_usd',9,'output_tokens',900"
  ins 1 claude-code claude api_request "" ",'cost_usd',1.5,'output_tokens',100,'input_tokens',10"
  ins 1 claude-code claude api_request "" ",'cost_usd',2.5,'output_tokens',200,'input_tokens',20"
  ins 1 claude-code claude user_prompt "" ""
  ins 1 claude-code claude tool_result ",'tool_name','Bash','success','true','tool_parameters','{\"full_command\":\"cd /x && /usr/bin/grep -n a b\"}'" ",'duration_ms',40"
  ins 0 cursor "" cursor.stop ",'conversation.id','c1'" ",'raw_cost_cents',30,'output_tokens',7"
  # metrics for day -4 and day -3: $5 + $4 (claude), 50 output tokens
  print "INSERT INTO signoz_metrics.time_series_v4 VALUES ('claude_code.cost.usage', 1, 0, '{\"agent.config\":\"claude\",\"vcs.repository.name\":\"repoA\",\"model\":\"m1\",\"session.id\":\"s-m\"}'),"
  print "  ('claude_code.token.usage', 2, 0, '{\"agent.config\":\"claude\",\"vcs.repository.name\":\"repoA\",\"model\":\"m1\",\"session.id\":\"s-m\",\"type\":\"output\"}');"
  print "INSERT INTO signoz_metrics.samples_v4 VALUES ('claude_code.cost.usage', 1, $(( $(nano 4) / 1000000 )), 5), ('claude_code.cost.usage', 1, $(( $(nano 3) / 1000000 )), 4),"
  print "  ('claude_code.token.usage', 2, $(( $(nano 3) / 1000000 )), 50);"
  print "INSERT INTO signoz_traces.signoz_index_v3 VALUES (now64() - INTERVAL 3 DAY, 0, {'service.name':'toolshelf','agent.client':'claude-code','agent.config':'claude'}, {'toolshelf.project':'p','toolshelf.tools':'node','toolshelf.mode':'sandbox'}, 'toolshelf.run', false, 1000000000),"
  print "  (now64() - INTERVAL 1 DAY, 0, {'service.name':'toolshelf','agent.client':'claude-code','agent.config':'claude'}, {'toolshelf.project':'p','toolshelf.tools':'node','toolshelf.mode':'sandbox'}, 'toolshelf.run', true, 2000000000);"
} | mq
q "SYSTEM SYNC REPLICA signoz_logs.logs_v2" >/dev/null
docker exec $PG psql -qU signoz -d signoz -c "CREATE TABLE dashboards (id int, name text); INSERT INTO dashboards VALUES (1, 'AI usage');"

# --- obs_rollups -----------------------------------------------------------------
out=$(obs_rollups 2>&1); echo "$out" | sed 's/^/    /'
day() { date -j -v-${1}d +%Y-%m-%d; }
check "rollups: views created"                 "[[ \$(q \"SELECT count() FROM system.tables WHERE database='rollup' AND engine='MaterializedView'\") == 3 ]]"
check "rollups: metrics fill days ≤ the first log day (\$5 + \$4)" \
  "[[ \$(q \"SELECT sum(cost_usd) FROM rollup.usage_daily FINAL WHERE source='metrics'\") == 9 ]]"
check "rollups: the first (partial) log day isn't also counted from logs" \
  "[[ \$(q \"SELECT count() FROM rollup.usage_daily FINAL WHERE source='logs' AND day='$(day 3)'\") == 0 ]]"
check "rollups: day -1 from logs: \$4, 2 calls, 300 output tokens, 1 prompt" \
  "[[ \$(q \"SELECT concat(toString(sum(cost_usd)),' ',toString(sum(calls)),' ',toString(sum(output_tokens)),' ',toString(sum(prompts))) FROM rollup.usage_daily FINAL WHERE source='logs' AND day='$(day 1)' AND agent='claude'\") == '4 2 300 1' ]]"
check "rollups: Cursor's estimate counted (\$0.30)" \
  "[[ \$(q \"SELECT sum(cost_usd) FROM rollup.usage_daily FINAL WHERE agent='cursor'\") == 0.3 ]]"
check "rollups: Bash tool by program (bash:grep)" \
  "[[ \$(q \"SELECT tool FROM rollup.tools_daily FINAL\") == bash:grep ]]"
check "rollups: toolshelf runs after the first traces day (1 run, failed)" \
  "[[ \$(q \"SELECT concat(toString(sum(runs)),' ',toString(sum(failed))) FROM rollup.toolshelf_daily FINAL\") == '1 1' ]]"
# The hourly refresh recomputes the last 3 days: the same totals, no duplicates
q "SYSTEM REFRESH VIEW rollup.usage_daily_mv" >/dev/null; q "SYSTEM WAIT VIEW rollup.usage_daily_mv" >/dev/null
check "refresh: re-computed days replace, not add (FINAL)" \
  "[[ \$(q \"SELECT sum(cost_usd) FROM rollup.usage_daily FINAL WHERE source='logs' AND agent='claude'\") == 4 ]]"
out=$(obs_rollups 2>&1)
check "rollups again: no refill without --backfill" "[[ \$out == *'rollups in place'* ]]"

# --- obs_backup ------------------------------------------------------------------
out=$(obs_backup 2>&1); echo "$out" | sed 's/^/    /'
B=$(print -l $T/local/signoz-*(N/om[1]))
check "backup: clickhouse.zip, postgres.dump, BACKUP_INFO, row counts" \
  "[[ -s $B/clickhouse.zip && -s $B/postgres.dump && -f $B/BACKUP_INFO && -s $B/row_counts.tsv ]]"
check "backup: lists signoz_* and rollup"      "grep -q 'DATABASE rollup' $B/BACKUP_INFO && grep -q 'DATABASE signoz_logs' $B/BACKUP_INFO"
check "backup: records the image pins"         "grep -q \"clickhouse_image=$CH_IMG\" $B/BACKUP_INFO"
check "backup: through the symlink, into iCloud" "[[ -s $T/iCloud/Personal/Backups/signoz/${B:t}/clickhouse.zip && -L $T/Personal/Backups ]]"
check "backup: copied to the mounted disk"   "[[ -s $T/Volumes/Disk1/signoz/${B:t}/clickhouse.zip ]]"
check "backup: an unplugged disk is skipped, said so" "[[ \$out == *skipped*Unplugged*mounted* ]]"
check "backup: nothing left inside ClickHouse" "[[ -z \$(docker exec $CH ls /var/lib/clickhouse/backups/) ]]"

# --- disaster, then obs_restore -----------------------------------------------
q "INSERT INTO signoz_logs.logs_v2 VALUES (1, 0, {}, {}, {})"; q "DROP DATABASE rollup SYNC"
docker exec $PG psql -qU signoz -d signoz -c "DELETE FROM dashboards;"
out=$(OBS_RESTORE_YES=1 obs_restore $B 2>&1); echo "$out" | sed 's/^/    /'
check "restore: logs back to the backed-up rows" "[[ \$(q 'SELECT count() FROM signoz_logs.logs_v2') == 6 ]]"
check "restore: rollups back, same totals"     "[[ \$(q \"SELECT sum(cost_usd) FROM rollup.usage_daily FINAL\") == 13.3 ]]"
check "restore: refresh views back"            "[[ \$(q \"SELECT count() FROM system.view_refreshes WHERE database='rollup'\") == 3 ]]"
check "restore: Postgres back (dashboards row)" "[[ \$(docker exec $PG psql -tAU signoz -d signoz -c 'SELECT name FROM dashboards') == 'AI usage' ]]"
check "restore: row counts match the backup"   "[[ \$out == *'row counts match'* ]]"
check "restore: stopped and restarted the UI and ingester" "grep -q '^stop ingester signoz-signoz-0' $T/compose.log && grep -q '^start signoz-signoz-0 ingester' $T/compose.log"
check "restore: Postgres restored before the UI starts again" "[[ \$out == *'restoring Postgres'*'row counts match'* ]]"
check "restore: replicated tables are writable again" "q 'INSERT INTO signoz_logs.logs_v2 VALUES (2, 0, {}, {}, {})' && [[ \$(q 'SELECT count() FROM signoz_logs.logs_v2') == 7 ]]"
check "restore: nothing left inside ClickHouse" "[[ -z \$(docker exec $CH ls /var/lib/clickhouse/backups/) ]]"

# A backup ClickHouse can't restore (corrupt archive): the data from before comes back
C=$T/corrupt; cp -R $B $C; print garbage > $C/clickhouse.zip
q "INSERT INTO signoz_logs.logs_v2 VALUES (3, 0, {}, {}, {})"
out=$(OBS_RESTORE_YES=1 obs_restore $C 2>&1); echo "$out" | sed 's/^/    /'
check "failed restore: says the previous data is back" "[[ \$out == *'previous data is back'* ]]"
check "failed restore: the data is as it was (8 rows)" "[[ \$(q 'SELECT count() FROM signoz_logs.logs_v2') == 8 ]]"
check "failed restore: rollups still there"   "[[ \$(q \"SELECT sum(cost_usd) FROM rollup.usage_daily FINAL\") == 13.3 ]]"
check "failed restore: UI and ingester started again" "[[ \$(tail -1 $T/compose.log) == 'start signoz-signoz-0 ingester' ]]"
out=$(obs_restore $T/nothing 2>&1)
check "restore: refuses a folder that isn't a backup" "[[ \$out == usage:* ]]"
sed -i '' "s|^clickhouse_image=.*|clickhouse_image=clickhouse/clickhouse-server:99.1|" $B/BACKUP_INFO
out=$(OBS_RESTORE_YES=1 obs_restore $B 2>&1)
check "restore: refuses another ClickHouse version" "[[ \$out == *'Restore with the same version'* ]]"

# --- keep the newest OBS_BACKUP_KEEP ------------------------------------------
obs_backup >/dev/null 2>&1; sleep 1; obs_backup >/dev/null 2>&1
check "prune: newest 2 kept locally"           "(( \$(print -l $T/local/signoz-*(N/) | wc -l) == 2 ))"
check "prune: newest 2 kept in iCloud"         "(( \$(print -l $T/iCloud/Personal/Backups/signoz/signoz-*(N/) | wc -l) == 2 ))"

echo "\n$ok passed, $bad failed"
(( bad == 0 ))
