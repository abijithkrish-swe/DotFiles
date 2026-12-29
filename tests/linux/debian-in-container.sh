#!/bin/sh
# Runs INSIDE the Debian 13 test container (see debian-test.sh), as user ak
# with an empty /home/ak: deploys the repo tarball at /repo.tar into that
# home, then checks a login shell and the Linux-specific settings.
# Prints "ok"/"XX" lines and a summary; exit 1 on any XX.
# T is the folder for the tarball and logs (default /tmp).
# MODE=baseline only reports (for comparing with main), no pass/fail.
T=${T:-/tmp}
ok=0 bad=0
check() { if eval "$2" >/dev/null 2>&1; then ok=$((ok+1)); echo "ok  $1"; else bad=$((bad+1)); echo "XX  $1"; fi; }

mkdir -p "$HOME/r" && tar -xf $T/repo.tar -C "$HOME/r"
mkdir -p "$HOME/.claude"   # so deploy --force also runs the agents verb
cd "$HOME/r" || exit 1
if [ "$MODE" != baseline ]; then   # main has no setup verb
  sh ./install_copy.sh setup --defaults > $T/setup.log 2>&1 || cat $T/setup.log
  sed -i "s/^low_memory=.*/low_memory=on/" "$HOME/.config/dotfiles/device.conf"   # a container sees the host's RAM
fi
sh ./install_copy.sh deploy --force > $T/deploy.log 2>&1; rc=$?
cd "$HOME"
echo "--- deploy exit $rc; platform line and tool report:"
sed -n '/Tools for the parts/,/deploy complete/p' $T/deploy.log | grep -v 'deploy complete'
# a login shell, as SSH gives one; stderr kept apart to catch startup noise
start=$(date +%s%N)
zsh -i -l -c 'echo STARTED' > $T/zsh.out 2> $T/zsh.err
ms=$(( ($(date +%s%N) - start) / 1000000 ))
echo "--- zsh -i startup: ${ms} ms; stderr:"; sed 's/^/    /' $T/zsh.err | head -30
z() { zsh -i -l -c "$1" 2>/dev/null; }
echo "--- settings seen by a login shell:"
z 'echo "  DOTFILES_OS=$DOTFILES_OS profile=$DOTFILES_PROFILE LANG=$LANG LC_ALL=$LC_ALL"'
z 'printf "  bat: %s | fd: %s | cat: %s\n" "$(whence -w bat)" "$(whence -w fd)" "$(whence -w cat)"'
echo "  git http.proxy=[$(git config --get http.proxy)] credential.helper=[$(git config --get-all credential.helper | tr '\n' ' ')] editor=[$(git config --get core.editor)]"
echo "  tmux copy-command=[$(tmux -f ~/.config/tmux/tmux.conf start-server \; show -s copy-command 2>&1)]"
z 'echo "  DOCKER_CONFIG=[$DOCKER_CONFIG] GRADLE_OPTS=[$GRADLE_OPTS] MAVEN_OPTS=[$MAVEN_OPTS]"'
[ "$MODE" = baseline ] && exit 0

echo "--- checks:"
check "deploy exits 0"                           "[ $rc -eq 0 ]"
check "login shell starts"                       "grep -qx STARTED $T/zsh.out"
check "login shell prints nothing on stderr"     "[ ! -s $T/zsh.err ]"
check "startup under 1.5 s"                      "[ $ms -lt 1500 ]"
check "DOTFILES_OS is linux"                     "[ \"\$(z 'echo \$DOTFILES_OS')\" = linux ]"
check "low-memory profile active"                "[ \"\$(z 'echo \$DOTFILES_PROFILE')\" = low-memory ]"
check "locale falls back to C.UTF-8"             "[ \"\$(z 'echo \$LC_ALL')\" = C.UTF-8 ]"
check "bat works (batcat)"                       "z 'bat --version' | grep -q '^bat '"
check "cat is bat -p"                            "z 'whence -w cat' | grep -q alias"
check "MANPAGER uses batcat"                     "z 'echo \$MANPAGER' | grep -q batcat"
check "fd works (fdfind)"                        "z 'fd --version' | grep -q '^fd'"
check "fd aliases defined"                       "z 'whence -w fdf' | grep -q alias"
check "git: no proxy on Linux"                   "[ -z \"\$(git config --get http.proxy)\" ]"
check "git: no osxkeychain helper"               "! git config --get-all credential.helper | grep -q osxkeychain"
check "git: cache helper"                        "git config --get-all credential.helper | grep -q '^cache'"
check "git: editor is one that exists"           "command -v \$(git config --get core.editor)"
check "EDITOR resolves (vi without vim)"         "z 'whence -p \$EDITOR'"
check "git: aliases still loaded"                "git config --get alias.lg"
check "tmux copy-command is not pbcopy"          "! tmux -f ~/.config/tmux/tmux.conf start-server \\; show -s copy-command | grep -q pbcopy"
check "no docker config with osxkeychain"        "! grep -qs osxkeychain ~/.config/docker/config.json"
check "DOCKER_CONFIG not forced on Linux"        "[ -z \"\$(z 'echo \$DOCKER_CONFIG')\" ]"
check "no colima config deployed"                "[ ! -e ~/.config/colima ]"
check "4 GB profile: Gradle heap capped"         "z 'echo \$GRADLE_OPTS' | grep -q Xmx"
check "macOS-only commands not defined"          "! z 'whence costart xcode_spm_sandbox components_brew oo_setup'"
check "shared commands defined"                  "z 'whence tm devhelp use_jdk add_secret toolup'"
check "use_jdk fails cleanly with no Components" "z 'use_jdk 17; echo rc=\$?' | grep -q 'rc=[1-9]'"
check "a re-deploy is a no-op for drift"         "cd ~/r && sh ./install_copy.sh deploy --force 2>&1 | grep -q 'no local drift'"
check "git platform file comes from the answers"  "grep -q device.conf ~/.config/git/platform"
check "deploy reports tools (bat via batcat)"    "grep -q 'bat (batcat)' $T/deploy.log"
check "deploy lists missing tools with apt"      "! grep -q ' missing  — ' $T/deploy.log || grep -q 'To add them:  sudo apt install' $T/deploy.log"
check "agents: guard hook merged"                "grep -q guard.sh ~/.claude/settings.json"
check "agents: status line merged"               "grep -q claude-statusline.sh ~/.claude/settings.json"
check "agents: no macOS sound hooks"             "! grep -q afplay ~/.claude/settings.json"
check "status line script runs"                  "echo '{\"model\":{\"display_name\":\"Opus\"},\"workspace\":{\"current_dir\":\"/home/ak/r\"}}' | bash ~/.config/agents/claude-statusline.sh | grep -q Opus"
check "guard hook runs without locale noise"     "! (z 'echo \"{\\\"tool_input\\\":{\\\"command\\\":\\\"ls\\\"}}\" | ~/.config/agents/guard.sh' 2>&1 | grep -qi locale)"
check "guard hook blocks sudo"                   "z 'echo \"{\\\"tool_input\\\":{\\\"command\\\":\\\"sudo ls\\\"}}\" | ~/.config/agents/guard.sh; echo rc=\$?' 2>/dev/null | grep -q 'rc=2'"

echo "$ok passed, $bad failed"
[ "$bad" -eq 0 ]
