# deploy-test.zsh — install_copy.sh deploy/agents into throwaway fake homes.
#
#   zsh -f tests/installer/deploy-test.zsh
#
# Guards against the installer stopping silently under `set -e`: a function
# whose last command is a false `[ test ] && …` returns 1, and inside the
# `deploy_pairs | while …` loops that ended the whole run after the backup,
# before anything was applied. The fake homes are small on purpose: never
# copy real ~/.config folders (Colima's holds a 100 GB VM disk).
emulate -L zsh
here="${${(%):-%x}:A:h}"
repo="${here:h:h}"
tmp="${TMPDIR:-/tmp}"
local -i ok=0 bad=0
check() { if eval "$2"; then (( ok++ )); print -r -- "ok  $1"; else (( bad++ )); print -r -- "XX  $1"; fi }

mkhome() {   # minimal home + the states that used to break deploy
  local h=$(mktemp -d "$tmp/deploy-test-home.XXXXXX")
  mkdir -p $h/.config/colima/default $h/.config/git $h/.zsh.d
  print 'cpu: 2' >| $h/.config/colima/default/colima.yaml   # a VM's own file, no template yet
  printf '[user]\n  name = Test\n  email = test@example.com\n' >| $h/.config/git/identity
  print -r -- "$h"
}

# 1. deploy completes and applies everything
h=$(mkhome)
out=$(cd $repo && HOME=$h sh install_copy.sh deploy --force 2>&1); rc=$?
check "deploy exits 0"                             "(( rc == 0 ))"
check "deploy reports completion"                  "[[ \$out == *'deploy complete'* ]]"
check "~/.zshrc deployed"                          "cmp -s $repo/DotFiles/zshrc $h/.zshrc"
check "~/.zsh.d mirrored (same file list)"         "[[ \"\$(cd $repo/DotFiles/zsh.d && find . -type f | sort)\" == \"\$(cd $h/.zsh.d && find . -type f | sort)\" ]]"
check "merge dir that existed without the repo file gets it (colima template)" "[[ -f $h/.config/colima/_templates/default.yaml ]]"
check "the VM's own colima file is left alone"     "[[ \$(<$h/.config/colima/default/colima.yaml) == 'cpu: 2' ]]"
check "a new config dir is created (signoz)"       "[[ -f $h/.config/signoz/casting.yaml ]]"
# macOS keeps the git settings it had before config.macos/config.linux
# (--global alone skips [include] files; git itself follows them)
g() { HOME=$h XDG_CONFIG_HOME=$h/.config GIT_CONFIG_NOSYSTEM=1 git config --global --includes --get-all "$1" 2>/dev/null | tr '\n' ' ' }
check "git platform file → config.macos"           "grep -q config.macos $h/.config/git/platform"
check "git: corporate proxy as before"             "[[ \$(g http.proxy) == 'http://127.0.0.1:3128 ' ]]"
check "git: osxkeychain helper as before"          "[[ \$(g credential.helper) == 'osxkeychain ' ]]"
check "git: editor /usr/bin/vim as before"         "[[ \$(g core.editor) == '/usr/bin/vim ' ]]"
check "git: identity still included"               "[[ \$(g user.name) == 'Test ' ]]"
check "macOS deploy keeps docker + colima configs" "[[ -f $h/.config/docker/config.json && -d $h/.config/colima/_templates ]]"
check "macOS deploy prints no Linux tool report"   "[[ \$out != *'Tools the shell setup uses'* ]]"
# a login shell from the deployed files: nothing on stderr, same modules as before
# (TERM set: the toolshelf sandbox has TERM=dumb, which starship reports)
zerr=$(TERM=xterm-256color HOME=$h ZDOTDIR=$h zsh -i -c true 2>&1 >/dev/null)
check "zsh -i from the deployed home: no errors"   "[[ -z \$zerr ]]"
[[ -z $zerr ]] || print -r -- "    stderr: ${zerr[1,400]}"
check "zsh -i: macOS, nothing skipped"             "[[ \$(TERM=xterm-256color HOME=$h ZDOTDIR=$h zsh -i -c 'print -r -- \$DOTFILES_OS \${#DOTFILES_SKIP}' 2>/dev/null | tail -1) == 'macos 0' ]]"
rm -rf $h

