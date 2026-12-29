# wizard.sh — device setup for install_copy.sh (sourced by it; POSIX sh).
#
#   install_copy.sh setup              detect, ask, show the plan, save, deploy
#   install_copy.sh setup --defaults   save the suggestions without asking
#   install_copy.sh setup --show       this device's answers
#
# The repo holds the choices (features.conf, agents-direct/); a device holds its
# answers: ~/.config/dotfiles/device.conf, plain key=value lines, never in the
# repo. deploy turns them into device.zsh next to it, which 05-platform.zsh
# reads. No device.conf: a Mac gets everything (as before setup existed),
# Linux is asked to run setup first.
# (sh functions share variables: names here start with w_.)

SETUP_SRC="$REPO_DIR/DotFiles/setup"
DEVICE_DIR="$HOME/.config/dotfiles"
DEVICE_CONF="$DEVICE_DIR/device.conf"
DEVICE_ZSH="$DEVICE_DIR/device.zsh"
OWN_MANIFEST="$HOME/.config/components/components.conf"
# Settings with a value. Features (features.conf) are on or off.
W_SETTINGS="components_dir components_list tool_caches history_size history_shared keys editor low_memory agents agent_push git_login git_proxy"

# --- reading the table and the answers ------------------------------------------

w_features() {   # key|platform|modules|files|description, spaces trimmed
  grep -v '^[[:space:]]*\(#\|$\)' "$SETUP_SRC/features.conf" | sed 's/[[:space:]]*|[[:space:]]*/|/g; s/[[:space:]]*$//'
}
w_feature_keys() { w_features | cut -d'|' -f1; }

device_set_up() { [ -f "$DEVICE_CONF" ]; }

# device_get <key> [default]: the saved answer
device_get() {
  w_v=""
  if [ -f "$DEVICE_CONF" ]; then w_v="$(sed -n "s/^$1=//p" "$DEVICE_CONF" | tail -1)"; fi
  printf '%s\n' "${w_v:-${2:-}}"
}

# device_mode_agents: toolshelf | direct | none (no answers yet: toolshelf, as before)
device_mode_agents() { device_get agents toolshelf; }

# feature_on <key>: this device uses it (platform included)
feature_on() {
  w_p="$(w_features | awk -F'|' -v k="$1" '$1 == k { print $2 }')"
  if [ "$w_p" = macos ] && [ "$DOT_OS" != macos ]; then return 1; fi
  [ "$(device_get "$1" on)" != off ]
}

# device_skips <name>: this device doesn't get DotFiles/config/<name> (or vimrc)
device_skips() {
  case "$1" in
    components) if [ "$(device_get components_list shared)" = own ]; then return 0; fi ;;
    agents)     if [ "$(device_mode_agents)" = none ]; then return 0; fi ;;
  esac
  w_k="$(w_features | awk -F'|' -v n="$1" '{ c = split($4, a, " "); for (i = 1; i <= c; i++) if (a[i] == n) print $1 }')"
  [ -n "$w_k" ] || return 1
  if feature_on "$w_k"; then return 1; fi
  return 0
}

# expand ~ in an answer
w_path() { case "$1" in "~") printf '%s\n' "$HOME" ;; "~/"*) printf '%s\n' "$HOME/${1#"~/"}" ;; *) printf '%s\n' "$1" ;; esac; }
device_components_dir() { w_path "$(device_get components_dir "${COMPONENTS:-$HOME/Components}")"; }

