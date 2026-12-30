#!/bin/sh
# The setup wizard and what its answers do, in throwaway homes: no Docker,
# nothing of yours is touched. On Linux it also runs the checks of
# tests/linux/debian-in-container.sh here, and a simulated Mac (fake uname).
#   sh tests/setup/setup-test.sh              all parts, side by side
#   sh tests/setup/setup-test.sh own          one part: box own parts off mac
R=$(cd "$(dirname "$0")/../.." && pwd)
if [ $# -eq 0 ]; then
  L=$(mktemp -d "${TMPDIR:-/tmp}/setup-logs.XXXXXX"); trap 'rm -rf "$L"' EXIT
  parts="own parts off"; if [ "$(uname -s)" = Linux ]; then parts="box own parts off mac"; fi
  for p in $parts; do (sh "$0" "$p" > "$L/$p" 2>&1 || : > "$L/$p.failed") & done; wait
  for p in $parts; do cat "$L/$p"; done
  if ls "$L"/*.failed >/dev/null 2>&1; then echo "FAILED"; exit 1; fi
  echo "all parts passed"; exit 0
fi
part=$1
W=$(mktemp -d "${TMPDIR:-/tmp}/setup-test.XXXXXX"); trap 'rm -rf "$W"' EXIT
mkdir -p "$W/r"; (cd "$R" && git ls-files -co --exclude-standard | grep -v '^Backup/' | while IFS= read -r f; do if [ -f "$f" ]; then printf '%s\n' "$f"; fi; done | tar -cf "$W/repo.tar" -T -)
tar -xf "$W/repo.tar" -C "$W/r"
ok=0 bad=0
check() { if eval "$2" >/dev/null 2>&1; then ok=$((ok+1)); echo "ok  $1"; else bad=$((bad+1)); echo "XX  $1"; fi; }
BIN=""                                   # a folder put first in PATH (fake uname)
run() { env -i HOME="$H" USER="$(id -un)" LOGNAME="$(id -un)" SHELL=/usr/bin/zsh TERM=xterm-256color PATH="$BIN/usr/local/bin:/usr/bin:/bin" GIT_CONFIG_NOSYSTEM=1 "$@"; }
inst() { (cd "$W/r" && run ${ANS:+DOTFILES_ANSWERS="$ANS"} sh install_copy.sh "$@") > "$W/log" 2>&1; }
z() { (cd "$H" && run zsh -i -l -c "$1" 2>/dev/null </dev/null); }
home() { H=$W/$1; C=$H/.config; mkdir -p "$H"; ANS=""; }
fake() { mkdir -p "$1/bin"; printf '#!/bin/sh\necho %s\n' "$3" > "$1/bin/$2"; chmod +x "$1/bin/$2"; }
no() { grep -v '^ *2) \|^#' "$1" | awk '/^ *[0-9]+ +'"$2"' /{ print $1; exit }'; }   # plan number of a key

if [ "$part" = box ]; then
  echo "--- defaults, on this machine:"
  home box; if [ -d "$HOME/.oh-my-zsh" ]; then cp -R "$HOME/.oh-my-zsh" "$H/"; fi
  run T="$W" sh "$R/tests/linux/debian-in-container.sh" > "$W/box.log" 2>&1 || bad=$((bad+1))
  grep -E '^XX|passed' "$W/box.log"
  home bare; inst deploy --force
  check "Linux without setup: deploy stops, nothing written" "grep -q 'install_copy.sh setup' $W/log && [ -z \"\$(ls -A $H)\" ]"
fi

if [ "$part" = own ]; then
echo "--- the wizard, own choices:"
home own; mkdir -p "$H/.claude" "$H/tools/GO"; echo '{"permissions":{"allow":["Bash(mine *)"]}}' > "$H/.claude/settings.json"
mkdir -p "$H/.grok" "$H/.gemini/config" "$H/.codex" "$H/proj/src"; echo '{"hooks":{"PreToolUse":[{"matcher":"mine","hooks":[]}]}}' > "$H/.codex/hooks.json"; echo '{"mine":{"Stop":[]}}' > "$H/.gemini/config/hooks.json"
echo '# my own zshrc' > "$H/.zshrc"
fake "$H/tools/Node/22.1.0" node v22.1.0; fake "$H/tools/Node/26.7.0" node v26.7.0; mkdir "$H/tools/Node/broken"; : > "$H/tools/GO/go1.27.4.linux-amd64.tar.gz"
inst setup --defaults; cp "$W/log" "$W/plan"; check "--defaults saves without deploying" "[ -f $C/dotfiles/device.conf ] && [ ! -e $H/.zsh.d ]"
ANS=$W/a0; printf 'y\n\n\n\n\n\n\n\nq\n' > "$W/a0"; before=$(cat "$C/dotfiles/device.conf"); [ "$(uname -s)" = Darwin ] && printf 'y\n\n\n\n\n\n\n\n\nq\n' > "$W/a0"
inst setup; check "q at the plan writes nothing" "grep -q 'Nothing was written' $W/log && [ \"\$before\" = \"\$(cat $C/dotfiles/device.conf)\" ]"
cp "$W/log" "$W/plan"
rm -rf "$C/dotfiles" "$C/components"
own=""; [ "$(uname -s)" = Darwin ] && own="own
"
{ printf 'y\non\nrel/path\n~/tools\n%sdirect\nguarded\non\nfile\nhttp://127.0.0.1:9999\n' "$own"
  printf '%s\nabc\n5000\n%s\nemacs\n%s\ndefault\n' "$(no "$W/plan" history_size)" "$(no "$W/plan" keys)" "$(no "$W/plan" tool_caches)"
  printf '%s\n%s\n%s\n%s\nnano\n99\n' "$(no "$W/plan" aliases)" "$(no "$W/plan" history_shared)" "$(no "$W/plan" low_memory)" "$(no "$W/plan" editor)"
  printf '\ny\ny\nn\n'; } > "$W/a1"          # accept plan, approve versions, at login, don't deploy
lm=$(sed -n 's/.* low_memory  *\(on\|off\) .*/\1/p' "$W/plan" | head -1)
ANS=$W/a1; inst setup; check "wizard finishes" "grep -q 'Later: install_copy.sh deploy' $W/log"
check "a bad folder and a bad number are asked again" "grep -q 'use ~/' $W/log && grep -q 'a number, e.g.' $W/log && grep -q 'no such number' $W/log"
check "an archive that isn't unpacked gets its command" "grep -q \"mkdir '$H/tools/GO/1.27.4'\" $W/log"
ANS=""; mkdir "$H/tools/GO/1.27.4"; cp "$C/dotfiles/device.conf" "$W/keep"; inst setup --defaults
check "an unpacked archive isn't listed"        "! grep -q 'not unpacked' $W/log && cmp -s $W/keep $C/dotfiles/device.conf"
inst deploy --force
check "deploy works"                            "grep -q 'deploy complete' $W/log"
check "old ~/.zshrc is backed up, not folded"   "grep -rqx '# my own zshrc' $W/r/Backup/*/home/.zshrc && cmp -s $R/DotFiles/zshrc $W/r/DotFiles/zshrc"
check "own list: found versions, newest default" "grep -qE '^node +22.1.0\$' $C/components/components.conf && grep -qE '^node +26.7.0 default autoload\$' $C/components/components.conf && ! grep -q 'broken' $C/components/components.conf"
check "login has Node from ~/tools"             "[ \"\$(z 'whence -p node')\" = $H/tools/Node/26.7.0/bin/node ]"
check "use_node picks another version"          "z 'use_node 22; node -v' | grep -q v22.1.0"
check "history 5000, not shared"                "[ \"\$(z 'echo \$HISTSIZE \$SAVEHIST \$options[sharehistory]')\" = '5000 5000 off' ]"
check "emacs keys"                              "z 'bindkey \"^A\"' | grep -q beginning-of-line"
check "editor in shell and git"                 "[ \"\$(z 'echo \$EDITOR; git config core.editor' | tr '\n' ' ')\" = 'nano nano ' ]"
check "tools keep their own cache folders"      "[ -z \"\$(z 'echo \$CARGO_HOME\$GOPATH\$GRADLE_USER_HOME')\" ]"
check "aliases off, the rest stays"             "! z 'alias gs' | grep -q 'status -sb' && z 'whence tm devhelp add_secret'"
check "low_memory was flipped"                  "[ \"\$(sed -n 's/^low_memory=//p' $C/dotfiles/device.conf)\" != '$lm' ]"
check "git proxy"                               "[ \"\$(run git config http.proxy)\" = http://127.0.0.1:9999 ]"
check "vault folder 700, file 600"              "[ \"\$(ls -ld $C/secrets $C/secrets/vault.store | cut -c1-10 | tr '\n' ' ')\" = 'drwx------ -rw------- ' ]"
for r in one two; do printf 'protocol=https\nhost=github.com\npath=me/%s.git\nusername=me\npassword=tok-%s\n\n' $r $r | run git credential approve; done
check "git: each repo gets its own token"       "[ \"\$(printf 'protocol=https\nhost=github.com\npath=me/two.git\n\n' | run GIT_TERMINAL_PROMPT=0 git credential fill | sed -n 's/^password=//p')\" = tok-two ]"
check "git: another repo gets none"             "! printf 'protocol=https\nhost=github.com\npath=me/three.git\n\n' | run GIT_TERMINAL_PROMPT=0 git credential fill"
check "Claude: direct rules, own entry kept"    "grep -q claude-push-guard $H/.claude/settings.json && grep -qF 'Bash(mine *)' $H/.claude/settings.json && ! grep -qE 'toolshelf|OTEL' $H/.claude/settings.json"
check "Claude: edits in ~/tools ask"            "grep -qF 'Edit(/$H/tools/**)' $H/.claude/settings.json"
check "agents see the direct rules"             "grep -q 'no toolshelf' $C/agents/AGENTS.md && [ -x $C/agents/claude-push-guard.pl ]"
echo 'go 1.27.4' >> "$C/components/components.conf"; inst sync --force
check "own list isn't compared with the repo"   "grep -q 'already in sync' $W/log"
inst backup create; check "backups never hold tokens" "[ -z \"\$(find $W/r/Backup -name git-credentials)\" ] && [ -n \"\$(find $W/r/Backup -name .zshrc)\" ]"
inst setup --show; check "--show prints the answers" "grep -q 'components_dir=~/tools' $W/log"

echo "--- guard, with tools in ~/tools:"
cases() { run AGENT_HOST_RULES=on perl "$R/tests/agents/guard-test.pl" "$1" "$2" > "$W/cases.log" 2>&1 || bad=$((bad+1)); grep -E '^XX|passed,' "$W/cases.log"; }
sed "s|@HOME@|$H|g; s|~/Components|~/tools|g; s|HOME/Components|HOME/tools|g" "$R/tests/agents/direct-guard-cases.txt" > "$W/direct-cases"
cases "$C/agents/guard.sh" "$W/direct-cases"
F=$W/feat M=$W/main; O=$W/origin.git
{ run git init -q --bare -b main "$O"; run git init -q -b main "$M"
  (cd "$M" && echo hi > README.md && run git add . && run git -c user.name=t -c user.email=t@example.com commit -qm x && run git remote add origin "$O" && run git push -q origin main && run git config alias.p push)
  run git clone -q "$O" "$F"; (cd "$F" && run git switch -qc feat/x); } >/dev/null 2>&1
sed "s|@F@|$F|g; s|@M@|$M|g" "$R/tests/agents/push-cases.txt" > "$W/push-cases"
cases "$C/agents/claude-push-guard.pl" "$W/push-cases"
check "Grok gets the guard and the rules"        "grep -q 'agent-guard.pl grok' $H/.grok/hooks/dotfiles-guard.json && cmp -s $C/agents/AGENTS.md $H/.grok/rules/dotfiles.md"
check "Antigravity too, next to your own hooks"  "grep -q 'agent-guard.pl antigravity' $H/.gemini/config/hooks.json && grep -q mine $H/.gemini/config/hooks.json && grep -q always_on $H/.gemini/config/rules/dotfiles.md"
check "Codex too, after your own hook"           "grep -q 'agent-guard.pl codex' $H/.codex/hooks.json && grep -q '\"mine\"' $H/.codex/hooks.json && cmp -s $C/agents/AGENTS.md $H/.codex/AGENTS.md"
cp "$H/.codex/hooks.json" "$W/hooks1"; inst agents
check "running it again changes nothing"         "cmp -s $W/hooks1 $H/.codex/hooks.json"
check "it says when Codex's trust is unknown"    "grep -q 'open codex, type /hooks' $W/log"
echo "--- guard for Grok, Antigravity and Codex:"
mkdir -p "$H/.ssh"; ln -s "$H/.ssh" "$H/proj/keys-link"   # a link into the (fake) key folder
run perl "$R/tests/agents/agent-guard-test.pl" "$R/tests/agents/agent-guard-cases.txt" "$H/proj" > "$W/ag.log" 2>&1 || bad=$((bad+1)); grep -E '^XX|passed,' "$W/ag.log"

echo "--- changing your mind:"
answer() { sed "s|^$1=.*|$1=$2|" "$C/dotfiles/device.conf" > "$W/conf" && cp "$W/conf" "$C/dotfiles/device.conf"; }
answer agent_push free; inst deploy --force
check "agent_push=free drops the push guard only" "! grep -q push-guard $H/.claude/settings.json && grep -q agents/guard.sh $H/.claude/settings.json"
answer agents toolshelf; inst deploy --force
check "Grok and Antigravity: out again, yours stays" "[ ! -e $H/.grok/hooks/dotfiles-guard.json ] && [ ! -e $H/.grok/rules/dotfiles.md ] && [ ! -e $H/.gemini/config/rules/dotfiles.md ] && ! grep -q dotfiles-guard $H/.gemini/config/hooks.json && grep -q mine $H/.gemini/config/hooks.json"
check "Codex: guard out again, yours stays"      "! grep -q agent-guard $H/.codex/hooks.json && grep -q '\"mine\"' $H/.codex/hooks.json && [ -f $H/.codex/AGENTS.md ]"
check "toolshelf rules replace the direct ones" "grep -q mcp__toolshelf__run $H/.claude/settings.json && ! grep -qF '.ssh/' $H/.claude/settings.json && grep -q list_components $C/agents/AGENTS.md"
answer agents none; inst deploy --force
check "none takes the rules out, own entry stays" "[ \"\$(tr -d ' \n' < $H/.claude/settings.json)\" = '{\"permissions\":{\"allow\":[\"Bash(mine*)\"]}}' ] && ! grep -q AGENTS.md $H/.claude/CLAUDE.md"

fi

if [ "$part" = parts ]; then
echo "--- each part off by itself:"
home one; inst setup --defaults; cp "$C/dotfiles/device.conf" "$W/all"; quiet=1
for k in $(sed 's/|.*//; s/ //g; /^#/d; /^$/d' "$R/DotFiles/setup/features.conf"); do
  sed "s/^$k=.*/$k=off/" "$W/all" > "$C/dotfiles/device.conf"; inst deploy --force || quiet="deploy without $k"
  out=$(cd "$H" && run zsh -i -l -c 'echo up' 2>&1 </dev/null); [ "$out" = up ] || quiet="shell without $k: $out"
done
check "deploys and starts silently without any one part" "[ '$(printf '%s' "$quiet" | tr "'" ' ')' = 1 ]"; [ "$quiet" = 1 ] || echo "    $quiet"

