# 69) toolshelf_mode: bouncer (normal) or guide (trusted night runs)
#
#   toolshelf_mode                         status
#   toolshelf_mode guide [--until 08:00|+8h] [--project DIR]...
#                                          rules become notes until then (default: next 08:00,
#                                          all projects; --project limits it, repeatable)
#   toolshelf_mode bouncer                 back to normal now, and show the morning report
#   toolshelf_mode reports                 list past sessions: ID, when, counts
#   toolshelf_mode report [ID]             show a report again (default: the latest)
#
# Bouncer: the guard hook and toolshelf `run` refuse blocklisted commands, as
# always. Guide: those commands run and are logged instead, except [always]
# rules (sudo, writing the guardrails, the config commands, Xcode's settings,
# this command). The sandbox stays the same in both modes, and secrets stay
# unreadable. Guide mode ends on its own at --until.
#
# Starting guide mode snapshots what's installed (Homebrew, global npm/pip/
# cargo/go/uv/pipx packages, ~/Components, ~/.local/bin, apps, LaunchAgents,
# Docker images). Ending it (bouncer, or the next shell after it expired)
# snapshots again and writes the report: every overridden command, grouped,
# and every install or removal, with the command that undoes it. It also
# sends a toolshelf.guide_report event to SigNoz (Telegram alert).
# `guide` while guide mode is on extends that session (one report); after it
# expired unreported, it writes that report first. Docker unreachable at either
# end: images aren't compared (noted in the report) rather than listed as removed.
#
# State: ~/.config/agents/mode (agents can't write it, and the blocklist stops
# them running this command), reports in ~/.local/state/toolshelf/guide/<id>/.
# Design: Docs/AgentComponents.md, "Guide mode".

_TSM_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/agents/mode"
_TSM_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/toolshelf/guide"

_tsm_get() { [[ -f $_TSM_FILE ]] && sed -n "s/^$1=//p" $_TSM_FILE | head -1; }

# "YYYY-mm-dd HH:MM" → epoch, and a file's mtime as text (BSD vs GNU date/stat)
if [[ $OSTYPE == darwin* ]]; then
  _tsm_epoch() { date -j -f '%Y-%m-%d %H:%M' "$1" +%s; }
  _tsm_mtime_fmt() { date -r "$(stat -f %m "$1")" "$2"; }
else
  _tsm_epoch() { date -d "$1" +%s; }
  _tsm_mtime_fmt() { date -r "$1" "$2"; }
fi