w_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# device.zsh: the answers as the shell needs them. Rewritten by every deploy,
# because the skip list depends on the modules in the repo.
write_device_zsh() {
  device_set_up || return 0
  mkdir -p "$DEVICE_DIR"
  {
    printf '# Written by install_copy.sh from device.conf. Change it with: install_copy.sh setup\n'
    printf 'typeset -gA DOTFILES_DEVICE=(\n'
    { w_feature_keys; printf '%s\n' $W_SETTINGS; } | while IFS= read -r w_k1; do
      w_v1="$(device_get "$w_k1")"
      if [ -n "$w_v1" ]; then printf '  %s %s\n' "$w_k1" "$(w_quote "$w_v1")"; fi
    done
    printf ')\n'
    printf 'typeset -ga DOTFILES_DEVICE_SKIP=('
    { w_features | while IFS='|' read -r w_k1 w_p1 w_m1 w_rest; do
        if feature_on "$w_k1"; then continue; fi
        for w_g in $w_m1; do ( cd "$REPO_DIR/DotFiles/zsh.d" && ls -d $w_g 2>/dev/null ) || true; done
      done
      if [ "$(device_mode_agents)" != toolshelf ]; then echo 69-toolshelf-mode.zsh; fi
    } | sort -u | tr '\n' ' '
    printf ')\n'
    if feature_on components; then printf 'export COMPONENTS=%s\n' "$(w_quote "$(device_components_dir)")"; fi
    if [ "$(device_get low_memory off)" = on ]; then printf 'export DOTFILES_PROFILE=low-memory\n'; fi
  } > "$DEVICE_ZSH"
  return 0
}

# --- what this machine is ----------------------------------------------------------

w_detect() {
  W_NAME="$(uname -s)"; W_WSL=0; W_ARCH="$(uname -m)"; W_RAM=0; W_PKG=""
  if [ "$DOT_OS" = macos ]; then
    W_NAME="macOS $(sw_vers -productVersion 2>/dev/null || true)"
    W_RAM=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1048576 ))
  else
    if [ -r /etc/os-release ]; then W_NAME="$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-$ID}")"; fi
    if grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then W_WSL=1; W_NAME="$W_NAME in Windows (WSL)"; fi
    W_RAM=$(( $(awk '/^MemTotal:/ { print $2 }' /proc/meminfo 2>/dev/null || echo 0) / 1024 ))
  fi
  for w_c in brew apt-get dnf pacman; do
    if command -v "$w_c" >/dev/null 2>&1; then W_PKG="$w_c"; break; fi
  done
  return 0
}

# --- questions ----------------------------------------------------------------------

W_AUTO=0
# w_ask <prompt> <default>: one line into REPLY. DOTFILES_ANSWERS=<file> answers
# from a file (tests). End of input counts as Enter.
w_ask() {
  if [ "$W_AUTO" = 1 ]; then REPLY="$2"; return 0; fi
  if [ -n "${DOTFILES_ANSWERS:-}" ]; then
    printf '%s' "$1"; IFS= read -r REPLY <&3 || REPLY=""; printf '%s\n' "$REPLY"
  else ask "$1"; fi
  if [ -z "$REPLY" ]; then REPLY="$2"; fi
  return 0
}
w_yes() {   # w_yes <question> <y|n>
  if [ "$2" = y ]; then w_h="Y/n"; else w_h="y/N"; fi
  w_ask "$1 [$w_h]: " "$2"
  case "$REPLY" in y|Y|yes) return 0 ;; esac
  return 1
}

w_get() { eval "printf '%s\n' \"\${W_$1:-}\""; }
w_set() { w_val="$2"; eval "W_$1=\$w_val"; }

