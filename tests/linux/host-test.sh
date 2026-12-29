#!/bin/sh
# The Linux checks without Docker, on lab-asus itself: deploys the working tree
# into a throwaway home, runs debian-in-container.sh there, then checks what is
# specific to this device (DotFiles/hosts/lab-asus). Your home isn't touched.
#   sh tests/linux/host-test.sh
R=$(cd "$(dirname "$0")/../.." && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/lab-test.XXXXXX"); trap 'rm -rf "$W"' EXIT
H=$W/home; mkdir -p "$H/Components"
(cd "$R" && git ls-files -co --exclude-standard | grep -v '^Backup/' | tar -cf "$W/repo.tar" -T -)
if [ -d "$HOME/.oh-my-zsh" ]; then cp -R "$HOME/.oh-my-zsh" "$H/"; fi
# Node: this device's component, or a stand-in, so its login activation runs
if [ -x "$HOME/Components/Node/26.7.0/bin/node" ]; then ln -s "$HOME/Components/Node" "$H/Components/Node"
else mkdir -p "$H/Components/Node/26.7.0/bin"; printf '#!/bin/sh\necho v26.7.0\n' > "$H/Components/Node/26.7.0/bin/node"; chmod +x "$H/Components/Node/26.7.0/bin/node"; fi
clean() { env -i HOME="$H" USER="$(id -un)" LOGNAME="$(id -un)" TERM=xterm-256color PATH=/usr/local/bin:/usr/bin:/bin T="$W" DOTFILES_PROFILE=lab-asus GIT_CONFIG_NOSYSTEM=1 "$@"; }
rc=0
clean sh "$R/tests/linux/debian-in-container.sh" || rc=1

ok=0 bad=0
check() { if eval "$2" >/dev/null 2>&1; then ok=$((ok+1)); echo "ok  $1"; else bad=$((bad+1)); echo "XX  $1"; fi; }
z() { (cd "$H" && clean zsh -i -l -c "$1" 2>/dev/null </dev/null); }
C=$H/.config; A=$C/agents
echo "--- lab-asus:"
check "login activates Node 26.7.0"             "[ \"\$(z 'node -v')\" = v26.7.0 ]"
check "approved list is this device's"          "cmp -s $R/DotFiles/hosts/lab-asus/config/components/components.conf $C/components/components.conf"
check "use_jdk fails cleanly"                   "z 'use_jdk; echo rc=\$?' | grep -q 'rc=[1-9]'"
check "no SigNoz/OpenObserve/Cursor/dashboards" "[ ! -e $C/signoz ] && [ ! -e $C/openobserve ] && [ ! -e $C/cursor ] && [ ! -e $C/dashboards ]"
check "shared files still deployed"             "[ -f $C/tmux/tmux.conf ] && [ -x $A/guard.sh ] && [ -f $C/git/config.macos ]"
check "toolshelf_mode and dockrun not loaded"   "! z 'whence toolshelf_mode || whence dockrun' | grep -q ."
check "no Homebrew folder in PATH"              "! z 'echo \$PATH' | grep -q homebrew"
check "vault folder 700, file 600"              "[ \"\$(stat -c %a $C/secrets $C/secrets/vault.store | tr '\n' ' ')\" = '700 600 ' ]"
check "Claude: no telemetry, no toolshelf"      "! grep -qE 'OTEL|TELEMETRY|toolshelf' $H/.claude/settings.json"
check "Claude: push guard and secret denies"    "grep -q claude-push-guard.pl $H/.claude/settings.json && grep -qF 'Read(~/.ssh/**)' $H/.claude/settings.json"
check "agent rules: this device's, no toolshelf tools" "grep -q 'lab-asus' $A/AGENTS.md && ! grep -q list_components $A/AGENTS.md"

# git tokens: one per repo, in a private file (made-up tokens)
g() { clean git "$@"; }
for r in one two; do printf 'protocol=https\nhost=github.com\npath=me/%s.git\nusername=me\npassword=tok-%s\n\n' $r $r | g credential approve; done
check "git: each repo gets its own token"       "[ \"\$(printf 'protocol=https\nhost=github.com\npath=me/two.git\n\n' | GIT_TERMINAL_PROMPT=0 g credential fill | sed -n 's/^password=//p')\" = tok-two ]"
check "git: another repo gets none"             "! printf 'protocol=https\nhost=github.com\npath=me/three.git\n\n' | (cd $H && clean GIT_TERMINAL_PROMPT=0 git credential fill)"
check "git: token file is 600"                  "[ \"\$(stat -c %a $C/secrets/git-credentials)\" = 600 ]"

# drift: an agent's new version line is offered back to this device's file
echo 'go 1.27.4' >> "$C/components/components.conf"
(cd "$H/r" && clean sh install_copy.sh sync --force) > "$W/sync.log" 2>&1
check "sync sees the edited approved list"      "grep -q '1 change' $W/sync.log"
(cd "$H/r" && clean sh install_copy.sh backup create) > "$W/bk.log" 2>&1
check "backups never hold the tokens"           "[ -n \"\$(find $H/r/Backup -name components.conf)\" ] && [ -z \"\$(find $H/r/Backup -name git-credentials)\" ]"
echo "$ok passed, $bad failed"; [ "$bad" -eq 0 ] || rc=1

echo "--- guard: installs, secrets, rules"
cases() { clean AGENT_HOST_RULES="$3" perl "$R/tests/agents/guard-test.pl" "$1" "$2" > "$W/cases.log" 2>&1 || rc=1; grep -E '^XX|passed,' "$W/cases.log"; }
cases "$A/guard.sh" "$R/tests/agents/lab-guard-cases.txt" on
echo "--- guard: pushes"
F=$W/feat M=$W/main; O=$W/origin.git
g init -q --bare -b main "$O"; g init -q -b main "$M"
(cd "$M" && echo hi > README.md && g add . && g -c user.name=t -c user.email=t@example.com commit -qm x && g remote add origin "$O" && g push -q origin main && g config alias.p push)
g clone -q "$O" "$F"; (cd "$F" && g switch -qc feat/x)
sed "s|@F@|$F|g; s|@M@|$M|g" "$R/tests/agents/push-cases.txt" > "$W/push-cases.txt"
cases "$A/claude-push-guard.pl" "$W/push-cases.txt" on
exit $rc