# 2. agents with only ~/.claude (no ~/.config/claude-personal), and with neither
h=$(mkhome); mkdir -p $h/.claude
(cd $repo && HOME=$h sh install_copy.sh deploy --force >/dev/null 2>&1)
out=$(cd $repo && HOME=$h sh install_copy.sh agents 2>&1); rc=$?
check "agents exits 0 with only ~/.claude"         "(( rc == 0 ))"
check "agents merged ~/.claude/settings.json"      "grep -q guard.sh $h/.claude/settings.json"
check "telemetry label for ~/.claude is claude"    "grep -q '\"OTEL_RESOURCE_ATTRIBUTES\": \"agent.config=claude\"' $h/.claude/settings.json"
check "telemetry goes to 127.0.0.1 (not localhost)" "grep -q '\"OTEL_EXPORTER_OTLP_ENDPOINT\": \"http://127.0.0.1:4317\"' $h/.claude/settings.json"
# both configs: each gets its own label; an existing env key of the user's is kept
mkdir -p $h/.config/claude-personal
print -r -- '{"env": {"MY_OWN_VAR": "keep-me"}}' >| $h/.config/claude-personal/settings.json
out=$(cd $repo && HOME=$h sh install_copy.sh agents 2>&1); rc=$?
check "agents exits 0 with both configs"           "(( rc == 0 ))"
check "telemetry label for claude-personal is myclaude" "grep -q '\"OTEL_RESOURCE_ATTRIBUTES\": \"agent.config=myclaude\"' $h/.config/claude-personal/settings.json"
check "the user's own env keys are kept"           "grep -q '\"MY_OWN_VAR\": \"keep-me\"' $h/.config/claude-personal/settings.json"
check "a re-run changes nothing"                   "[[ \"\$(cd $repo && HOME=$h sh install_copy.sh agents 2>&1 | grep -c 'env\\.')\" == 0 ]]"
# status line: ours replaces an older one; a re-run leaves it alone
jq '.statusLine = {"type":"command","command":"/old/statusline-command.sh"}' $h/.claude/settings.json >| $h/sl.json && mv $h/sl.json $h/.claude/settings.json
out=$(cd $repo && HOME=$h sh install_copy.sh agents 2>&1); rc=$?
check "statusLine replaced, old one reported"      "[[ \$(jq -r .statusLine.command $h/.claude/settings.json) == '\$HOME/.config/agents/claude-statusline.sh' && \$(jq -r .statusLine.refreshInterval $h/.claude/settings.json) == 5 ]] && print -r -- \"\$out\" | grep -q 'was /old/statusline-command.sh'"
check "statusLine: a re-run changes nothing"       "! (cd $repo && HOME=$h sh install_copy.sh agents 2>&1 | grep -q statusLine)"
# retired entries go; the user's own deny entries stay; guard hook covers toolshelf run (guide mode)
print -r -- '{"permissions": {"ask": ["mcp__toolshelf__run"], "deny": ["Bash(brew install:*)", "Bash(my-own:*)", "Bash(sudo:*)"]}}' >| $h/.config/claude-personal/settings.json
out=$(cd $repo && HOME=$h sh install_copy.sh agents 2>&1); rc=$?
check "retired deny entries are removed"           "! grep -q 'brew install' $h/.config/claude-personal/settings.json"
check "the user's own deny entries are kept"       "grep -q 'Bash(my-own:\\*)' $h/.config/claude-personal/settings.json"
check "sudo deny stays (not retired)"              "grep -q 'Bash(sudo:\\*)' $h/.config/claude-personal/settings.json"
check "the guard hook also covers toolshelf run"   "grep -q 'Bash|mcp__toolshelf__run' $h/.config/claude-personal/settings.json"
check "the retired note isn't copied into settings" "! grep -q '\"retired\"' $h/.config/claude-personal/settings.json"
check "the old ask rule for toolshelf run is removed" "! grep -q '\"mcp__toolshelf__run\"' $h/.config/claude-personal/settings.json"
rm -rf $h/.claude $h/.config/claude-personal
out=$(cd $repo && HOME=$h sh install_copy.sh agents 2>&1); rc=$?
check "agents exits 0 with no Claude config at all" "(( rc == 0 ))"
rm -rf $h