# w_valid <key> <value>: accept a typed answer? Prints why not.
w_valid() {
  case "$1" in
    components_dir) case "$2" in *[[:space:]\'\"\$\`\\]*) say "   no spaces, quotes or \$ in the folder, please"; return 1 ;; "~/"?*|/?*) return 0 ;; esac
                    say "   use ~/… or a full path"; return 1 ;;
    history_size)   case "$2" in ''|*[!0-9]*|0*) say "   a number, e.g. 10000"; return 1 ;; esac ;;
    git_proxy)      case "$2" in none|http://?*|https://?*|socks5://?*|socks5h://?*) case "$2" in *[[:space:]]*) return 1 ;; esac; return 0 ;; esac
                    say "   none, or a URL such as http://127.0.0.1:3128"; return 1 ;;
    editor)         case "$2" in ''|*[!A-Za-z0-9_./\ -]*) say "   a command, e.g. vim, nano or code --wait"; return 1 ;; esac ;;
    *) w_c="$(w_choices "$1")"
       case " $w_c " in *" $2 "*) return 0 ;; esac
       say "   one of: $w_c"; return 1 ;;
  esac
  return 0
}
w_choices() {
  case "$1" in
    components_list) if [ "$DOT_OS" = macos ]; then echo "own shared"; else echo "own"; fi ;;
    tool_caches) echo "xdg default" ;;
    keys) echo "vi emacs" ;;
    agents) echo "direct toolshelf none" ;;
    agent_push) echo "guarded free" ;;
    git_login)
      if [ "$DOT_OS" = macos ]; then echo "keychain memory file none"
      elif [ "$W_WSL" = 1 ]; then echo "windows memory file none"
      else echo "memory file none"; fi ;;
    components_dir|history_size|git_proxy|editor) echo "" ;;
    *) echo "on off" ;;
  esac
}
w_about() {
  case "$1" in
    components_dir) echo "where tool versions are unpacked: <folder>/Node/26.7.0, <folder>/JDK/17 …" ;;
    components_list) echo "approved versions. own: a list kept on this device; shared: the repo's list (Apple silicon builds)" ;;
    tool_caches) echo "Gradle, npm, Cargo and Go files. xdg: ~/.cache and ~/.local/share; default: ~/.gradle, ~/.npm, ~/.cargo, ~/go" ;;
    history_size) echo "commands kept in the shell history" ;;
    history_shared) echo "open terminals see each other's history at once" ;;
    keys) echo "command line editing" ;;
    editor) echo "the editor git and other tools open" ;;
    low_memory) echo "smaller Gradle, Maven, Cargo and Go builds, for about 4 GB of memory" ;;
    agents) echo "rules for AI agents. direct: they run your tools, installs ask first; toolshelf: only through the toolshelf server; none" ;;
    agent_push) echo "guarded: agents push feature branches, main/master asks, force pushes are blocked (agents=direct)" ;;
    git_login) echo "where git keeps tokens. memory: 8 hours; file: plain text only you can read, for unattended use; none: you set it up" ;;
    git_proxy) echo "a proxy git must use, or none" ;;
    *) w_features | awk -F'|' -v k="$1" '$1 == k { print $5 }' ;;
  esac
}