# Is guide mode on (not expired) for this folder (default: $PWD)? Same rule as
# guard.sh and toolshelf: no project= lines means every folder.
_tsm_guide_on() {
  emulate -L zsh
  [[ $(_tsm_get mode) == guide ]] || return 1
  local u=$(_tsm_get until) dir=${1:-$PWD} p
  [[ $u == <-> && $u -gt $(date +%s) ]] || return 1
  local -a projects; projects=(${(f)"$(sed -n 's/^project=//p' $_TSM_FILE)"})
  (( $#projects )) || return 0
  dir=${dir:A}
  for p in $projects; do [[ $dir == $p || $dir == $p/* ]] && return 0; done
  return 1
}

# codex: in guide mode (for this folder), Codex shouldn't stop at night either.
# One-off settings for this launch only (config.toml is unchanged):
#   toolshelf's run tool runs without asking (toolshelf still checks and logs);
#   approval_policy=never: Codex never asks; a command its own sandbox refuses
#   fails back to the agent instead (stricter, not looser).
# The ChatGPT app's Codex doesn't go through this: change its approval there.
codex() {
  local bin=${commands[codex]:-/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex}
  [[ -x $bin ]] || { print -u2 "codex: not found"; return 127; }
  if _tsm_guide_on; then
    print -u2 "codex: guide mode until $(date -r $(_tsm_get until) +%H:%M): toolshelf run and Codex won't stop to ask"
    "$bin" -c 'mcp_servers.toolshelf.tools.run.approval_mode="approve"' -c 'approval_policy="never"' "$@"
  else
    "$bin" "$@"
  fi
}
# Prefix each input line with "<section><TAB>" (awk: macOS sed has no \t).
_tsm_tag() { awk -v s="$1" 'NF {print s "\t" $0}'; }

# One "section<TAB>item" line per installed thing. Each source is optional and
# quick; a missing tool or a stopped Docker just leaves its section empty.
_tsm_inventory() {
  emulate -L zsh
  setopt null_glob
  local n p d
  if (( $+commands[brew] )); then
    brew list --formula --versions 2>/dev/null | _tsm_tag brew
    brew list --cask --versions 2>/dev/null | _tsm_tag brew-cask
  fi
  for n in ~/Components/Node/*/bin/npm /opt/homebrew/bin/npm; do
    [[ -x $n ]] || continue
    d=${n:h:h}
    PATH=${n:h}:$PATH $n ls -g --depth=0 --parseable 2>/dev/null | tail -n +2 \
      | sed 's|.*/node_modules/||' | _tsm_tag "npm-global (${d:t})"
  done
  for p in /usr/bin/python3 ~/Components/Python/*/bin/python3; do
    [[ -x $p ]] || continue
    if [[ $p == /usr/bin/python3 ]]; then $p -m pip list --user --format=freeze 2>/dev/null
    else $p -m pip list --format=freeze 2>/dev/null; fi | _tsm_tag "pip (${p:h:h:t})"
  done
  (( $+commands[pipx] )) && pipx list --short 2>/dev/null | _tsm_tag pipx
  (( $+commands[uv] )) && uv tool list 2>/dev/null | grep -v '^-' | _tsm_tag uv-tool
  for d in "${CARGO_HOME:-$HOME/.cargo}/bin" "${GOPATH:-$HOME/go}/bin" ~/.local/bin; do
    [[ -d $d ]] && print -rl -- $d/*(N:t) | _tsm_tag "bin ${d/#$HOME/~}"
  done
  print -rl -- ~/Components/*/*(N/) | sed "s|^$HOME/Components/||" | _tsm_tag components
  print -rl -- /Applications/*.app(N:t) ~/Applications/*.app(N:t) | _tsm_tag app
  print -rl -- ~/Library/LaunchAgents/*(N:t) | _tsm_tag launch-agent
  if (( $+commands[docker] )); then
    # Colima stopped (or another context): say so, or every image would look
    # removed (the 13–18 Dec reports listed 20 "removed" images that were there).
    if docker info >/dev/null 2>&1; then
      docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -v '<none>' | _tsm_tag docker-image
    else
      print -r -- $'meta\tdocker-unreachable'
    fi
  fi
  return 0
}

# How to undo an install, per section.
_tsm_undo() {
  local sec=$1 item=$2 name=${2%% *}
  case $sec in
    brew)            print -r -- "brew uninstall $name" ;;
    brew-cask)       print -r -- "brew uninstall --cask $name" ;;
    npm-global*)     print -r -- "npm uninstall -g $name   # with the Node in ${${sec#*\(}%\)}" ;;
    pip*)            print -r -- "${${sec#*\(}%\)} python: pip uninstall ${name%%==*}" ;;
    pipx)            print -r -- "pipx uninstall $name" ;;
    uv-tool)         print -r -- "uv tool uninstall $name" ;;
    bin*)            print -r -- "rm ${sec#bin }/$name" ;;
    components)      print -r -- "rm -rf ~/Components/$item   # and its manifest line, if any" ;;
    app)             print -r -- "move /Applications/$item to the Trash" ;;
    launch-agent)    print -r -- "launchctl unload ~/Library/LaunchAgents/$item && rm ~/Library/LaunchAgents/$item" ;;
    docker-image)    print -r -- "docker rmi $item" ;;
    *)               print -r -- "(remove $item by hand)" ;;
  esac
}

# Write the report for a guide session (its directory), print it, send the event.
_tsm_report() {
  emulate -L zsh
  local dir=$1 started=$2 ended=$3 r=$1/report.txt sec item n_over n_add n_rm
  _tsm_inventory | LC_ALL=C sort -u > $dir/after.txt
  local start_iso=$(date -u -r $started +%Y-%m-%dT%H:%M:%SZ) end_iso=$(date -u -r $ended +%Y-%m-%dT%H:%M:%SZ)
  local log="${XDG_STATE_HOME:-$HOME/.local/state}/toolshelf/blocked.jsonl"
  local -a over
  [[ -f $log ]] && over=("${(@f)$(jq -r --arg s $start_iso --arg e $end_iso \
    'select(.guide == true and .ts >= $s and .ts <= $e)
     | "\(.source)\t\(.reason)\t\((.cwd // "") | split("/") | last)\t\(.command | gsub("\n"; " ⏎ ") | .[0:110])"' $log 2>/dev/null)}")
  over=(${over:#})
  local -a added removed
  added=("${(@f)$(LC_ALL=C comm -13 $dir/before.txt $dir/after.txt)}"); added=(${added:#})
  removed=("${(@f)$(LC_ALL=C comm -23 $dir/before.txt $dir/after.txt)}"); removed=(${removed:#})
  added=(${added:#meta$'\t'*}) removed=(${removed:#meta$'\t'*})
  # Docker unreachable at either end: its images weren't compared.
  local docker_note=""
  if grep -q $'^meta\tdocker-unreachable' $dir/before.txt $dir/after.txt 2>/dev/null; then
    added=(${added:#docker-image$'\t'*}) removed=(${removed:#docker-image$'\t'*})
    docker_note="Docker images: not compared (Docker wasn't reachable when guide mode started or ended)"
  fi
  n_over=$#over n_add=$#added n_rm=$#removed
  {
    print "toolshelf guide mode: $(date -r $started '+%a %d %b %H:%M') → $(date -r $ended '+%a %d %b %H:%M')"
    print "scope: ${$(_tsm_get_projects $dir):-all projects}"
    print
    print "== Commands that bouncer mode would have refused ($n_over)"
    if (( n_over )); then
      print -rl -- $over | awk -F'\t' '{k=$2; c[k]++; if (c[k]<=5) ex[k]=ex[k] "\n      [" $1 ", " $3 "] " $4} END {for (k in c) printf "  %3d× %s%s\n", c[k], k, ex[k]}'
    else print "  none"; fi
    print
    print "== Installed while guide mode was on ($n_add)"
    if (( n_add )); then
      for line in $added; do sec=${line%%$'\t'*} item=${line#*$'\t'}
        printf '  + %-22s %-40s undo: %s\n' "$sec" "$item" "$(_tsm_undo $sec $item)"; done
    else print "  none"; fi
    print
    print "== Removed or upgraded away ($n_rm)"
    if (( n_rm )); then for line in $removed; do printf '  - %-22s %s\n' "${line%%$'\t'*}" "${line#*$'\t'}"; done
    else print "  none"; fi
    [[ -n $docker_note ]] && print "  ($docker_note)"
    print
    print "Full log: jq 'select(.guide == true)' $log   ·   this report: $r"
  } > $r
  cat $r
  # SigNoz event (Telegram alert "Guide mode report"). Best effort, in the background.
  [[ -n $TSM_NO_EVENT ]] && return 0   # tests
  local summary="Guide mode ended: $n_over overridden commands, $n_add installed, $n_rm removed. Run: toolshelf_mode report"
  local now=$(date +%s)000000000
  ( curl -s -o /dev/null --noproxy '*' -m 2 -H 'Content-Type: application/json' \
      --data-binary "$(jq -nc --arg ts $now --arg s "$summary" --arg o $n_over --arg a $n_add --arg m $n_rm \
        '{resourceLogs:[{resource:{attributes:[{key:"service.name",value:{stringValue:"toolshelf"}}]},
          scopeLogs:[{scope:{name:"toolshelf-mode"},logRecords:[{timeUnixNano:$ts,body:{stringValue:$s},
          attributes:[{key:"event.name",value:{stringValue:"toolshelf.guide_report"}},
            {key:"summary",value:{stringValue:$s}},
            {key:"overridden",value:{intValue:$o}},{key:"installed",value:{intValue:$a}},{key:"removed",value:{intValue:$m}}]}]}]}]}')" \
      http://localhost:4318/v1/logs >/dev/null 2>&1 & ) 2>/dev/null
  return 0
}
_tsm_get_projects() { [[ -f $1/projects ]] && print -r -- "${(j:, :)${(f)"$(<$1/projects)"}}"; }

# Guide mode over (now, or found expired): report once, back to bouncer.
_tsm_finish() {
  emulate -L zsh
  local dir=$(_tsm_get snapshot) started=$(_tsm_get started) until=$(_tsm_get until) ended=$(date +%s)
  [[ -n $until && $until -lt $ended ]] && ended=$until
  print -r -- "mode=bouncer" > $_TSM_FILE
  if [[ -n $dir && -d $dir ]]; then
    _tsm_report $dir ${started:-$ended} $ended
  else
    print "Back in bouncer mode (no guide-mode snapshot found, so no report)."
  fi
}

toolshelf_mode() {
  emulate -L zsh
  local cmd=${1:-status}; shift 2>/dev/null
  case $cmd in
    status)
      local m=$(_tsm_get mode) u=$(_tsm_get until)
      if [[ $m == guide && -n $u && $u -gt $(date +%s) ]]; then
        print "guide mode until $(date -r $u '+%a %H:%M') ($(( (u - $(date +%s)) / 60 )) min left)"
        local -a p; p=(${(f)"$(sed -n 's/^project=//p' $_TSM_FILE)"})
        print "  scope: ${${(j:, :)p}:-all projects}"
        print "  overridden so far: $(jq -s --arg s $(date -u -r $(_tsm_get started) +%Y-%m-%dT%H:%M:%SZ) \
          '[.[] | select(.guide == true and .ts >= $s)] | length' \
          ${XDG_STATE_HOME:-$HOME/.local/state}/toolshelf/blocked.jsonl 2>/dev/null || echo 0)"
      elif [[ $m == guide ]]; then
        print "guide mode expired at $(date -r ${u:-0} '+%a %H:%M'); run: toolshelf_mode bouncer  (shows the report)"
      else
        print "bouncer mode (normal). Start a trusted night run with: toolshelf_mode guide [--until 08:00] [--project DIR]"
      fi ;;
    guide)
      local until="" t p
      local -a projects
      while (( $# )); do
        case $1 in
          --until) t=$2; shift 2
            if [[ $t == +<->h ]]; then until=$(( $(date +%s) + ${${t#+}%h} * 3600 ))
            elif [[ $t == +<->m ]]; then until=$(( $(date +%s) + ${${t#+}%m} * 60 ))
            elif [[ $t == <->:<-> ]]; then
              until=$(_tsm_epoch "$(date +%Y-%m-%d) $t" 2>/dev/null) || { print "bad time: $t"; return 1; }
              (( until <= $(date +%s) )) && until=$(( until + 86400 ))
            else print "usage: --until HH:MM | +Nh | +Nm"; return 1; fi ;;
          --project) [[ -d $2 ]] || { print "not a folder: $2"; return 1; }
            projects+=(${2:A}); shift 2 ;;
          *) print "usage: toolshelf_mode guide [--until 08:00|+8h] [--project DIR]..."; return 1 ;;
        esac
      done
      if [[ -z $until ]]; then
        until=$(_tsm_epoch "$(date +%Y-%m-%d) 08:00")
        (( until <= $(date +%s) )) && until=$(( until + 86400 ))
      fi
      # Already in guide mode: overwriting the mode file would orphan that
      # session (no report ever; 4 of 12 sessions in Dec 2026). Still on →
      # same session, new end time (and the new scope, if given). Expired but
      # not closed yet (no new shell since) → its report first, then a new one.
      if [[ $(_tsm_get mode) == guide ]]; then
        local old_until=$(_tsm_get until)
        if [[ $old_until == <-> && $old_until -gt $(date +%s) && -d $(_tsm_get snapshot) ]]; then
          local -a keep; keep=(${(f)"$(sed -n 's/^project=//p' $_TSM_FILE)"})
          (( $#projects )) || projects=($keep)
          { print "mode=guide"; print "until=$until"; print "started=$(_tsm_get started)"; print "snapshot=$(_tsm_get snapshot)"
            for p in $projects; do print "project=$p"; done } > $_TSM_FILE.tmp && mv $_TSM_FILE.tmp $_TSM_FILE
          if (( $#projects )); then print -rl -- $projects > $(_tsm_get snapshot)/projects
          else rm -f $(_tsm_get snapshot)/projects; fi
          print "Guide mode was already on (since $(date -r $(_tsm_get started) '+%a %H:%M')): same session, now until $(date -r $until '+%a %H:%M'), ${${(j:, :)projects}:-all projects}."
          print "One report covers the whole session. Agents keep running; nothing to reconnect."
          return 0
        fi
        print "The last guide session expired without a report; writing it first:"
        _tsm_finish
        print
      fi
      local id=$(date +%Y%m%d-%H%M) now=$(date +%s) n=2
      # A second session in the same minute gets its own folder.
      local base=$id
      while [[ -e $_TSM_DIR/$id ]]; do id=$base-$n; (( n++ )); done
      local dir=$_TSM_DIR/$id; mkdir -p $dir
      print -n "Snapshotting what's installed… "
      _tsm_inventory | LC_ALL=C sort -u > $dir/before.txt
      print "$(wc -l < $dir/before.txt | tr -d ' ') items."
      (( $#projects )) && print -rl -- $projects > $dir/projects
      { print "mode=guide"; print "until=$until"; print "started=$now"; print "snapshot=$dir"
        for p in $projects; do print "project=$p"; done } > $_TSM_FILE.tmp && mv $_TSM_FILE.tmp $_TSM_FILE
      print "Guide mode until $(date -r $until '+%a %H:%M'), ${${(j:, :)projects}:-all projects}."
      print "Agents' blocked commands now run and are logged; [always] rules still block; the sandbox is unchanged."
      print "Reconnect nothing: the guard and toolshelf read the mode on every command."
      print "Morning: toolshelf_mode bouncer  (or it ends at $(date -r $until '+%H:%M') and the next shell shows the report)" ;;
    bouncer)
      if [[ $(_tsm_get mode) == guide ]]; then _tsm_finish
      else print "Already in bouncer mode."; fi ;;
    reports)
      local d line
      local -a ds; ds=($_TSM_DIR/*(N/On))
      (( $#ds )) || { print "No guide-mode sessions yet."; return 0; }
      printf '%-15s %-30s %10s %10s %8s\n' ID WHEN OVERRIDDEN INSTALLED REMOVED
      for d in $ds; do
        if [[ -f $d/report.txt ]]; then
          line=$(head -1 $d/report.txt | sed 's/^toolshelf guide mode: //')
          printf '%-15s %-30s %10s %10s %8s\n' ${d:t} "$line" \
            $(sed -n 's/^== Commands that bouncer mode would have refused (\([0-9]*\)).*/\1/p' $d/report.txt) \
            $(sed -n 's/^== Installed while guide mode was on (\([0-9]*\)).*/\1/p' $d/report.txt) \
            $(sed -n 's/^== Removed or upgraded away (\([0-9]*\)).*/\1/p' $d/report.txt)
        else
          printf '%-15s %-30s %s\n' ${d:t} "started $(_tsm_mtime_fmt $d/before.txt '+%a %d %b %H:%M')" "(running or not reported yet)"
        fi
      done
      print "\nShow one: toolshelf_mode report <ID>" ;;
    report)
      local d=${1:+$_TSM_DIR/$1}
      [[ -z $d ]] && d=$(print -rl -- $_TSM_DIR/*(N/om[1]))
      [[ -f $d/report.txt ]] && cat $d/report.txt || print "No report yet${1:+ for $1}. Reports: ${$(print -rl -- $_TSM_DIR/*(N/:t))//$'\n'/ }" ;;
    *) print "usage: toolshelf_mode [status|guide [--until 08:00|+8h] [--project DIR]...|bouncer|reports|report [ID]]"; return 1 ;;
  esac
  return 0
}

# A new interactive shell after guide mode expired: write and show the report once.
if [[ -o interactive && $(_tsm_get mode) == guide ]]; then
  _tsm_u=$(_tsm_get until)
  if [[ -n $_tsm_u && $_tsm_u -le $(date +%s) ]]; then
    print "toolshelf: guide mode ended at $(date -r $_tsm_u '+%a %H:%M'). Morning report:"
    _tsm_finish
  fi
  unset _tsm_u
fi