# 3. fold-back warns when both sides changed (2026-11-19: folding the home
# manifest dropped a docker pin the repo had). Answers go to /dev/tty, so
# `script` gives the run a terminal. Only "q" is ever sent: it aborts before
# anything is written, so the real repo is never touched.
h=$(mkhome)
(cd $repo && HOME=$h sh install_copy.sh deploy --force >/dev/null 2>&1)
conf=$h/.config/components/components.conf
repo_line=$(grep -m1 '^node .*docker=' $conf)
grep -vxF -- "$repo_line" $conf >| $conf.new && print 'jdk       99.0.1' >> $conf.new && mv $conf.new $conf
before=$(cd $repo && git status --porcelain)
out=$(cd $repo && { sleep 3; print q; sleep 1 } | HOME=$h script -q /dev/null sh install_copy.sh deploy 2>&1 | tr -d '\r')
check "fold warns that the repo has lines home lacks" "[[ \$out == *'[y] fold would DROP them from the repo'* ]]"
check "it names the repo-only line"                 "[[ \$out == *\"repo only: \$repo_line\"* ]]"
check "and the home-only line"                      "[[ \$out == *'home only: jdk       99.0.1'* ]]"
check "q aborts with nothing written"               "[[ \$out == *'deploy aborted. Nothing was written.'* && \"\$(cd $repo && git status --porcelain)\" == \"\$before\" ]]"
(( bad )) && print -r -- "--- deploy output (last 15 lines):" && print -r -- "${(F)${(f)out}[-15,-1]}"
rm -rf $h

# 4. Mission Control hooks: offered by agents only when Mission Control is
# cloned, default no, refreshed when already there, removable, and "not ready
# yet" reported. A fake scripts/claude-hooks.sh behaves like Mission Control's
# (install | remove | status; exit 3 while the file NOTREADY exists).
h=$(mkhome); mkdir -p $h/.claude $h/.config/claude-personal
(cd $repo && HOME=$h sh install_copy.sh deploy --force >/dev/null 2>&1)
print -r -- '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine.sh"}]}]}}' >| $h/.claude/settings.json
mcd=$h/Projects/mission-control; mkdir -p $mcd/scripts
cat >| $mcd/scripts/claude-hooks.sh <<'EOF'
#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
s="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
[ -s "$s" ] || echo '{}' > "$s"
re='apps/cli/src/main\.ts observe'
strip='.hooks = ((.hooks // {}) | map_values(map(.hooks |= map(select((.command // "") | test($re) | not))) | map(select(.hooks | length > 0))) | with_entries(select(.value | length > 0)))'
case "$1" in
  install)
    [ ! -e "$root/NOTREADY" ] || { echo "Mission Control hooks not added: no hub is set up" >&2; exit 3; }
    e="{\"hooks\":[{\"type\":\"command\",\"command\":\"${MC_NODE:-node} $root/apps/cli/src/main.ts observe --guild personal\",\"timeout\":2}]}"
    jq --arg re "$re" --argjson e "$e" "$strip | reduce (\"SessionStart\",\"UserPromptSubmit\",\"Notification\",\"PermissionRequest\",\"Stop\",\"SessionEnd\") as \$k (.; .hooks[\$k] += [\$e])" "$s" > "$s.t" && cat "$s.t" > "$s" && rm "$s.t"
    echo "Mission Control hooks: 6 added to $s" ;;
  remove)
    jq --arg re "$re" "$strip" "$s" > "$s.t" && cat "$s.t" > "$s" && rm "$s.t"
    echo "Mission Control hooks: removed from $s" ;;
  status) echo "Mission Control hooks: ? in $s" ;;