# w_suggest <key>: the default for a device that hasn't answered
w_suggest() {
  w_old=0; if [ -d "$HOME/.zsh.d" ]; then w_old=1; fi    # already uses these dotfiles
  case "$1" in
    extra_aliases) if [ -f "$HOME/.zsh.d/61-aliases-extras.zsh" ]; then echo on; else echo off; fi ;;
    dockrun) if command -v docker >/dev/null 2>&1; then echo on; else echo off; fi ;;
    colima) if command -v colima >/dev/null 2>&1; then echo on; else echo off; fi ;;
    xcode) if [ -d /Applications/Xcode.app ]; then echo on; else echo off; fi ;;
    observability) if [ -d "$HOME/.local/share/openobserve" ]; then echo on; else echo off; fi ;;
    antigravity) if command -v agy >/dev/null 2>&1 || [ -d "$HOME/.gemini/antigravity-cli" ]; then echo on; else echo off; fi ;;
    components_dir)
      w_v="${COMPONENTS:-$HOME/Components}"
      case "$w_v" in "$HOME"/*) printf '~/%s\n' "${w_v#"$HOME"/}" ;; *) printf '%s\n' "$w_v" ;; esac ;;
    components_list) if [ "$DOT_OS" = macos ] && [ "$w_old" = 1 ] && [ -f "$OWN_MANIFEST" ]; then echo shared; else echo own; fi ;;
    tool_caches) if [ "$w_old" = 0 ] && { [ -d "$HOME/.gradle" ] || [ -d "$HOME/.cargo" ] || [ -d "$HOME/.npm" ] || [ -d "$HOME/go" ]; }; then echo default; else echo xdg; fi ;;
    history_size) echo 200000 ;;
    history_shared) echo on ;;
    keys) echo vi ;;
    editor) for w_c in vim nvim nano vi; do if command -v "$w_c" >/dev/null 2>&1; then echo "$w_c"; return 0; fi; done; echo vi ;;
    low_memory) if [ "$W_RAM" -gt 0 ] && [ "$W_RAM" -lt 6000 ]; then echo on; else echo off; fi ;;
    agents)
      if [ -d "$HOME/.config/toolshelf" ] || [ -d "$HOME/Components/toolshelf-mcp" ]; then echo toolshelf
      elif [ -d "$HOME/.claude" ] || [ -d "$HOME/.codex" ] || command -v claude >/dev/null 2>&1 || command -v codex >/dev/null 2>&1; then echo direct
      else echo none; fi ;;
    agent_push) echo guarded ;;
    git_login)
      if [ "$DOT_OS" = macos ]; then echo keychain
      elif [ "$W_WSL" = 1 ] && [ -x "$W_GCM" ]; then echo windows
      else echo memory; fi ;;
    git_proxy)
      w_v="$(git config --global --includes --get http.proxy 2>/dev/null || true)"
      printf '%s\n' "${w_v:-none}" ;;
    *) echo on ;;
  esac
}
# Git for Windows' credential manager, seen from WSL
W_GCM="/mnt/c/Program Files/Git/mingw64/bin/git-credential-manager.exe"

# keys this device can choose, in the order shown
w_keys() {
  w_features | while IFS='|' read -r w_k1 w_p1 w_rest; do
    if [ "$w_p1" = macos ] && [ "$DOT_OS" != macos ]; then continue; fi
    printf '%s\n' "$w_k1"
  done
  printf '%s\n' $W_SETTINGS
}
w_applies() {   # hide settings of a part that is off
  case "$1" in
    components_dir|components_list|dockrun) [ "$(w_get components)" = on ] ;;
    agent_push) [ "$(w_get agents)" = direct ] ;;
    git_login|git_proxy) [ "$(w_get git_config)" = on ] ;;
    *) return 0 ;;
  esac
}

w_edit() {   # ask for one key until the answer is valid
  w_key="$1"
  say ""; say "   $w_key: $(w_about "$w_key")"
  while :; do
    w_c="$(w_choices "$w_key")"
    w_ask "   ${w_c:+[$(printf '%s' "$w_c" | tr ' ' '/')] }$w_key ($(w_get "$w_key")): " "$(w_get "$w_key")"
    if w_valid "$w_key" "$REPLY"; then w_set "$w_key" "$REPLY"; return 0; fi
    if [ "$W_AUTO" = 1 ]; then return 0; fi
  done
}

w_plan() {
  say ""; say "📋 Your plan (nothing is written yet)"
  w_n=0
  for w_key in $(w_keys); do
    w_n=$((w_n + 1))
    if w_applies "$w_key"; then
      printf '  %2d  %-15s %-12s %s\n' "$w_n" "$w_key" "$(w_get "$w_key")" "$(w_about "$w_key")"
    fi
  done
}

# --- tools ----------------------------------------------------------------------------

# name | commands (any) | part it belongs to | brew | apt | dnf | pacman | used for
w_tools() {
  cat <<'TOOLS'
zsh|zsh|!|zsh|zsh|zsh|zsh|the shell itself
git|git|!|git|git|git|git|git, and this installer
tmux|tmux|tmux|tmux|tmux|tmux|tmux|sessions that survive a closed connection
starship|starship|prompt|starship|starship|-|starship|the prompt
eza|eza|modern_tools|eza|eza|-|eza|ls with icons and git status
bat|bat batcat|modern_tools|bat|bat|bat|bat|cat with colours, man pages
fd|fd fdfind|modern_tools|fd|fd-find|fd-find|fd|fast find, file lists for fzf
fzf|fzf|fzf|fzf|fzf|fzf|fzf|fuzzy pickers
zoxide|zoxide|navigation|zoxide|zoxide|zoxide|zoxide|z: jump to folders
direnv|direnv|navigation|direnv|direnv|direnv|direnv|per-folder .envrc
vim|vim|vim|vim|vim|vim-enhanced|vim|the editor ~/.vimrc is for
openssl|openssl|vault|openssl|openssl|openssl|openssl|encrypts the vault
python3|python3|@agents|python3|python3|python3|python|merges the agent rules into Claude's settings
perl|perl|@agents|perl|perl|perl|perl|the agents' guard
jq|jq|@agents|jq|jq|jq|jq|Claude's status line
rsync|rsync|?|rsync|rsync|rsync|rsync|faster deploys (cp otherwise)
TOOLS
}
w_wants() {   # is a tool's part on in the current choices?
  case "$1" in
    '!'|'?') return 0 ;;
    @agents) [ "$2" != none ] ;;
    *) [ "$3" != off ] ;;
  esac
}

# tools_report <plan|device>: found and missing tools for the parts that are on
tools_report() {
  w_miss=""; w_other=""; W_REQUIRED_MISSING=""
  while IFS='|' read -r w_t w_cmds w_part w_brew w_apt w_dnf w_pac w_what; do
    [ -n "$w_t" ] || continue
    case "$w_part" in '!'|'?'|@*) w_on=on ;; *) if [ "$1" = plan ]; then w_on="$(w_get "$w_part")"; else w_on="$(device_get "$w_part" on)"; fi ;; esac
    if [ "$1" = plan ]; then w_ag="$(w_get agents)"; else w_ag="$(device_mode_agents)"; fi
    if ! w_wants "$w_part" "$w_ag" "$w_on"; then continue; fi
    w_found=""
    for w_c in $w_cmds; do if command -v "$w_c" >/dev/null 2>&1; then w_found="$w_c"; break; fi; done
    if [ -n "$w_found" ]; then say "   ✅ $w_t ($w_found)  — $w_what"; continue; fi
    if [ "$w_part" = '!' ]; then say "   ❌ $w_t missing, REQUIRED  — $w_what"; W_REQUIRED_MISSING="$W_REQUIRED_MISSING $w_t"
    else say "   ·  $w_t missing  — $w_what"; fi
    case "$W_PKG" in brew) w_p="$w_brew" ;; apt-get) w_p="$w_apt" ;; dnf) w_p="$w_dnf" ;; pacman) w_p="$w_pac" ;; *) w_p="-" ;; esac
    # an older Debian or Ubuntu doesn't have every package
    if [ "$W_PKG" = apt-get ] && ! apt-cache show "$w_p" >/dev/null 2>&1; then w_p="-"; fi
    if [ "$w_p" = - ]; then w_other="$w_other $w_t"; else w_miss="$w_miss $w_p"; fi
  done <<TOOLS_EOF
$(w_tools)
TOOLS_EOF
  if [ -n "$w_miss" ]; then
    case "$W_PKG" in
      brew) say "   To add them:  brew install$w_miss" ;;
      apt-get) say "   To add them:  sudo apt install$w_miss" ;;
      dnf) say "   To add them:  sudo dnf install$w_miss" ;;
      pacman) say "   To add them:  sudo pacman -S$w_miss" ;;
    esac
  fi
  if [ -n "$w_other" ]; then say "   Not in this system's packages (see their websites):$w_other"; fi
  if [ "$1" = plan ]; then w_on="$(w_get ohmyzsh)"; else w_on="$(device_get ohmyzsh on)"; fi
  if [ "$w_on" != off ] && [ ! -d "$HOME/.oh-my-zsh" ]; then
    say "   ·  oh-my-zsh missing  — git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git ~/.oh-my-zsh"
  fi
  if [ "$DOT_OS" = linux ] && ! locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then
    say "   Locale: en_US.UTF-8 isn't generated, so the shell uses C.UTF-8."
    if [ "$W_PKG" = apt-get ]; then say "           For en_US: sudo apt install locales && sudo dpkg-reconfigure locales"; fi
  fi
  say "   Missing optional tools only switch their part off. This installer installs nothing."
  return 0
}

# --- components -------------------------------------------------------------------------

w_opt() { printf '%s\n' "$1" | tr '\t' ' ' | tr ' ' '\n' | sed -n "s/^$2=//p" | head -1; }   # LINE KEY

# w_scan_components <folder>: "tool version" for each healthy version on disk
w_scan_components() {
  grep '^@tool' "$REPO_DIR/DotFiles/config/components/components.conf" | while IFS= read -r w_line; do
    w_tool="$(printf '%s\n' "$w_line" | awk '{ print $2 }')"
    w_d="$(w_opt "$w_line" dir)"; w_root="$(w_opt "$w_line" root)"; w_bin="$(w_opt "$w_line" bin)"; w_chk="$(w_opt "$w_line" check)"
    [ -d "$1/$w_d" ] || continue
    if [ "$w_tool" = mysql ]; then w_bin="Core/bin|bin"; fi
    for w_vd in "$1/$w_d"/*/; do
      [ -d "$w_vd" ] || continue
      w_ok=0
      for w_r in $(printf '%s' "${w_root:-.}" | tr '|' ' '); do for w_b in $(printf '%s' "${w_bin:-bin}" | tr '|' ' '); do
        if [ -x "$w_vd$w_r/$w_b/$w_chk" ]; then w_ok=1; fi
      done; done
      if [ "$w_ok" = 1 ]; then printf '%s %s\n' "$w_tool" "$(basename "$w_vd")"; fi
    done
  done
}
# where an archive would be unpacked: next to it, in a folder named by its version
w_archive_dir() {
  w_ver="$(basename "$1" | grep -oE '[0-9]+(\.[0-9]+)+' | head -1)"
  printf '%s\n' "$(dirname "$1")/${w_ver:-VERSION}"
}
# archives lying in the folder, not unpacked yet
w_scan_archives() {
  for w_f in "$1"/*/*.tar.gz "$1"/*/*.tgz "$1"/*/*.tar.xz "$1"/*/*.zip; do
    [ -f "$w_f" ] || continue
    if [ ! -d "$(w_archive_dir "$w_f")" ]; then printf '%s\n' "$w_f"; fi
  done
}
w_version_sort() { sort -t. -k1,1n -k2,2n -k3,3n; }