fi

if [ "$part" = off ]; then
echo "--- everything off:"
home off; mkdir -p "$H/.claude"; inst setup --defaults
sed 's/=on$/=off/; s/^agents=.*/agents=none/' "$C/dotfiles/device.conf" > "$W/conf"; cp "$W/conf" "$C/dotfiles/device.conf"; inst deploy --force
check "deploys"                                 "grep -q 'deploy complete' $W/log"
check "the shell starts, silently"              "[ \"\$(cd $H && run zsh -i -l -c 'echo up' 2>&1 </dev/null)\" = up ]"
check "only the shell is there"                 "[ \"\$(ls $C | tr '\n' ' ')\" = 'components dotfiles ' ] && [ ! -e $H/.vimrc ] && [ ! -e $H/.claude/settings.json ]"
check "no helpers from switched-off parts"      "! z 'whence use_node add_secret tm z dockrun gcm' | grep -q ."

fi

if [ "$part" = mac ]; then
  echo "--- a simulated Mac (installer only):"
  mkdir "$W/mac"; printf '#!/bin/sh\ncase "${1:--s}" in -s) echo Darwin ;; *) exec /usr/bin/uname "$@" ;; esac\n' > "$W/mac/uname"; chmod +x "$W/mac/uname"; BIN="$W/mac:"
  home mac; mkdir "$H/.claude"; inst deploy --force
  check "never set up: everything, as before"   "[ -d $C/docker ] && [ -d $C/openobserve ] && cmp -s $R/DotFiles/config/components/components.conf $C/components/components.conf && cmp -s $R/DotFiles/config/agents/AGENTS.md $C/agents/AGENTS.md && grep -q config.macos $C/git/platform && [ ! -e $C/dotfiles ]"
  check "never set up: Claude settings as before" "grep -q OTEL_LOGS $H/.claude/settings.json && grep -q afplay $H/.claude/settings.json || grep -q mcp__toolshelf__run $H/.claude/settings.json"
  home mac2; inst setup --defaults; inst deploy --force
  check "set up: keychain, no corporate proxy"  "[ \"\$(run git config credential.helper)\" = osxkeychain ] && [ -z \"\$(run git config http.proxy)\" ]"
  check "set up: own list, no unused parts"     "grep -q '^# own list' $C/components/components.conf && [ ! -e $C/docker ] && [ ! -e $C/openobserve ]"
  BIN=""
fi
check "the repo copy is untouched"              "mkdir $W/c && tar -xf $W/repo.tar -C $W/c && rm -rf $W/r/Backup && diff -r $W/c $W/r"
echo "$ok passed, $bad failed"; [ "$bad" -eq 0 ]