esac
EOF
mccount() { jq '[.hooks[]?[]?.hooks[]? | select(.command|test("main\\.ts observe"))] | length' $1 }
print n >| $h/no; print y >| $h/yes
touch $mcd/NOTREADY
out=$(cd $repo && HOME=$h MC_TTY=$h/yes sh install_copy.sh agents 2>&1); rc=$?
check "not ready yet (exit 3): agents still exits 0"     "(( rc == 0 ))"
check "  says why and what to run later, adds nothing"   "[[ \$out == *'no hub is set up'* && \$out == *'install_copy.sh mission-control'* ]] && (( \$(mccount $h/.claude/settings.json) == 0 ))"
rm $mcd/NOTREADY
out=$(cd $repo && HOME=$h MC_TTY=$h/no sh install_copy.sh agents 2>&1); rc=$?
check "agents with Mission Control, answer no: exits 0"  "(( rc == 0 ))"
check "  it asks, and adds nothing"                      "[[ \$out == *'Will this device run Mission Control?'* ]] && (( \$(mccount $h/.claude/settings.json) == 0 ))"
out=$(cd $repo && HOME=$h MC_TTY=$h/yes sh install_copy.sh agents 2>&1); rc=$?
check "answer yes: 6 hooks in each config"               "(( rc == 0 && \$(mccount $h/.claude/settings.json) == 6 && \$(mccount $h/.config/claude-personal/settings.json) == 6 ))"
check "  the user's own Stop hook is kept"               "grep -q 'mine.sh' $h/.claude/settings.json"
check "  so is the guard hook"                           "grep -q 'guard.sh' $h/.claude/settings.json"
out=$(cd $repo && HOME=$h MC_TTY=$h/no sh install_copy.sh agents 2>&1); rc=$?
check "already set up: refreshed without asking, still 6" "[[ \$out == *'refreshing paths'* && \$out != *'Will this device'* ]] && (( \$(mccount $h/.claude/settings.json) == 6 ))"
out=$(cd $repo && HOME=$h sh install_copy.sh mission-control --remove 2>&1); rc=$?
check "--remove: none left, own hook kept"               "(( rc == 0 && \$(mccount $h/.claude/settings.json) == 0 && \$(mccount $h/.config/claude-personal/settings.json) == 0 )) && grep -q 'mine.sh' $h/.claude/settings.json"
out=$(cd $repo && HOME=$h MC_TTY=$h/yes sh install_copy.sh mission-control 2>&1)
check "the Node given to it is an approved one (MC_NODE)" "grep -q 'Components/Node/26' $h/.claude/settings.json || ! ls $h/Components/Node/26* >/dev/null 2>&1"
rm -rf $mcd
out=$(cd $repo && HOME=$h sh install_copy.sh mission-control --remove 2>&1); rc=$?
check "--remove after the clone is gone still works"     "(( rc == 0 && \$(mccount $h/.claude/settings.json) == 0 ))"
out=$(cd $repo && HOME=$h MC_TTY=$h/yes sh install_copy.sh agents 2>&1); rc=$?
check "no Mission Control: no question"                  "(( rc == 0 )) && [[ \$out != *'Mission Control'* ]]"
rm -rf $h

# 5. AIOrca / ACN deny rules: read from AIOrca's own snippet when it's cloned
h=$(mkhome); mkdir -p $h/.claude
(cd $repo && HOME=$h sh install_copy.sh deploy --force >/dev/null 2>&1)
mkdir -p $h/Projects/Personal/AIOrca/skills
print -r -- '{"permissions":{"deny":["Read(~/.acn/*/keys/**)","Edit(~/.acn/**)"]}}' >| $h/Projects/Personal/AIOrca/skills/settings-snippet.json
print n >| $h/no; print y >| $h/yes
acn() { jq '[.permissions.deny[]? | select(test("acn"))] | length' $h/.claude/settings.json }
out=$(cd $repo && HOME=$h MC_TTY=$h/no sh install_copy.sh agents 2>&1); rc=$?
check "agents with AIOrca, answer no: asks, adds nothing" "(( rc == 0 && \$(acn) == 0 )) && [[ \$out == *'Will this device run AIOrca'* ]]"
out=$(cd $repo && HOME=$h MC_TTY=$h/yes sh install_copy.sh agents 2>&1); rc=$?
check "answer yes: both rules added, guard kept"         "(( rc == 0 && \$(acn) == 2 )) && grep -q 'guard.sh' $h/.claude/settings.json"
out=$(cd $repo && HOME=$h MC_TTY=$h/no sh install_copy.sh agents 2>&1); rc=$?
check "already there: no question, no duplicates"        "(( rc == 0 && \$(acn) == 2 )) && [[ \$out != *'Will this device run AIOrca'* ]]"
rm -rf $h

print "\n$ok passed, $bad failed"
(( bad == 0 ))