# The device's own list: created with the repo's @tool lines, then one line per
# version found on disk that it doesn't list yet (asked). Existing lines stay.
w_own_manifest() {
  w_cdir="$(w_path "$(w_get components_dir)")"
  w_tmp="$(mktemp "${TMPDIR:-/tmp}/components.XXXXXX")"
  if [ -f "$OWN_MANIFEST" ] && grep -q '^# own list' "$OWN_MANIFEST"; then cp "$OWN_MANIFEST" "$w_tmp"
  else
    {
      printf '# own list: the tool versions approved on this device (not in the dotfiles repo).\n'
      printf '# To add one: unpack it to <components folder>/<dir>/<version>/, check its\n'
      printf '# published checksum, add its line (or run install_copy.sh setup again), then\n'
      printf '# components_check. Format: Docs/Components.md.\n'
      printf '#   <tool> <version> [default] [autoload | onpath]\n\n'
      grep '^@tool' "$REPO_DIR/DotFiles/config/components/components.conf" | sed '/^@tool mysql/s#bin=Core/bin #bin=Core/bin|bin #'
      printf '\n'
    } > "$w_tmp"
  fi
  w_scan_components "$w_cdir" > "$w_tmp.found"
  : > "$w_tmp.new"
  while read -r w_tool w_ver; do
    if ! awk -v t="$w_tool" -v v="$w_ver" '$1 == t && $2 == v { f = 1 } END { exit !f }' "$w_tmp"; then
      printf '%s %s\n' "$w_tool" "$w_ver" >> "$w_tmp.new"
    fi
  done < "$w_tmp.found"
  if [ -s "$w_tmp.new" ]; then
    say ""; say "🧩 Versions in $w_cdir that aren't approved yet:"; sed 's/^/     /' "$w_tmp.new"
    if w_yes "   Approve them on this device?" y; then
      w_auto=""; if w_yes "   Switch on the newest of each at login? (no: run use_<tool> in each shell; agents won't find it)" y; then w_auto=1; fi
      for w_tool in $(cut -d' ' -f1 "$w_tmp.new" | sort -u); do
        w_newest=""
        if ! awk -v t="$w_tool" '$1 == t && / default/ { f = 1 } END { exit !f }' "$w_tmp"; then
          w_newest="$(awk -v t="$w_tool" '$1 == t { print $2 }' "$w_tmp.new" | w_version_sort | tail -1)"
        fi
        # servers: only their clients on PATH, nothing activated
        w_login=autoload; case "$w_tool" in mysql|redis) w_login=onpath ;; esac
        awk -v t="$w_tool" '$1 == t { print $2 }' "$w_tmp.new" | w_version_sort | while IFS= read -r w_ver; do
          w_fl=""; if [ "$w_ver" = "$w_newest" ]; then w_fl=" default${w_auto:+ $w_login}"; fi
          printf '%-9s %s%s\n' "$w_tool" "$w_ver" "$w_fl"
        done >> "$w_tmp"
      done
    fi
  fi
  if ! cmp -s "$w_tmp" "$OWN_MANIFEST"; then
    backup_path_into "$OWN_MANIFEST" "$BACKUP_ROOT/$TS/home/.config/components/components.conf"
    mkdir -p "$(dirname "$OWN_MANIFEST")"; cp "$w_tmp" "$OWN_MANIFEST"
    say "✅ approved versions: ~/.config/components/components.conf"
  fi
  rm -f "$w_tmp" "$w_tmp.found" "$w_tmp.new"
  return 0
}

