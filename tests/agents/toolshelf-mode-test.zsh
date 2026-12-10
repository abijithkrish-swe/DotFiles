#!/bin/zsh -f
# toolshelf_mode end to end in a throwaway home (never the real mode file):
# guide → status → overridden commands + an install → bouncer → report.
# The inventory is replaced by a file the test edits, so it's fast and exact.
# Run: zsh -f tests/agents/toolshelf-mode-test.zsh
cd ${0:A:h}/../.. || exit 1
T=$(mktemp -d); trap 'rm -rf $T' EXIT
export HOME=$T XDG_CONFIG_HOME=$T/.config XDG_STATE_HOME=$T/.local/state TSM_NO_EVENT=1
mkdir -p $XDG_CONFIG_HOME/agents $XDG_STATE_HOME/toolshelf $T/proj
source DotFiles/zsh.d/69-toolshelf-mode.zsh
print -l "brew	jq 1.7" "brew	git 2.50" > $T/inv
_tsm_inventory() { cat $T/inv; }

ok=0 bad=0
check() { if eval "$2"; then ((++ok)); echo "ok  $1"; else ((++bad)); echo "XX  $1"; fi; }
mode() { sed -n "s/^$1=//p" $XDG_CONFIG_HOME/agents/mode; }

out=$(toolshelf_mode 2>&1);                    check "status: bouncer by default" "[[ \$out == bouncer* ]]"
out=$(toolshelf_mode guide --until +2h --project $T/proj 2>&1)
check "guide: mode file says guide"            "[[ \$(mode mode) == guide ]]"
check "guide: until is about 2 h ahead"        "(( \$(mode until) - \$(date +%s) > 7100 && \$(mode until) - \$(date +%s) <= 7200 ))"
check "guide: project recorded (resolved path)" "[[ \$(mode project) == ${T:A}/proj ]]"
check "guide: snapshot taken"                  "[[ -s \$(mode snapshot)/before.txt ]]"
out=$(toolshelf_mode 2>&1);                    check "status: guide mode, scope shown" "[[ \$out == *'guide mode until'* && \$out == *$T/proj* ]]"
out=$(toolshelf_mode guide --until 25:99 2>&1); check "guide: bad time refused" "[[ \$out == *'bad time'* ]]"
out=$(toolshelf_mode guide --project /no/such/dir 2>&1); check "guide: missing project refused" "[[ \$out == *'not a folder'* ]]"

# the night: two overridden commands (one before guide mode, which must not count), an install
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
print -r -- '{"ts":"2000-01-01T00:00:00Z","source":"guard","guide":true,"action":"allowed","reason":"old","cwd":"/x","command":"old"}' >> $XDG_STATE_HOME/toolshelf/blocked.jsonl
print -r -- "{\"ts\":\"$now\",\"source\":\"guard\",\"guide\":true,\"action\":\"allowed\",\"reason\":\"Homebrew changes system tools\",\"cwd\":\"$T/proj\",\"command\":\"brew install wget\"}" >> $XDG_STATE_HOME/toolshelf/blocked.jsonl
print -r -- "{\"ts\":\"$now\",\"source\":\"run\",\"guide\":true,\"action\":\"allowed\",\"reason\":\"global package installs\",\"cwd\":\"$T/proj\",\"command\":\"npm i -g tsx\"}" >> $XDG_STATE_HOME/toolshelf/blocked.jsonl
print -l "brew	jq 1.7" "brew	wget 1.25" "npm-global (22.21.1)	tsx" > $T/inv   # git removed, wget + tsx added

out=$(toolshelf_mode bouncer 2>&1)
check "bouncer: mode file back to bouncer"     "[[ \$(mode mode) == bouncer ]]"
check "report: 2 overridden (not the old one)" "[[ \$out == *'would have refused (2)'* ]]"
check "report: groups by reason"               "[[ \$out == *'1× Homebrew changes system tools'* ]]"
check "report: installed wget with its undo"   "[[ \$out == *'wget 1.25'*'brew uninstall wget'* ]]"
check "report: npm global with its undo"       "[[ \$out == *tsx*'npm uninstall -g tsx'* ]]"
check "report: removed git"                    "[[ \$out == *'Removed or upgraded away (1)'*git* ]]"
check "report: saved, and shown again"         "[[ \$(toolshelf_mode report) == *'wget 1.25'* ]]"
out=$(toolshelf_mode bouncer 2>&1);            check "bouncer twice: no second report" "[[ \$out == 'Already in bouncer mode.' ]]"
out=$(toolshelf_mode reports 2>&1)
check "reports: lists the session with its counts" "[[ \$out == *ID*WHEN* && \$out == *\$(print -rl -- $XDG_STATE_HOME/toolshelf/guide/*(N/:t) | head -1)*' 2 '*' 2 '*' 1'* ]]"

# codex: adds the one-off approval settings only while guide mode covers the folder
mkdir -p $T/bin; print -r -- '#!/bin/sh
echo "$@"' > $T/bin/codex; chmod +x $T/bin/codex
commands[codex]=$T/bin/codex
toolshelf_mode guide --until +1h --project $T/proj >/dev/null
out=$(cd $T/proj && codex exec hi 2>/dev/null)
check "codex in a guide-mode project: run approval + never ask" "[[ \$out == *'tools.run.approval_mode=\"approve\"'*'approval_policy=\"never\"'*'exec hi'* ]]"
out=$(cd $T && codex exec hi 2>/dev/null)
check "codex outside the guide-mode project: unchanged" "[[ \$out == 'exec hi' ]]"
toolshelf_mode bouncer >/dev/null
out=$(cd $T/proj && codex exec hi 2>/dev/null)
check "codex in bouncer mode: unchanged"       "[[ \$out == 'exec hi' ]]"

# expired guide mode: the next interactive shell reports once
toolshelf_mode guide --until +1m >/dev/null
sed -i '' "s/^until=.*/until=$(( $(date +%s) - 5 ))/" $XDG_CONFIG_HOME/agents/mode
out=$(zsh -fic "export HOME=$T XDG_CONFIG_HOME=$XDG_CONFIG_HOME XDG_STATE_HOME=$XDG_STATE_HOME TSM_NO_EVENT=1; source $PWD/DotFiles/zsh.d/69-toolshelf-mode.zsh" 2>&1)
check "expired: next shell shows the report"   "[[ \$out == *'guide mode ended'* ]]"
check "expired: and switches to bouncer"       "[[ \$(mode mode) == bouncer ]]"

echo "\n$ok passed, $bad failed"
(( bad == 0 ))