# --- the verb ------------------------------------------------------------------------------

w_show() {
  if ! device_set_up; then say "This device has no answers yet. Run: install_copy.sh setup"; return 0; fi
  say "This device ($DEVICE_CONF):"
  grep -v '^#' "$DEVICE_CONF" | sed 's/^/   /'
}

cmd_setup() {
  case "${1:-}" in
    '') ;;
    --defaults) W_AUTO=1 ;;
    --show) w_show; return 0 ;;
    *) die "Unknown option for setup: $1 (--defaults, --show)" ;;
  esac
  if [ -n "${DOTFILES_ANSWERS:-}" ]; then exec 3< "$DOTFILES_ANSWERS"; fi
  w_detect

  say "👋 Setting up this device"
  say "   Your answers stay here, in ~/.config/dotfiles/device.conf. Nothing goes into the repo."
  say ""
  say "1) This machine: $W_NAME, $W_ARCH, $((W_RAM / 1024)).$(( (W_RAM % 1024) * 10 / 1024 )) GB memory, packages: ${W_PKG:-unknown}"
  case "$DOT_OS:$W_NAME" in
    macos:*|linux:Debian*13*) ;;
    *) say "   ⚠️  Tested on macOS and Debian 13. This one should work, but expect rough edges." ;;
  esac
  if [ "$W_WSL" = 1 ]; then
    case "$REPO_DIR" in /mnt/*) say "   ⚠️  This repo is on the Windows disk, where file permissions and speed suffer. Better: clone it into your Linux home." ;; esac
  fi

  # suggestions, or the answers from last time
  for w_key in $(w_keys); do w_set "$w_key" "$(device_get "$w_key" "$(w_suggest "$w_key")")"; done

  say ""
  if w_yes "2) May I check what is installed? Read-only: tools on PATH, your tool folders, agent apps." y; then
    W_CHECKED=1
    tools_report plan
    if [ -n "$W_REQUIRED_MISSING" ]; then die "install$W_REQUIRED_MISSING first, then run setup again"; fi
    w_apps=""; for w_c in claude codex agy cursor docker; do if command -v "$w_c" >/dev/null 2>&1; then w_apps="$w_apps $w_c"; fi; done
    say "   Agents and containers found:${w_apps:- none}"
  else
    W_CHECKED=0
    say "   Fine. I'll use general suggestions; a missing tool only switches its part off."
    for w_c in zsh git; do command -v "$w_c" >/dev/null 2>&1 || die "$w_c is required: install it, then run setup again"; done
  fi

  say ""; say "3) A few choices (Enter keeps the one in brackets)"
  w_edit components
  if [ "$(w_get components)" = on ]; then
    w_edit components_dir
    if [ "$DOT_OS" = macos ]; then w_edit components_list; else w_set components_list own; fi
  fi
  w_edit agents
  if [ "$(w_get agents)" = direct ]; then w_edit agent_push; fi
  w_edit git_config
  if [ "$(w_get git_config)" = on ]; then w_edit git_login; w_edit git_proxy; fi

  while :; do
    w_plan
    say ""
    if [ "$(w_get agents)" = toolshelf ] && [ "$(w_path "$(w_get components_dir)")" != "$HOME/Components" ]; then
      say "   ⚠️  toolshelf looks for tools in ~/Components, not in $(w_get components_dir)."
    fi
    w_ask "4) Number to change, Enter to accept, q to quit: " ok
    case "$REPLY" in
      ok) break ;;
      q|Q) say "⏹️  Nothing was written."; return 0 ;;
      *[!0-9]*) say "   a number from the list, Enter or q" ;;
      *) w_key="$(w_keys | sed -n "${REPLY}p")"
         if [ -n "$w_key" ] && w_applies "$w_key"; then
           # on/off just flips
           if [ "$(w_choices "$w_key")" = "on off" ]; then
             if [ "$(w_get "$w_key")" = on ]; then w_set "$w_key" off; else w_set "$w_key" on; fi
           else w_edit "$w_key"; fi
         else say "   no such number"; fi ;;
    esac
  done

  mkdir -p "$DEVICE_DIR"
  backup_path_into "$DEVICE_CONF" "$BACKUP_ROOT/$TS/home/.config/dotfiles/device.conf"
  {
    printf '# This device'\''s answers. Change them with: install_copy.sh setup (then deploy).\n'
    for w_key in $(w_keys); do printf '%s=%s\n' "$w_key" "$(w_get "$w_key")"; done
  } > "$DEVICE_CONF"
  say ""; say "✅ saved: ~/.config/dotfiles/device.conf"

  if [ "$(w_get components)" = on ] && [ "$(w_get components_list)" = own ]; then
    w_own_manifest
    w_arch="$(w_scan_archives "$(w_path "$(w_get components_dir)")")"
    if [ -n "$w_arch" ]; then
      say ""; say "📦 Downloaded but not unpacked (unpack to <folder>/<version>/, then run setup again):"
      printf '%s\n' "$w_arch" | while IFS= read -r w_f; do
        w_d="$(w_archive_dir "$w_f")"
        case "$w_f" in
          *.zip) say "     $w_f" ;;
          *) say "     mkdir '$w_d' && tar xf '$w_f' -C '$w_d' --strip-components=1" ;;
        esac
      done
    fi
  fi
  say ""
  if [ "$W_AUTO" = 1 ]; then say "Next: install_copy.sh deploy"; return 0; fi
  if w_yes "5) Deploy now? Everything it replaces is backed up first." y; then cmd_deploy
  else say "Later: install_copy.sh deploy"; fi
}
