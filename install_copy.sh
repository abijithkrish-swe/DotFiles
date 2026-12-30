#!/bin/sh
# -----------------------------------------------------------------------------
# install_copy.sh — manage dotfiles between repo and $HOME
#
# Verbs:
#   setup                    New device: a short wizard asks what you want here,
#                            then deploys. Answers stay on the device.
#   deploy [--force]         repo → $HOME, fresh install (mirror ~/.zsh.d).
#                            First reviews any local drift so you can fold edits
#                            back to repo before they're overwritten.
#   sync   [--force]         Bidirectional reconcile (per-file direction choice).
#                            No side is authoritative; pick repo→home or home→repo
#                            for each change.
#   backup list              List backup timestamps under Backup/.
#   backup show [ts]         Summarize what's in a backup.
#   backup create            Manual full snapshot of $HOME paths the repo manages
#                            (excluding ~/.config/secrets).
#   backup restore [ts]      Restore $HOME from a backup.
#   identity                 Set this machine's git identity (prompts).
#   agents                   Merge agent guardrails into Claude Code config
#                            (~/.claude and ~/.config/claude-personal).
#   help                     Show usage.
#
# ~/.config/secrets/ is always excluded from deploy, sync, and backup.
# Git identity is machine-local (~/.config/git/identity + identity.d/), never in
# the repo: deploy offers to create it, and a [user] section folded back into
# the repo's git config is stripped automatically.
# -----------------------------------------------------------------------------

set -e

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKUP_ROOT="$REPO_DIR/Backup"
TS="$(date +%Y%m%d-%H%M%S)"
TAB="$(printf '\t')"
SECRETS_REL=".config/secrets"
GIT_CFG_DIR="$HOME/.config/git"
IDENTITY_FILE="$GIT_CFG_DIR/identity"
IDENTITY_DIR="$GIT_CFG_DIR/identity.d"
REPO_GIT_CONFIG="$REPO_DIR/DotFiles/config/git/config"

say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "❌ $*" >&2; exit 1; }

# -----------------------------------------------------------------------------
# Platform and device. What a device gets is its own choice (install_copy.sh
# setup → ~/.config/dotfiles/device.conf, DotFiles/setup/wizard.sh). A Mac that
# never ran setup gets everything; Linux (WSL included) runs setup first.
# -----------------------------------------------------------------------------
case "$(uname -s)" in
  Darwin) DOT_OS=macos ;;
  Linux)  DOT_OS=linux ;;
  *)      DOT_OS=other ;;
esac
. "$REPO_DIR/DotFiles/setup/wizard.sh"

platform_guard() {   # <verb>
  case "$DOT_OS" in
    other) die "unsupported system: $(uname -s). Use macOS or Linux; on Windows, use WSL and run this inside it." ;;
    linux)
      case "$1" in setup|backup|identity|mission-control|aiorca) return 0 ;; esac
      device_set_up || die "this device isn't set up yet. Run: sh install_copy.sh setup" ;;
  esac
  return 0
}

# ~/.config/git/platform: the git settings that depend on the device (editor,
# proxy, where tokens are kept). Written by deploy and sync. A Mac that never
# ran setup includes config.macos, deployed next to it.
write_git_platform() {
  if device_skips git; then return 0; fi
  _gp_new="$(mktemp "${TMPDIR:-/tmp}/git-platform.XXXXXX")"
  if device_set_up; then
    printf '# Written by install_copy.sh from ~/.config/dotfiles/device.conf.\n' > "$_gp_new"
    git config -f "$_gp_new" core.editor "$(device_get editor vi)"
    _gp_v="$(device_get git_proxy none)"
    if [ "$_gp_v" != none ]; then git config -f "$_gp_new" http.proxy "$_gp_v"; fi
    case "$(device_get git_login none)" in
      keychain) git config -f "$_gp_new" credential.helper osxkeychain ;;
      memory)   git config -f "$_gp_new" credential.helper "cache --timeout=28800" ;;
      windows)  git config -f "$_gp_new" credential.helper "$(printf '%s' "$W_GCM" | sed 's/ /\\ /g')" ;;
      file)     # one token per repo (useHttpPath); never deployed, synced or backed up
        mkdir -p "$HOME/$SECRETS_REL"; chmod 700 "$HOME/$SECRETS_REL"
        git config -f "$_gp_new" credential.helper "store --file ~/.config/secrets/git-credentials" ;;
    esac
    _gp=device.conf
  else
    _gp=config.macos
    printf '# Written by install_copy.sh: git settings for this OS.\n[include]\n\tpath = ~/.config/git/%s\n' "$_gp" > "$_gp_new"
  fi
  if ! cmp -s "$_gp_new" "$GIT_CFG_DIR/platform"; then
    mkdir -p "$GIT_CFG_DIR"
    cp "$_gp_new" "$GIT_CFG_DIR/platform"
    say "  ➡️  $GIT_CFG_DIR/platform → $_gp"
  fi
  rm -f "$_gp_new"
  return 0
}

# ask <prompt> — read one line into REPLY from the terminal (stdin if no tty).
ask() {
  if { : < /dev/tty; } 2>/dev/null; then
    printf '%s' "$1" > /dev/tty
    IFS= read -r REPLY < /dev/tty || REPLY=""
  else
    printf '%s' "$1" >&2
    IFS= read -r REPLY || REPLY=""
  fi
}

usage() {
  cat <<'EOF'
Usage: install_copy.sh <verb> [options]

Verbs:
  setup  [--defaults|--show]
                           Start here on a new device (macOS, Linux, WSL). Looks
                           at the machine, asks what you want, shows the plan,
                           then deploys. Run it again to change something.
                           Answers: ~/.config/dotfiles/device.conf, not the repo.
                           --defaults saves the suggestions without asking;
                           --show prints this device's answers.

  deploy [--force]         Fresh install repo → $HOME.
                           Step 1: review local drift (home edits vs repo).
                                   Per file: fold to repo or discard.
                           Step 2: full backup of touched home paths.
                           Step 3: apply.
                              ~/.zshrc, ~/.vimrc → copy
                              ~/.zsh.d/         → mirror (--delete)
                              ~/.config/<x>/    → merge (untracked files kept)
                              ~/.config/secrets/→ skipped
                           --force skips step 1 (drift discarded).

  sync   [--force]         Bidirectional reconcile, no fresh install.
                           ~/.zshrc with lines apps appended: [m] moves them to
                           ~/.zshrc.local, then restores the repo version (deploy
                           offers the same in its drift review).
                           Per change, pick a direction:
                              [>] repo → home    [<] home → repo
                              [x] delete (only when one side is missing)
                              [s] skip           [q] quit
                           --force is not very meaningful here; it auto-skips
                           every change instead of prompting.

  backup list              List backup timestamps.
  backup show [ts]         Summarize what's in a backup (latest if no ts).
  backup create            Full snapshot of $HOME paths the repo manages
                           (excluding ~/.config/secrets) → Backup/<ts>/manual/.
  backup restore [ts]      Restore $HOME from Backup/<ts>/home (or manual/).

  identity                 Set this machine's git identity (prompts):
                              default name/email, plus optional per-folder
                              identities (e.g. ~/Projects/Personal → personal).
                           Stored in ~/.config/git/identity (+ identity.d/),
                           never in the repo. deploy offers it when missing.

  agents                   Agent guardrails for Claude Code, in every config dir
                           found (~/.claude, ~/.config/claude-personal):
                              settings.json: + toolshelf permissions (read tools
                                allowed, run asks), install denies, and a
                                PreToolUse hook (~/.config/agents/guard.sh)
                                that enforces blocklist.txt, plus sounds
                                (Notification: needs you, Stop: done)
                              CLAUDE.md: + @~/.config/agents/AGENTS.md
                           Merge only (your settings kept), backed up, re-runnable.
                           deploy offers it. If Mission Control is cloned, it
                           also asks about its hooks (see below).

  mission-control [--dir <folder>] [--remove]
                           Mission Control's six session hooks (its dashboard
                           sees the Claude sessions you start yourself), in
                           every Claude config dir. Asks first, default no;
                           never on a work device. Runs Mission Control's own
                           scripts/claude-hooks.sh. Needs jq, Node 26.7+ (an
                           approved component is found), and a hub that has
                           been started once; until then it says what's missing.
                           --remove takes them out; everything else stays.

  aiorca [--dir <folder>]  AIOrca / ACN's deny rules (Claude never reads or
                           edits ~/.acn keys, tokens, state), from AIOrca's own
                           skills/settings-snippet.json, in every Claude config.
                           agents asks about it when AIOrca is cloned.

                           Where projects are looked for: --dir, else $MC_DIR /
                           $AIORCA_DIR (set them in ~/.zshrc.local on a device
                           where the folder differs), else the usual folders.

  help                     Show this message.

Platforms: macOS and Linux (tested on Debian 13), Windows through WSL. Linux
  needs `setup` once before the other verbs. Docs/Setup.md.

Examples:
  install_copy.sh setup
  install_copy.sh deploy
  install_copy.sh deploy --force
  install_copy.sh sync
  install_copy.sh backup list
  install_copy.sh backup show
  install_copy.sh backup create
  install_copy.sh identity
  install_copy.sh agents
EOF
}

# -----------------------------------------------------------------------------
# Generic helpers
# -----------------------------------------------------------------------------

copy_path() {
  src="$1"; dest="$2"
  mkdir -p "$(dirname "$dest")"
  if [ -d "$src" ]; then
    mkdir -p "$dest"
    if command -v rsync >/dev/null 2>&1; then rsync -a "$src"/ "$dest"/
    else cp -R "$src"/. "$dest"/
    fi
  else
    cp -f "$src" "$dest"
  fi
}

mirror_dir() {
  src="$1"; dest="$2"
  mkdir -p "$dest"
  if command -v rsync >/dev/null 2>&1; then
    rsync -a --delete "$src"/ "$dest"/
  else
    rm -rf "$dest"
    cp -R "$src" "$dest"
  fi
}

backup_path_into() {
  src="$1"; bkp="$2"
  [ -e "$src" ] || return 0
  mkdir -p "$(dirname "$bkp")"
  if [ -d "$src" ]; then
    if command -v rsync >/dev/null 2>&1; then rsync -a "$src"/ "$bkp"/
    else cp -R "$src" "$bkp"
    fi
  else
    cp -f "$src" "$bkp"
  fi
}

# Write a SKIPPED.md note at the backup root explaining what merge-mode dirs
# left untouched (Docker contexts, Colima VM images, etc. — runtime state that
# apps regenerate, deliberately not backed up because deploy never touches it).
write_skip_summary() {
  bkroot_kind="$1"   # "home" or "manual" — used only for the heading
  ts_root="$BACKUP_ROOT/$TS"
  outfile="$ts_root/SKIPPED.md"
  body="$(mktemp "${TMPDIR:-/tmp}/skip.XXXXXX")"

  deploy_pairs | while IFS="$TAB" read -r src dest mode; do
    [ "$mode" = "merge" ] || continue
    [ -d "$dest" ] || continue
    rel="${dest#"$HOME"/}"
    home_files="$(find "$dest" -type f 2>/dev/null | wc -l | tr -d ' ')"
    home_size="$(du -sh "$dest" 2>/dev/null | cut -f1)"
    repo_files="$(find "$src" -type f 2>/dev/null | wc -l | tr -d ' ')"
    printf -- '- ~/%s/  — home: %s files (%s)  • repo-tracked: %s files\n' \
      "$rel" "$home_files" "$home_size" "$repo_files" >> "$body"
  done

  if [ -s "$body" ]; then
    {
      printf '# Skip notes — backup %s (%s)\n\n' "$TS" "$bkroot_kind"
      printf 'These paths use **merge-mode** deploy. Only files present in the repo\n'
      printf 'source were backed up. Anything else in the home directory (runtime state,\n'
      printf 'VM images, caches, plugin binaries, secrets) was deliberately skipped to\n'
      printf 'keep backups small and fast — deploy never touches those files anyway.\n\n'
      cat "$body"
      printf '\nRestore from this backup will only restore the repo-tracked files;\n'
      printf 'the apps that own these dirs will regenerate any missing runtime state.\n'
    } > "$outfile"
    say "📝 skip summary: $outfile"
  fi
  rm -f "$body"
}

# Back up a deploy-pair's home side, scoped to what deploy would actually touch.
#   file/mirror → back up the whole home path
#   merge       → back up only files that ALSO exist in the repo source
#                 (untracked files like Docker buildx cache, plugin binaries,
#                 token seeds are preserved by deploy and don't need backup)
backup_pair_into() {
  bkroot="$1"; src_repo="$2"; dest_home="$3"; mode="$4"
  [ -e "$dest_home" ] || return 0
  rel="${dest_home#"$HOME"/}"
  case "$mode" in
    file|mirror)
      backup_path_into "$dest_home" "$bkroot/$rel"
      say "  📦 $dest_home"
      ;;
    merge)
      [ -d "$src_repo" ] || return 0
      ( cd "$src_repo" && find . -type f ) | sed 's|^\./||' | while IFS= read -r r; do
        h="$dest_home/$r"
        [ -e "$h" ] || continue
        backup_path_into "$h" "$bkroot/$rel/$r"
      done
      # `if`, not `[ ] && say`: with set -e, a false test as the function's
      # last command returned 1 and silently killed the whole deploy (seen when
      # a merge dir existed but none of its repo files did yet).
      if [ -d "$bkroot/$rel" ]; then say "  📦 $dest_home (tracked files only)"; fi
      ;;
  esac
  return 0
}

diff_two_files() {
  left="$1"; right="$2"
  if command -v icdiff >/dev/null 2>&1; then
    icdiff -L "$left (current)" -L "$right (incoming)" "$left" "$right" || true
  else
    width="$(tput cols 2>/dev/null || echo 160)"
    say "─── LEFT: $left  │  RIGHT: $right ───"
    diff -y -W "$width" "$left" "$right" || true
  fi
}

# -----------------------------------------------------------------------------
# Deploy plan: list of (repo_src, home_dest, mode)
# mode ∈ { file, mirror, merge }
# -----------------------------------------------------------------------------

deploy_pairs() {
  printf "%s${TAB}%s${TAB}file\n"   "$REPO_DIR/DotFiles/zshrc" "$HOME/.zshrc"
  printf "%s${TAB}%s${TAB}file\n"   "$REPO_DIR/DotFiles/vimrc" "$HOME/.vimrc" | if device_skips vimrc; then cat >/dev/null; else cat; fi
  printf "%s${TAB}%s${TAB}mirror\n" "$REPO_DIR/DotFiles/zsh.d" "$HOME/.zsh.d"
  if [ -d "$REPO_DIR/DotFiles/config" ]; then
    find "$REPO_DIR/DotFiles/config" -mindepth 1 -maxdepth 1 -print | while read -r item; do
      name="$(basename "$item")"
      [ "$name" = "secrets" ] && continue
      if device_skips "$name"; then continue; fi
      if [ "$name" = agents ] && [ "$(device_mode_agents)" = direct ]; then
        # per file: the "direct" rules replace the shared file of that name
        { ( cd "$item" && find . -type f ); ( cd "$SETUP_SRC/agents-direct" && find . -type f ); } \
          | sed 's|^\./||' | sort -u | while IFS= read -r f; do
          if [ -f "$SETUP_SRC/agents-direct/$f" ]; then vsrc="$SETUP_SRC/agents-direct/$f"; else vsrc="$item/$f"; fi
          printf "%s${TAB}%s${TAB}file\n" "$vsrc" "$HOME/.config/$name/$f"
        done
        continue
      fi
      printf "%s${TAB}%s${TAB}merge\n" "$item" "$HOME/.config/$name"
    done
  fi
}

# -----------------------------------------------------------------------------
# Change classification
# -----------------------------------------------------------------------------

# classify_into <out_file> <home_path> <repo_path> <pair_mode>
# Emits per-file records: <home_path>\t<repo_path>\t<status>\t<pair_mode>
# status ∈ { DIFFERS, ONLY_HOME, ONLY_REPO }
classify_into() {
  out="$1"; hp="$2"; rp="$3"; mode="$4"

  if [ -d "$rp" ] || [ -d "$hp" ]; then
    classify_dir_into "$out" "$hp" "$rp" "$mode"
    return
  fi

  if [ -e "$rp" ] && [ ! -e "$hp" ]; then
    printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "ONLY_REPO" "$TAB" "$mode" >> "$out"
  elif [ ! -e "$rp" ] && [ -e "$hp" ]; then
    printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "ONLY_HOME" "$TAB" "$mode" >> "$out"
  elif [ -e "$rp" ] && ! cmp -s "$rp" "$hp"; then
    printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "DIFFERS" "$TAB" "$mode" >> "$out"
  fi
}

# Walk a dir-pair using a recursive enumeration so we can see per-file changes,
# including files only in one side (which `diff -qr` would emit as "Only in …"
# at directory granularity without recursing into added subdirs).
classify_dir_into() {
  out="$1"; hd="$2"; rd="$3"; mode="$4"

  # Build a unique sorted list of relative file paths under either side.
  # For merge pairs (e.g. ~/.config/docker), home-only files are preserved by
  # deploy, so we don't need to enumerate the home side (which can be huge:
  # buildx cache, contexts, plugin binaries, etc.). Only mirror pairs need
  # the home walk so ONLY_HOME files (which mirror would --delete) are caught.
  rels="$(mktemp "${TMPDIR:-/tmp}/cls-rels.XXXXXX")"
  if [ -d "$rd" ]; then
    ( cd "$rd" && find . -type f ) | sed 's|^\./||' >> "$rels" || true
  fi
  if [ "$mode" = "mirror" ] && [ -d "$hd" ]; then
    ( cd "$hd" && find . -type f ) | sed 's|^\./||' >> "$rels" || true
  fi

  sort -u "$rels" | while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    h="$hd/$rel"; r="$rd/$rel"
    if [ -e "$r" ] && [ ! -e "$h" ]; then
      printf '%s%s%s%s%s%s%s\n' "$h" "$TAB" "$r" "$TAB" "ONLY_REPO" "$TAB" "$mode" >> "$out"
    elif [ ! -e "$r" ] && [ -e "$h" ]; then
      printf '%s%s%s%s%s%s%s\n' "$h" "$TAB" "$r" "$TAB" "ONLY_HOME" "$TAB" "$mode" >> "$out"
    elif [ -e "$r" ] && ! cmp -s "$r" "$h"; then
      printf '%s%s%s%s%s%s%s\n' "$h" "$TAB" "$r" "$TAB" "DIFFERS" "$TAB" "$mode" >> "$out"
    fi
  done
  rm -f "$rels"
}

detect_changes() {
  out="$1"
  : > "$out"
  deploy_pairs | while IFS="$TAB" read -r src dest mode; do
    classify_into "$out" "$dest" "$src" "$mode"
  done
}

show_change_diff() {
  hp="$1"; rp="$2"; status="$3"
  case "$status" in
    DIFFERS)   diff_two_files "$hp" "$rp" ;;
    ONLY_REPO) say "(only in repo — does not exist in home yet)" ;;
    ONLY_HOME) say "(only in home — not present in repo)" ;;
  esac
}

# -----------------------------------------------------------------------------
# Deploy
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# ~/.zshrc lines added by apps
# -----------------------------------------------------------------------------
# Installers and apps (an IDE's PATH line, the zero-trust helper's proxy
# exports, …) append to ~/.zshrc. Those lines are machine-specific: they belong
# in ~/.zshrc.local (sourced by the repo's .zshrc), not in the repo, and deploy
# would otherwise overwrite them.

ZSHRC_LOCAL="$HOME/.zshrc.local"

# zshrc_extra_lines <home> <repo> <out>: succeed if <home> is <repo> plus
# lines appended at the end, writing those lines to <out>.
zshrc_extra_lines() {
  # Also handles an app appending without a newline first, which glues its
  # text onto the last repo line: that remainder becomes the first extra line.
  : > "$3"
  awk -v out="$3" '
    NR == FNR { r[FNR] = $0; n = FNR; next }           # repo file
    FNR < n   { if ($0 != r[FNR]) { bad = 1; exit } next }
    FNR == n  {
      if ($0 == r[n]) next
      if (index($0, r[n]) == 1) { print substr($0, length(r[n]) + 1) > out; extra = 1; next }
      bad = 1; exit
    }
    { print > out; extra = 1 }
    END { exit (bad || !extra) ? 1 : 0 }
  ' "$2" "$1"
}

# move_to_zshrc_local <lines-file>: append non-blank lines not already in
# ~/.zshrc.local (backed up first). Prints what happened.
# (sh functions share variables: zl_* names keep backup_path_into's src/bkp
# from clobbering ours)
move_to_zshrc_local() {
  zl_src="$1"
  backup_path_into "$ZSHRC_LOCAL" "$BACKUP_ROOT/$TS/home/.zshrc.local"
  [ -f "$ZSHRC_LOCAL" ] || : > "$ZSHRC_LOCAL"
  zl_new="$(mktemp "${TMPDIR:-/tmp}/zshrc-local.XXXXXX")"
  while IFS= read -r zl_line || [ -n "$zl_line" ]; do
    case "$zl_line" in *[![:space:]]*) ;; *) continue ;; esac
    grep -qxF -- "$zl_line" "$ZSHRC_LOCAL" || printf '%s\n' "$zl_line" >> "$zl_new"
  done < "$zl_src"
  if [ -s "$zl_new" ]; then
    {
      printf '\n# Moved from ~/.zshrc by install_copy.sh on %s\n' "$(date '+%Y-%m-%d %H:%M')"
      cat "$zl_new"
    } >> "$ZSHRC_LOCAL"
    say "✅ moved $(wc -l < "$zl_new" | tr -d ' ') line(s) → ~/.zshrc.local"
  else
    say "✅ already in ~/.zshrc.local (nothing new to move)"
  fi
  rm -f "$zl_new"
}

# Both sides changed? Fold [y] copies the WHOLE home file over the repo one,
# so lines only the repo has would be lost (2026-11-19: a new docker pin in
# components.conf was dropped when home had a different new line).
# Writes the repo-only lines to $3 and the home-only lines to $4 (blank lines
# ignored). Returns 0 when the repo has lines home lacks. Regular files only.
fold_conflict_lines() {
  : > "$3"; : > "$4"
  if [ ! -f "$1" ] || [ ! -f "$2" ]; then return 1; fi
  grep -vxF -f "$1" "$2" | grep -v '^[[:space:]]*$' > "$3" || true
  grep -vxF -f "$2" "$1" | grep -v '^[[:space:]]*$' > "$4" || true
  if [ -s "$3" ]; then return 0; fi
  return 1
}

# Print a fold conflict found by fold_conflict_lines (at most 10 lines each).
# $3/$4: the keys that copy home→repo / repo→home (deploy: [y] / [n]; sync: [<] / [>]).
say_fold_conflict() {
  to_repo="${3:-[y] fold}"; to_home="${4:-[n] discard}"
  say "⚠️  Both sides changed. The repo has $(wc -l < "$1" | tr -d ' ') line(s) that home lacks; $to_repo would DROP them from the repo:"
  head -10 "$1" | while IFS= read -r l; do say "     repo only: $l"; done
  if [ -s "$2" ]; then
    say "   Home has $(wc -l < "$2" | tr -d ' ') line(s) the repo lacks; $to_home would drop them:"
    head -10 "$2" | while IFS= read -r l; do say "     home only: $l"; done
    say "   Safest: [q] quit, add the home-only lines above to the repo, then run again."
  fi
  return 0
}

cmd_deploy() {
  force=0
  for a in "$@"; do
    case "$a" in
      --force) force=1 ;;
      *) die "Unknown option for deploy: $a" ;;
    esac
  done
  [ -d "$REPO_DIR/DotFiles" ] || die "Missing DotFiles/ in repo root"

  changes="$(mktemp "${TMPDIR:-/tmp}/deploy-changes.XXXXXX")"
  drift_sel="$(mktemp "${TMPDIR:-/tmp}/deploy-drift.XXXXXX")"
  trap 'rm -f "$changes" "$drift_sel"' EXIT

  detect_changes "$changes"

  # Drift = changes deploy would clobber/lose:
  #   DIFFERS (any pair): home edit will be overwritten
  #   ONLY_HOME on mirror pair (.zsh.d): file will be deleted by --delete
  # ONLY_HOME on merge pair (.config/<x>) is preserved by deploy → not drift.
  drift="$(mktemp "${TMPDIR:-/tmp}/deploy-drift-pending.XXXXXX")"
  while IFS="$TAB" read -r hp rp status mode; do
    case "$status" in
      DIFFERS)
        printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "$status" "$TAB" "$mode" >> "$drift"
        ;;
      ONLY_HOME)
        [ "$mode" = "mirror" ] && \
          printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "$status" "$TAB" "$mode" >> "$drift"
        ;;
    esac
  done < "$changes"

  say "📋 Deploy plan: repo → \$HOME (~/.config/secrets is skipped)"
  if [ -s "$drift" ] && device_set_up && [ ! -d "$HOME/.zsh.d" ]; then
    say "   First deploy here. These files of yours are replaced, and backed up in $BACKUP_ROOT/$TS/home:"
    cut -f1 "$drift" | sed 's/^/     /'
    say "   Lines you want to keep go in ~/.zshrc.local, which stays yours."
    say ""
    : > "$drift"
  fi
  if [ ! -d "$HOME/.zsh.d" ] && ! device_set_up; then
    say "   ℹ️  New Mac? \`install_copy.sh setup\` lets you choose what you want first. This deploys everything."
  fi
  if [ -s "$drift" ]; then
    n_drift="$(wc -l < "$drift" | tr -d ' ')"
    say "⚠️  $n_drift local change(s) detected in \$HOME that deploy would overwrite/delete."
  else
    say "✅ no local drift detected."
  fi
  say ""

  # Drift review (skip if --force).
  if [ -s "$drift" ] && [ "$force" -eq 0 ]; then
    say "🔎 Drift review — fold local edits back to repo before deploy clobbers them."
    say "   Keys: [y] fold to repo  [n] discard (deploy will overwrite)  [a] fold-all  [q] quit deploy"
    apply_all=0
    quit=0
    while IFS="$TAB" read -r hp rp status mode; do
      say ""
      say "----- $hp [$status] -----"
      show_change_diff "$hp" "$rp" "$status"

      conflict=0
      c_repo="$(mktemp "${TMPDIR:-/tmp}/fold-repo-only.XXXXXX")"
      c_home="$(mktemp "${TMPDIR:-/tmp}/fold-home-only.XXXXXX")"
      if [ "$status" = "DIFFERS" ] && fold_conflict_lines "$hp" "$rp" "$c_repo" "$c_home"; then
        conflict=1
        say_fold_conflict "$c_repo" "$c_home"
      fi
      rm -f "$c_repo" "$c_home"

      # fold-all never folds over repo-only lines without asking
      if [ "$apply_all" -eq 1 ] && [ "$conflict" -eq 1 ]; then
        say "   (fold-all is on, but this one needs your answer)"
      elif [ "$apply_all" -eq 1 ]; then
        printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "$status" "$TAB" "$mode" >> "$drift_sel"
        say "✅ folded (all)"
        continue
      fi

      extra="$(mktemp "${TMPDIR:-/tmp}/zshrc-extra.XXXXXX")"
      if [ "$hp" = "$HOME/.zshrc" ] && [ "$status" = "DIFFERS" ] && zshrc_extra_lines "$hp" "$rp" "$extra"; then
        say "ℹ️  ~/.zshrc is the repo version plus $(wc -l < "$extra" | tr -d ' ') appended line(s) (apps add these)."
        printf "[m] move them to ~/.zshrc.local (recommended) / fold to repo? [m/y/n/a/q]: " > /dev/tty
      else
        printf "Fold to repo? [y/n/a/q]: " > /dev/tty
      fi
      IFS= read -r ans < /dev/tty
      case "$ans" in
        m|M) if [ -s "$extra" ]; then
               move_to_zshrc_local "$extra"   # deploy then restores the repo's ~/.zshrc
             else
               say "⚠️  m only applies to lines appended to ~/.zshrc; discarded"
             fi ;;
        y|Y) printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "$status" "$TAB" "$mode" >> "$drift_sel"
             say "✅ folded" ;;
        a|A) printf '%s%s%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "$status" "$TAB" "$mode" >> "$drift_sel"
             apply_all=1
             say "✅ folded (apply-all)" ;;
        q|Q) quit=1; break ;;
        *)   say "⏭️  discarded" ;;
      esac
      rm -f "$extra"
    done < "$drift"
    rm -f "$drift"

    if [ "$quit" -eq 1 ]; then
      say "⏹️  deploy aborted. Nothing was written."
      exit 0
    fi

    if [ -s "$drift_sel" ]; then
      bkroot_repo="$BACKUP_ROOT/$TS/repo"
      say ""
      say "⬅️  Folding selected drift to repo (with backup of repo target):"
      while IFS="$TAB" read -r hp rp status mode; do
        repo_rel="${rp#"$REPO_DIR"/}"
        backup_path_into "$rp" "$bkroot_repo/$repo_rel"
        copy_path "$hp" "$rp"
        say "  ⬅️  $hp → $rp"
      done < "$drift_sel"
      strip_repo_identity
    fi
  else
    rm -f "$drift"
  fi

  # Confirm before destructive deploy step (unless --force).
  say ""
  if [ "$force" -eq 0 ]; then
    printf "Proceed with full deploy? [y/N]: " > /dev/tty
    IFS= read -r ans < /dev/tty
    case "$ans" in y|Y) ;; *) say "⏹️  deploy cancelled."; exit 0 ;; esac
  fi

  # Full backup of home paths the repo manages (skip secrets).
  say ""
  say "📦 Full backup of home paths (excluding ~/.config/secrets)…"
  bkroot_home="$BACKUP_ROOT/$TS/home"
  deploy_pairs | while IFS="$TAB" read -r src dest mode; do
    backup_pair_into "$bkroot_home" "$src" "$dest" "$mode"
  done
  write_skip_summary "home"

  # Apply.
  say ""
  say "➡️  Applying deploy…"
  deploy_pairs | while IFS="$TAB" read -r src dest mode; do
    case "$mode" in
      mirror) mirror_dir "$src" "$dest" ;;
      *)      copy_path  "$src" "$dest" ;;
    esac
    say "  ➡️  $dest  ($mode)"
  done
  mkdir -p "$HOME/.zshcache/sessions" "$HOME/.zshcache/zoxide" "$HOME/.zshcache/vim/swap" "$HOME/.zshcache/vim/backup" "$HOME/.zshcache/vim/undo"
  write_device_zsh
  write_git_platform

  # First deploy on a machine: no git identity yet.
  if [ ! -f "$IDENTITY_FILE" ] && ! device_skips git; then
    say ""
    if [ "$force" -eq 1 ]; then
      say "🪪 No git identity on this machine yet. Run: install_copy.sh identity"
    else
      ask "🪪 No git identity on this machine yet. Set it up now? [Y/n]: "
      case "$REPLY" in
        n|N) say "ℹ️  Later: install_copy.sh identity" ;;
        *)   cmd_identity ;;
      esac
    fi
  fi

  # Agent guardrails for Claude Code (merge into existing settings, backed up)
  if { [ -n "$(claude_config_dirs)" ] && { [ "$(device_mode_agents)" != none ] || agents_present; }; } \
    || other_clis_present || { device_set_up && [ "$(device_mode_agents)" = direct ] && [ -n "$(other_clis)" ]; }; then
    say ""
    if [ "$force" -eq 1 ] || device_set_up; then   # setup already asked
      cmd_agents || true
    else
      ask "🛡️  Apply agent guardrails to Claude Code config (merge, backed up)? [Y/n]: "
      case "$REPLY" in
        n|N) say "ℹ️  Later: install_copy.sh agents" ;;
        *)   cmd_agents || true ;;
      esac
    fi
  fi

  if device_set_up; then
    if [ "$DOT_OS" = linux ]; then w_detect; say ""; say "🧰 Tools for the parts this device uses:"; tools_report device; fi
    case "${SHELL:-}" in */zsh) ;; *) say ""; say "   Your login shell isn't zsh yet:  chsh -s $(command -v zsh || echo /usr/bin/zsh)" ;; esac
  fi

  say ""
  say "✅ deploy complete. Backup root: $BACKUP_ROOT/$TS"
  say "   Open a new shell or run: exec zsh"
}

# -----------------------------------------------------------------------------
# Sync (bidirectional)
# -----------------------------------------------------------------------------

cmd_sync() {
  force=0
  for a in "$@"; do
    case "$a" in
      --force) force=1 ;;
      *) die "Unknown option for sync: $a" ;;
    esac
  done

  changes="$(mktemp "${TMPDIR:-/tmp}/sync-changes.XXXXXX")"
  actions="$(mktemp "${TMPDIR:-/tmp}/sync-actions.XXXXXX")"
  trap 'rm -f "$changes" "$actions"' EXIT

  detect_changes "$changes"

  if [ ! -s "$changes" ]; then
    say "✅ repo and \$HOME are already in sync (excluding ~/.config/secrets)."
    exit 0
  fi

  n="$(wc -l < "$changes" | tr -d ' ')"
  say "📋 Sync review: $n change(s) between repo and \$HOME"
  say "   Keys per item:"
  say "     [>] repo → home    [<] home → repo    [x] delete (when only-side)"
  say "     [s] skip           [q] quit"
  say ""

  if [ "$force" -eq 1 ]; then
    say "ℹ️  --force: every change skipped. Nothing to do."
    exit 0
  fi

  quit=0
  while IFS="$TAB" read -r hp rp status mode; do
    say ""
    say "----- $hp [$status] -----"
    show_change_diff "$hp" "$rp" "$status"

    extra="$(mktemp "${TMPDIR:-/tmp}/zshrc-extra.XXXXXX")"
    case "$status" in
      DIFFERS)
        if [ "$hp" = "$HOME/.zshrc" ] && zshrc_extra_lines "$hp" "$rp" "$extra"; then
          say "ℹ️  ~/.zshrc is the repo version plus $(wc -l < "$extra" | tr -d ' ') appended line(s) (apps add these)."
          printf "Action? [m move them to ~/.zshrc.local, then repo → home / > / < / s / q]: " > /dev/tty
        else
          : > "$extra"
          c_repo="$(mktemp "${TMPDIR:-/tmp}/fold-repo-only.XXXXXX")"
          c_home="$(mktemp "${TMPDIR:-/tmp}/fold-home-only.XXXXXX")"
          if fold_conflict_lines "$hp" "$rp" "$c_repo" "$c_home" && [ -s "$c_home" ]; then
            say_fold_conflict "$c_repo" "$c_home" "[<]" "[>]"
          fi
          rm -f "$c_repo" "$c_home"
          printf "Action? [>/</s/q]: " > /dev/tty
        fi
        ;;
      ONLY_HOME)
        printf "Action? [< add to repo / x delete from home / s skip / q quit]: " > /dev/tty
        ;;
      ONLY_REPO)
        printf "Action? [> add to home / s skip / q quit]: " > /dev/tty
        ;;
    esac
    IFS= read -r ans < /dev/tty

    case "$ans" in
      m|M) if [ -s "$extra" ]; then
             move_to_zshrc_local "$extra"
             printf '%s%s%s%s%s\n' "$rp" "$TAB" "$hp" "$TAB" "R2H" >> "$actions"
             say "✅ queued: repo → home (~/.zshrc back to the repo version)"
           else
             say "⚠️  m only applies to lines appended to ~/.zshrc, skipping"
           fi ;;
      ">") [ "$status" != "ONLY_HOME" ] || { say "⚠️  > not valid here, skipping"; continue; }
           printf '%s%s%s%s%s\n' "$rp" "$TAB" "$hp" "$TAB" "R2H" >> "$actions"
           say "✅ queued: repo → home" ;;
      "<") [ "$status" != "ONLY_REPO" ] || { say "⚠️  < not valid here, skipping"; continue; }
           printf '%s%s%s%s%s\n' "$hp" "$TAB" "$rp" "$TAB" "H2R" >> "$actions"
           say "✅ queued: home → repo" ;;
      "x"|"X")
           if [ "$status" = "ONLY_HOME" ]; then
             printf '%s%s%s%s%s\n' "$hp" "$TAB" "" "$TAB" "DELHOME" >> "$actions"
             say "✅ queued: delete $hp"
           else
             say "⚠️  x not valid here, skipping"
           fi ;;
      "q"|"Q") quit=1; break ;;
      *) say "⏭️  skipped" ;;
    esac
    rm -f "$extra"
  done < "$changes"

  if [ "$quit" -eq 1 ]; then
    if [ -s "$actions" ]; then
      printf "Apply queued actions before quitting? [y/N]: " > /dev/tty
      IFS= read -r ans < /dev/tty
      case "$ans" in y|Y) ;; *) say "⏹️  aborted, nothing applied."; exit 0 ;; esac
    else
      say "⏹️  aborted, nothing queued."
      exit 0
    fi
  fi

  if [ ! -s "$actions" ]; then
    say ""
    say "ℹ️  no actions queued. Done."
    exit 0
  fi

  bkroot_home="$BACKUP_ROOT/$TS/home"
  bkroot_repo="$BACKUP_ROOT/$TS/repo"

  say ""
  say "🔁 Backups + applying queued actions…"
  # a_* names: backup_path_into/copy_path set their own src/dest (sh has no
  # local vars), which used to turn every copy here into a copy onto itself.
  while IFS="$TAB" read -r a_src a_dest a_action; do
    case "$a_action" in
      R2H)
        rel="${a_dest#"$HOME"/}"
        backup_path_into "$a_dest" "$bkroot_home/$rel"
        copy_path "$a_src" "$a_dest"
        say "  ➡️  $a_src → $a_dest"
        ;;
      H2R)
        repo_rel="${a_dest#"$REPO_DIR"/}"
        backup_path_into "$a_dest" "$bkroot_repo/$repo_rel"
        copy_path "$a_src" "$a_dest"
        say "  ⬅️  $a_src → $a_dest"
        ;;
      DELHOME)
        rel="${a_src#"$HOME"/}"
        backup_path_into "$a_src" "$bkroot_home/$rel"
        rm -rf "$a_src"
        say "  ❌ deleted $a_src"
        ;;
    esac
  done < "$actions"
  strip_repo_identity
  # git config now includes ~/.config/git/platform; make sure it exists
  if [ -f "$GIT_CFG_DIR/config" ]; then write_git_platform; fi
  write_device_zsh

  say ""
  say "✅ sync complete. Backup root: $BACKUP_ROOT/$TS"
}

# -----------------------------------------------------------------------------
# Git identity (machine-local, never in the repo)
# -----------------------------------------------------------------------------

# The repo's git config must not carry a [user] section. Called after anything
# copies home → repo (deploy fold, sync <), so an identity set with
# `git config --global` can't leak back into the repo.
strip_repo_identity() {
  [ -f "$REPO_GIT_CONFIG" ] || return 0
  git config -f "$REPO_GIT_CONFIG" --get-regexp '^user\.' >/dev/null 2>&1 || return 0
  awk '/^[[:space:]]*\[/ { skip = ($0 ~ /^[[:space:]]*\[user\][[:space:]]*$/) } !skip' \
    "$REPO_GIT_CONFIG" > "$REPO_GIT_CONFIG.tmp" && mv "$REPO_GIT_CONFIG.tmp" "$REPO_GIT_CONFIG"
  say "🪪 stripped [user] from DotFiles/config/git/config (identity stays machine-local:"
  say "   install_copy.sh identity)"
}

identity_show() {
  if [ ! -f "$IDENTITY_FILE" ]; then
    say "   (none yet)"
    return 0
  fi
  say "   default: $(git config -f "$IDENTITY_FILE" user.name) <$(git config -f "$IDENTITY_FILE" user.email)>"
  git config -f "$IDENTITY_FILE" --get-regexp '^includeif\..*\.path$' 2>/dev/null |
  while read -r key path; do
    dir="${key#includeif.gitdir/i:}"; dir="${dir%.path}"
    case "$path" in "~/"*) path="$HOME/${path#"~/"}" ;; esac
    say "   $dir → $(git config -f "$path" user.name) <$(git config -f "$path" user.email)>"
  done
}

# ask_value <prompt> <default> — non-empty answer into REPLY.
ask_value() {
  while :; do
    if [ -n "$2" ]; then ask "$1 [$2]: "; else ask "$1: "; fi
    [ -n "$REPLY" ] || REPLY="$2"
    [ -n "$REPLY" ] && return 0
    say "   a value is required"
  done
}

# ask_email <prompt> <default> — answer containing @ into REPLY.
ask_email() {
  while :; do
    ask_value "$1" "$2"
    case "$REPLY" in *?@?*) return 0 ;; esac
    say "   that doesn't look like an email"
  done
}

cmd_identity() {
  [ $# -eq 0 ] || die "identity takes no options"
  command -v git >/dev/null 2>&1 || die "git not found"

  say "🪪 Git identity for this machine"
  say "   Stored in $IDENTITY_FILE (+ identity.d/), never in the repo."
  identity_show
  if [ -f "$IDENTITY_FILE" ]; then
    ask "Replace it? [y/N]: "
    case "$REPLY" in y|Y) ;; *) say "⏹️  identity unchanged."; return 0 ;; esac
  fi

  cur_name="$(git config -f "$IDENTITY_FILE" user.name 2>/dev/null || true)"
  cur_email="$(git config -f "$IDENTITY_FILE" user.email 2>/dev/null || true)"
  ask_value "Default name" "$cur_name";   name="$REPLY"
  ask_email "Default email" "$cur_email"; email="$REPLY"

  stage="$(mktemp -d "${TMPDIR:-/tmp}/git-identity.XXXXXX")"
  mkdir -p "$stage/identity.d"
  {
    printf '# Machine-local git identity — written by install_copy.sh identity.\n'
    printf '# Not part of the dotfiles repo; included from ~/.config/git/config.\n'
  } > "$stage/identity"
  git config -f "$stage/identity" user.name "$name"
  git config -f "$stage/identity" user.email "$email"

  while :; do
    ask "Add a folder-specific identity (e.g. personal projects)? [y/N]: "
    case "$REPLY" in y|Y) ;; *) break ;; esac
    ask_value "  Folder (repos under it use this identity)" ""; dir="$REPLY"
    case "$dir" in
      /*|"~/"*) ;;
      *) say "   use an absolute path or ~/..."; continue ;;
    esac
    dir="${dir%/}/"
    ask_value "  Name" "$name";  d_name="$REPLY"
    ask_email "  Email" "";       d_email="$REPLY"

    label="$(basename "${dir%/}" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-')"
    n=1; base="$label"
    while [ -e "$stage/identity.d/$label" ]; do n=$((n + 1)); label="$base-$n"; done

    git config -f "$stage/identity.d/$label" user.name "$d_name"
    git config -f "$stage/identity.d/$label" user.email "$d_email"
    git config -f "$stage/identity" "includeIf.gitdir/i:$dir.path" "~/.config/git/identity.d/$label"
    say "   ✅ $dir → $d_name <$d_email>"
  done

  # Back up and replace.
  bkroot_home="$BACKUP_ROOT/$TS/home"
  backup_path_into "$IDENTITY_FILE" "$bkroot_home/.config/git/identity"
  backup_path_into "$IDENTITY_DIR"  "$bkroot_home/.config/git/identity.d"
  mkdir -p "$GIT_CFG_DIR"
  rm -rf "$IDENTITY_DIR"
  mv "$stage/identity.d" "$IDENTITY_DIR"
  mv "$stage/identity" "$IDENTITY_FILE"
  rmdir "$stage"

  say ""
  say "✅ identity saved:"
  identity_show
  if ! git config --global --get-all include.path 2>/dev/null | grep -qx '~/.config/git/identity'; then
    say "ℹ️  ~/.config/git/config doesn't include it yet — run: install_copy.sh deploy"
  fi
}

# -----------------------------------------------------------------------------
# Agent guardrails (Claude Code)
# -----------------------------------------------------------------------------

AGENTS_SRC="$REPO_DIR/DotFiles/config/agents"
AGENTS_HOME="$HOME/.config/agents"

# Claude Code config dirs on this machine: the default and the personal one
# (myclaude → CLAUDE_CONFIG_DIR=~/.config/claude-personal). Only existing dirs.
claude_config_dirs() {
  for d in "$HOME/.claude" "$HOME/.config/claude-personal"; do
    if [ -d "$d" ]; then printf '%s\n' "$d"; fi
  done
  return 0   # set -e: a missing last dir must not fail `dirs="$(claude_config_dirs)"`
}

# Are our guardrails in a Claude config already?
agents_present() {
  claude_config_dirs | while IFS= read -r d; do grep -qs 'agents/guard\.sh' "$d/settings.json" && echo yes; done | grep -q yes
}

# On a device that ran setup, its answers choose the fragment: the toolshelf
# rules (config/agents), the direct ones (setup/agents-direct) or none, with or
# without telemetry and the push guard. What an earlier choice merged and this
# one doesn't want is taken out again; the user's own entries stay.
# Merge DotFiles/config/agents/claude-settings.json into <dir>/settings.json:
# permission lists are unioned, our PreToolUse hook replaces an older copy of
# itself; everything else in the file is kept as is (order preserved).
merge_claude_settings() {
  target="$1"; frag="$2"; label="${3:-claude}"
  dev_mode=""; if device_set_up; then dev_mode="$(device_mode_agents)"; fi
  dev_tel=off; if feature_on observability; then dev_tel=on; fi
  DEV_MODE="$dev_mode" DEV_TEL="$dev_tel" DEV_PUSH="$(device_get agent_push guarded)" \
  DEV_COMPONENTS="$(device_components_dir)" DEV_DIRECT="$SETUP_SRC/agents-direct/claude-settings.json" \
  /usr/bin/python3 - "$target" "$frag" "$label" <<'PY'
import copy, json, os, sys
target, frag, label = sys.argv[1], sys.argv[2], sys.argv[3]
cur = json.load(open(target)) if os.path.exists(target) and os.path.getsize(target) else {}
before = json.dumps(cur, sort_keys=True)
f = json.load(open(frag))
changes = []
mode = os.environ.get("DEV_MODE", "")
if mode:
    shared = f
    direct = json.loads(open(os.environ["DEV_DIRECT"]).read().replace("{components_dir}", os.environ["DEV_COMPONENTS"]))
    f = copy.deepcopy({"toolshelf": shared, "direct": direct}.get(mode, {}))
    def cmds(e): return {h.get("command", "") for h in e.get("hooks", [])}
    def is_tel(e): return any("claude-folder-hook" in c for c in cmds(e))
    if os.environ["DEV_TEL"] == "on" and mode != "none":
        f["env"] = shared["env"]
        for ev, es in shared["hooks"].items():
            have = f.setdefault("hooks", {}).setdefault(ev, [])
            have += [e for e in es if is_tel(e) and e not in have]
    else:
        f.pop("env", None)
        f["hooks"] = {ev: [e for e in es if not is_tel(e)] for ev, es in f.get("hooks", {}).items()}
    if os.environ["DEV_PUSH"] == "free":
        for es in f.get("hooks", {}).values():
            for e in es:
                e["hooks"] = [h for h in e["hooks"] if "claude-push-guard" not in h["command"]]
    # take out what an earlier choice merged
    want_cmds = {c for es in f.get("hooks", {}).values() for e in es for c in cmds(e)}
    known_cmds = {c for x in (shared, direct) for es in x["hooks"].values() for e in es for c in cmds(e)}
    for x in (shared, direct):
        for k, items in x.get("permissions", {}).items():
            have = cur.get("permissions", {}).get(k, [])
            for item in items:
                if item in have and item not in f.get("permissions", {}).get(k, []):
                    have.remove(item); changes.append(f"permissions.{k} - {item}")
    for ev in list(cur.get("hooks", {})):
        for e in list(cur["hooks"][ev]):
            c = cmds(e)
            if c and c <= known_cmds and not c & want_cmds:
                cur["hooks"][ev].remove(e); changes.append(f"hooks.{ev} - {', '.join(sorted(c))}")
        if not cur["hooks"][ev]: del cur["hooks"][ev]
    for k, v in shared.get("env", {}).items():
        if k not in f.get("env", {}) and cur.get("env", {}).get(k) == v.replace("{agent_config}", label):
            del cur["env"][k]; changes.append(f"env.{k} -")
    if "statusLine" not in f and cur.get("statusLine") == shared.get("statusLine"):
        del cur["statusLine"]; changes.append("statusLine -")
perm = cur.setdefault("permissions", {})
for k, items in f.get("permissions", {}).items():
    lst = perm.setdefault(k, [])
    for item in items:
        if item not in lst:
            lst.append(item)
            changes.append(f"permissions.{k} + {item}")
# Entries we once added and no longer want ("retired" in the fragment): the
# merge only ever adds, so these are removed explicitly. Others' entries stay.
for k, items in f.get("retired", {}).get("permissions", {}).items():
    lst = perm.get(k, [])
    for item in items:
        while item in lst:
            lst.remove(item)
            changes.append(f"permissions.{k} - {item}  (retired)")
hooks = cur.setdefault("hooks", {})
for event, entries in f.get("hooks", {}).items():
    for e in entries:
        ours = {h["command"] for h in e.get("hooks", [])}
        # the sound hooks use macOS's afplay and system sounds
        if sys.platform != "darwin" and any("afplay" in c for c in ours):
            continue
        lst = hooks.setdefault(event, [])
        kept = [x for x in lst if not ({h.get("command") for h in x.get("hooks", [])} & ours)]
        if len(kept) == len(lst):
            changes.append(f"hooks.{event} + {e.get('matcher', '*')}: {', '.join(sorted(ours))}")
        lst[:] = kept + [e]
# env: ours win for our keys; others are kept. "{agent_config}" becomes this
# config's label (claude / myclaude), e.g. in OTEL_RESOURCE_ATTRIBUTES.
env = cur.setdefault("env", {})
for k, v in f.get("env", {}).items():
    v = str(v).replace("{agent_config}", label)
    if env.get(k) != v:
        changes.append(f"env.{k} = {v}" + (f"  (was {env[k]})" if k in env else ""))
        env[k] = v
# statusLine: ours replaces whatever was there (one status line per config).
if "statusLine" in f and cur.get("statusLine") != f["statusLine"]:
    was = cur.get("statusLine", {}).get("command") if isinstance(cur.get("statusLine"), dict) else None
    changes.append(f"statusLine = {f['statusLine'].get('command')}" + (f"  (was {was})" if was else ""))
    cur["statusLine"] = f["statusLine"]
if mode:
    for k in ("permissions", "hooks", "env"):
        if isinstance(cur.get(k), dict):
            cur[k] = {a: b for a, b in cur[k].items() if b not in ([], {})}
            if not cur[k]: del cur[k]
if json.dumps(cur, sort_keys=True) != before:
    with open(target, "w") as fh:
        json.dump(cur, fh, indent=2)
        fh.write("\n")
for c in changes:
    print(f"      {c}")
if not changes:
    print("      (already up to date)")
PY
}

# Grok, Antigravity and Codex (agents=direct only: the toolshelf rules need its
# server). Each gets a hook that runs agent-guard.pl before every tool call, and
# the rules (Codex: its AGENTS.md, copied in cmd_agents). The hooks.json of
# Antigravity and Codex may hold the user's own hooks: only our entry is touched.
# Another agents choice takes them out.
other_clis() {
  if [ -d "$HOME/.grok" ]; then echo grok; fi
  if [ -d "$HOME/.gemini/config" ] || [ -d "$HOME/.gemini/antigravity-cli" ] || [ -x "$HOME/.local/bin/agy" ]; then echo antigravity; fi
  if [ -d "${CODEX_HOME:-$HOME/.codex}" ]; then echo codex; fi
  return 0
}
other_clis_present() { grep -qs dotfiles-guard "$HOME/.gemini/config/hooks.json" || [ -f "$HOME/.grok/hooks/dotfiles-guard.json" ] || codex_guarded; }
codex_guarded() { grep -qs 'agent-guard\.pl codex' "${CODEX_HOME:-$HOME/.codex}/hooks.json"; }

other_clis_guard() {
  bk="$1"; oc_mode=none; if device_set_up; then oc_mode="$(device_mode_agents)"; fi
  if [ "$oc_mode" != direct ] && ! other_clis_present; then return 0; fi
  other_clis | while IFS= read -r c; do
    case "$c" in
      grok) say "   $HOME/.grok (Grok)"; h="$HOME/.grok/hooks/dotfiles-guard.json"; r="$HOME/.grok/rules/dotfiles.md" ;;
      codex)
        if [ "$oc_mode" != direct ] && ! codex_guarded; then continue; fi
        h="${CODEX_HOME:-$HOME/.codex}/hooks.json"; r=""; say "   $h (Codex guard)" ;;
      *)    say "   $HOME/.gemini (Antigravity)"; h="$HOME/.gemini/config/hooks.json"; r="$HOME/.gemini/config/rules/dotfiles.md" ;;
    esac
    if [ -f "$h" ]; then backup_path_into "$h" "$bk/${h#"$HOME"/}"; fi
    if ! /usr/bin/python3 - "$c" "$oc_mode" "$h" "$r" "$AGENTS_HOME/AGENTS.md" <<'PY'
import json, os, shutil, subprocess, sys, threading
cli, mode, hooks, rules, src = sys.argv[1:]
guard = "$HOME/.config/agents/agent-guard.pl"
def read(p):
    return open(p).read() if os.path.exists(p) else ""
def write(p, text):
    if read(p) == text:
        return False
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f:
        f.write(text)
    return True
def codex_trusted():
    """Does Codex say our hook is trusted? None if it can't be asked."""
    codex = shutil.which("codex") or os.path.expanduser("~/.local/bin/codex")
    ask = [{"id": 1, "method": "initialize", "params": {"clientInfo": {"name": "dotfiles", "version": "1"}}},
           {"method": "initialized"}, {"id": 2, "method": "hooks/list", "params": {"cwds": ["/"]}}]
    found = None
    try:
        p = subprocess.Popen([codex, "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, universal_newlines=True)
        stop = threading.Timer(10, p.kill)
        stop.start()
        try:
            p.stdin.write("".join(json.dumps(m) + "\n" for m in ask))
            p.stdin.flush()
            for line in p.stdout:
                m = json.loads(line)
                if m.get("id") == 2:
                    found = [h for d in m["result"]["data"] for h in d["hooks"] if "agent-guard.pl codex" in (h.get("command") or "")]
                    break
        finally:
            stop.cancel()
            p.kill()
            p.wait()
        return None if found is None else bool(found) and all(h["enabled"] and h["trustStatus"] in ("trusted", "managed") for h in found)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None
cur = {}
if cli != "grok" and read(hooks).strip():
    try:
        cur = json.loads(read(hooks))
        assert isinstance(cur, dict)
        if cli == "codex":
            assert isinstance(cur.setdefault("hooks", {}), dict)
            assert isinstance(cur["hooks"].setdefault("PreToolUse", []), list)
    except (ValueError, AssertionError):
        print(f"    ⚠️  NOT GUARDED: {hooks} isn't valid JSON. Fix it, then: install_copy.sh agents")
        sys.exit(1)
# a hook that can't start would let the tool run: say deny instead
deny = '{"decision":"deny","reason":"the agent guard could not run"}'
if cli == "codex":
    # Replaced in place: Codex remembers its trust by position and content.
    ours = {"hooks": [{"type": "command", "command": f"{guard} codex || echo '{deny.replace('deny', 'block')}'", "timeout": 15}]}
    groups = cur.setdefault("hooks", {}).setdefault("PreToolUse", [])
    at = [i for i, g in enumerate(groups) if "agent-guard.pl codex" in json.dumps(g)]
    if mode == "direct":
        if at:
            groups[at[0]] = ours
        else:
            groups.append(ours)
        a = write(hooks, json.dumps(cur, indent=2) + "\n")
        print(f"    guard before every tool call: {'set' if a else 'up to date'}")
        t = codex_trusted()
        if t:
            print("    trusted in Codex: the guard is on")
        else:
            print("    ⚠️  " + ("The guard is OFF until you trust it" if t is False else "Couldn't ask Codex if you trust the guard; if you don't, it is OFF")
                  + ": open codex, type /hooks and trust it.\n       Until then Codex skips it, without a warning in codex exec.")
        sys.exit(0)
    for i in reversed(at):
        del groups[i]
    if not groups:
        del cur["hooks"]["PreToolUse"]
    if not cur["hooks"]:
        del cur["hooks"]
elif mode == "direct":
    if cli == "grok":
        cur = {"hooks": {"PreToolUse": [{"hooks": [
            {"type": "command", "command": f"{guard} grok", "timeout": 10, "failClosed": True}]}]}}
        head = ""
    else:
        cur["dotfiles-guard"] = {"PreToolUse": [{"matcher": "*", "hooks": [
            {"type": "command", "command": f"{guard} antigravity || echo '{deny}'", "timeout": 15}]}]}
        head = "---\ntrigger: always_on\n---\n\n"
    a = write(hooks, json.dumps(cur, indent=2) + "\n")
    b = write(rules, head + read(src))
    print(f"    guard before every tool call: {'set' if a else 'up to date'}; agent rules: {'copied' if b else 'up to date'}")
if mode != "direct":
    cur.pop("dotfiles-guard", None)
    if cur:
        write(hooks, json.dumps(cur, indent=2) + "\n")
    elif os.path.exists(hooks):
        os.remove(hooks)
    if rules and os.path.exists(rules):
        os.remove(rules)
    print("    guard and rules taken out" if rules else "    guard taken out")
PY
    then :; fi
  done
  return 0
}

cmd_agents() {
  [ $# -eq 0 ] || die "agents takes no options"
  if [ "$DOT_OS" = macos ]; then
    [ -x /usr/bin/python3 ] || die "agents needs /usr/bin/python3 (Xcode Command Line Tools)"
  else
    [ -x /usr/bin/python3 ] || die "agents needs /usr/bin/python3 (sudo apt install python3)"
  fi
  [ -f "$AGENTS_SRC/claude-settings.json" ] || die "missing $AGENTS_SRC/claude-settings.json"
  mode="$(device_mode_agents)"
  if [ "$mode" = none ]; then :
  elif [ ! -x "$AGENTS_HOME/guard.sh" ] || [ ! -f "$AGENTS_HOME/blocklist.txt" ] || [ ! -f "$AGENTS_HOME/host-rules.txt" ]; then
    say "⚠️  $AGENTS_HOME/guard.sh, blocklist.txt or host-rules.txt not deployed yet; run: install_copy.sh deploy"
    say "   (the hook fails closed and would block every Bash command until then)"
    return 1
  fi

  dirs="$(claude_config_dirs)"
  if [ -z "$dirs$(other_clis)" ]; then say "ℹ️  no agent configs found (~/.claude, ~/.config/claude-personal, ~/.grok, ~/.gemini, ~/.codex)"; return 0; fi

  say "🛡️  Agent guardrails"
  bkroot_home="$BACKUP_ROOT/$TS/home"
  printf '%s\n' "$dirs" | while IFS= read -r d; do
    [ -n "$d" ] || continue
    rel="${d#"$HOME"/}"
    say "   $d"
    backup_path_into "$d/settings.json" "$bkroot_home/$rel/settings.json"
    backup_path_into "$d/CLAUDE.md" "$bkroot_home/$rel/CLAUDE.md"

    say "    settings.json:"
    # Label for telemetry: which config a session ran under (never mix them)
    case "$d" in
      "$HOME/.claude") label=claude ;;
      */claude-personal) label=myclaude ;;
      *) label=$(basename "$d") ;;
    esac
    merge_claude_settings "$d/settings.json" "$AGENTS_SRC/claude-settings.json" "$label"

    import_line='@~/.config/agents/AGENTS.md'
    if [ "$mode" = none ]; then
      if [ -f "$d/CLAUDE.md" ] && grep -qxF "$import_line" "$d/CLAUDE.md"; then
        grep -vxF -e "$import_line" -e '# Agent rules (dotfiles: DotFiles/config/agents/AGENTS.md)' "$d/CLAUDE.md" > "$d/CLAUDE.md.tmp" || true
        mv "$d/CLAUDE.md.tmp" "$d/CLAUDE.md"
        say "    CLAUDE.md: - $import_line"
      fi
    elif [ -f "$d/CLAUDE.md" ] && grep -qxF "$import_line" "$d/CLAUDE.md"; then
      say "    CLAUDE.md: imports AGENTS.md (already)"
    else
      {
        [ -s "$d/CLAUDE.md" ] && printf '\n'
        printf '# Agent rules (dotfiles: DotFiles/config/agents/AGENTS.md)\n%s\n' "$import_line"
      } >> "$d/CLAUDE.md"
      say "    CLAUDE.md: + $import_line"
    fi
  done

  # Codex (the CLI and Codex in the ChatGPT app): it reads ~/.codex/AGENTS.md
  # and has no import, so it gets a copy of the same file.
  codex_home="${CODEX_HOME:-$HOME/.codex}"
  if [ -d "$codex_home" ] && [ "$mode" != none ]; then
    say "   $codex_home (Codex / ChatGPT)"
    if [ -f "$codex_home/AGENTS.md" ] && cmp -s "$AGENTS_HOME/AGENTS.md" "$codex_home/AGENTS.md"; then
      say "    AGENTS.md: up to date"
    else
      backup_path_into "$codex_home/AGENTS.md" "$bkroot_home/${codex_home#"$HOME"/}/AGENTS.md"
      cp "$AGENTS_HOME/AGENTS.md" "$codex_home/AGENTS.md"
      say "    AGENTS.md: copied from $AGENTS_HOME/AGENTS.md"
    fi
  fi
  other_clis_guard "$bkroot_home"
  mc_hooks_offer "$bkroot_home"
  acn_rules_offer "$bkroot_home"
  say "✅ done. Backups (if anything existed): $bkroot_home"
  say "   Restart Claude Code and other agent sessions (ChatGPT for Codex) to pick up the changes."
}

# -----------------------------------------------------------------------------
# Mission Control hooks (optional, personal devices only)
# -----------------------------------------------------------------------------
# Mission Control shows the Claude sessions you start yourself through six
# hooks (SessionStart, UserPromptSubmit, Notification, PermissionRequest, Stop,
# SessionEnd) that run `<node> <mc>/apps/cli/src/main.ts observe`. They only
# talk to 127.0.0.1 and send no prompts, answers or file contents. The work is
# done by Mission Control's own scripts/claude-hooks.sh (install | remove |
# status; exit 3 = not ready on this device, nothing changed); this part finds
# the folder and Node, asks, and backs up.
MC_HOOK_RE='apps/cli/src/main\.ts.? observe|/mc.? observe --guild'   # same commands its script calls "ours"
MC_TTY="${MC_TTY:-/dev/tty}"   # where the yes/no answer is read from (tests: a file)

mc_find_dir() {   # prints the Mission Control folder, or nothing
  for d in "${MC_DIR:-}" "$HOME/Projects/mission-control" "$HOME/Projects/Personal/AIMissionControl/mission-control"; do
    if [ -n "$d" ] && [ -f "$d/scripts/claude-hooks.sh" ]; then printf '%s\n' "$d"; return 0; fi
  done
  return 0
}

# Mission Control needs Node 26.7+. If MC_NODE isn't set, use the newest
# approved one from the components manifest (its script falls back to PATH).
mc_find_node() {
  if [ -n "${MC_NODE:-}" ]; then printf '%s\n' "$MC_NODE"; return 0; fi
  manifest="${COMPONENTS_MANIFEST:-$HOME/.config/components/components.conf}"
  [ -f "$manifest" ] || return 0
  awk '$1 == "node" && $2 ~ /^[0-9]/ { print $2 }' "$manifest" | sort -t. -k1,1nr -k2,2nr -k3,3nr |
  while IFS= read -r v; do
    major=${v%%.*}; rest=${v#*.}; minor=${rest%%.*}
    if [ "$major" -gt 26 ] || { [ "$major" -eq 26 ] && [ "$minor" -ge 7 ]; }; then
      n="${COMPONENTS:-$HOME/Components}/Node/$v/bin/node"
      if [ -x "$n" ]; then printf '%s\n' "$n"; break; fi
    fi
  done
  return 0
}

mc_hooks_count() {   # SETTINGS-FILE → number of Mission Control hook commands in it
  if [ -s "$1" ]; then
    jq --arg re "$MC_HOOK_RE" '[.hooks[]?[]?.hooks[]? | select((.command // "") | tostring | test($re))] | length' "$1" 2>/dev/null || echo 0
  else echo 0; fi
}

# Run Mission Control's script for every Claude config dir.
# $1 = install | remove, $2 = backup root. Stops at "not ready" (exit 3).
mc_hooks_run() {
  action="$1"; bk="$2"; mc_dir="$(mc_find_dir)"; node="$(mc_find_node)"
  for d in $(claude_config_dirs); do
    backup_path_into "$d/settings.json" "$bk/${d#"$HOME"/}/settings.json"
    # Its messages are indented under ours; its exit code is lost in the pipe,
    # so success is judged by whether the hooks are in the file afterwards.
    CLAUDE_CONFIG_DIR="$d" ${node:+MC_NODE="$node"} sh "$mc_dir/scripts/claude-hooks.sh" "$action" 2>&1 | sed 's/^/    /'
    if [ "$action" = install ] && [ "$(mc_hooks_count "$d/settings.json")" -eq 0 ]; then
      say "    ⚠️  not added: Mission Control isn't ready here yet (see above). Fix that, then: install_copy.sh mission-control"
      return 0
    fi
  done
  return 0
}

# Called by `agents`. Refreshes the hooks where they are already set up (the
# answer was yes before; paths may have moved); otherwise asks, default no.
mc_hooks_offer() {
  bk="$1"; mc_dir="$(mc_find_dir)"
  [ -n "$mc_dir" ] || return 0
  if ! command -v jq >/dev/null 2>&1; then
    say "   Mission Control found ($mc_dir), but jq is missing: hooks skipped"; return 0
  fi
  have=0
  for d in $(claude_config_dirs); do
    if [ "$(mc_hooks_count "$d/settings.json")" -gt 0 ]; then have=1; fi
  done
  say "   Mission Control ($mc_dir)"
  if [ "$have" -eq 1 ]; then
    say "    hooks already set up: refreshing paths"
    mc_hooks_run install "$bk"; return 0
  fi
  if [ ! -t 0 ] && [ ! -r "$MC_TTY" ]; then
    say "    hooks not set up; to add them: install_copy.sh mission-control"; return 0
  fi
  printf '%s' "    Will this device run Mission Control? Never on a work device. [y/N] "
  ans=""; IFS= read -r ans < "$MC_TTY" || ans=""
  case "$ans" in
    y|Y|yes|YES) mc_hooks_run install "$bk" ;;
    *) say "    skipped (later: install_copy.sh mission-control)" ;;
  esac
  return 0
}

# -----------------------------------------------------------------------------
# AIOrca / ACN deny rules (optional). ACN has no hooks: it only needs Claude
# Code to never read or edit its keys, tokens and state under ~/.acn. The rules
# come from AIOrca's own skills/settings-snippet.json (no copy here), merged
# like ours: added to permissions.deny, everything else kept.
# -----------------------------------------------------------------------------
acn_find_snippet() {
  for d in "${AIORCA_DIR:-}" "$HOME/Projects/Personal/AIOrca" "$HOME/Projects/AIOrca"; do
    if [ -n "$d" ] && [ -f "$d/skills/settings-snippet.json" ]; then
      printf '%s\n' "$d/skills/settings-snippet.json"; return 0
    fi
  done
  return 0
}

acn_rules_missing() {   # SETTINGS-FILE SNIPPET → how many of its deny rules are missing
  if [ ! -s "$1" ]; then jq '.permissions.deny | length' "$2"; return 0; fi
  jq --slurpfile s "$2" '[$s[0].permissions.deny[] as $d | select(((.permissions.deny // []) | index($d)) == null)] | length' "$1"
}

acn_rules_apply() {   # BACKUP-ROOT SNIPPET
  for d in $(claude_config_dirs); do
    backup_path_into "$d/settings.json" "$1/${d#"$HOME"/}/settings.json"
    say "    $d/settings.json:"
    merge_claude_settings "$d/settings.json" "$2" "$(basename "$d")" | grep -c 'permissions.deny +' |
      sed 's/^/      ACN deny rules added: /'
  done
  return 0
}

# Called by `agents`: when AIOrca is cloned, refresh if its rules are already
# in place, else ask (default no).
acn_rules_offer() {
  bk="$1"; snip="$(acn_find_snippet)"
  [ -n "$snip" ] || return 0
  command -v jq >/dev/null 2>&1 || { say "   AIOrca found, but jq is missing: ACN rules skipped"; return 0; }
  say "   AIOrca / ACN (${snip%/skills/settings-snippet.json})"
  have=0
  for d in $(claude_config_dirs); do
    if [ "$(acn_rules_missing "$d/settings.json" "$snip")" -eq 0 ]; then have=1; fi
  done
  if [ "$have" -eq 1 ]; then
    say "    deny rules already set up: adding any new ones"
    acn_rules_apply "$bk" "$snip"; return 0
  fi
  printf '%s' "    Will this device run AIOrca / ACN? Adds deny rules for ~/.acn. [y/N] "
  ans=""; IFS= read -r ans < "$MC_TTY" || ans=""
  case "$ans" in
    y|Y|yes|YES) acn_rules_apply "$bk" "$snip" ;;
    *) say "    skipped (later: install_copy.sh aiorca)" ;;
  esac
  return 0
}

# install_copy.sh aiorca
cmd_aiorca() {
  case "${1:-}" in
    --dir) [ $# -ge 2 ] || die "--dir needs a folder"; AIORCA_DIR=$2 ;;
    "") ;;
    *) die "aiorca takes only --dir <folder>" ;;
  esac
  command -v jq >/dev/null 2>&1 || die "aiorca needs jq"
  snip="$(acn_find_snippet)"
  [ -n "$snip" ] || die "AIOrca not found (set AIORCA_DIR, or clone it to ~/Projects/Personal/AIOrca)"
  bk="$BACKUP_ROOT/$TS/home"
  say "🔒 AIOrca / ACN deny rules ($snip)"
  acn_rules_apply "$bk" "$snip"
  say "✅ done. Backups: $bk. Restart Claude Code sessions to pick them up."
  return 0
}

# install_copy.sh mission-control [--remove]
cmd_mission_control() {
  bk="$BACKUP_ROOT/$TS/home"
  command -v jq >/dev/null 2>&1 || die "mission-control needs jq"
  if [ "${1:-}" = --dir ]; then
    [ $# -ge 2 ] || die "--dir needs a folder"; MC_DIR=$2; shift 2
  fi
  case "${1:-}" in
    --remove)
      say "🧹 Removing Mission Control hooks (everything else stays)"
      if [ -n "$(mc_find_dir)" ]; then
        mc_hooks_run remove "$bk"; say "✅ done. Backups: $bk"; return 0
      fi
      # The clone is already gone: remove them without its script
      for d in $(claude_config_dirs); do
        f="$d/settings.json"; n="$(mc_hooks_count "$f")"
        if [ "$n" -eq 0 ]; then say "   $f: none"; continue; fi
        backup_path_into "$f" "$bk/${d#"$HOME"/}/settings.json"
        tmp="$(mktemp "$f.XXXXXX")"
        jq --arg re "$MC_HOOK_RE" '
          def ours: (.command // "") | tostring | test($re);
          .hooks = ((.hooks // {})
            | map_values(map(.hooks |= map(select(ours | not))) | map(select(.hooks | length > 0)))
            | with_entries(select(.value | length > 0)))' "$f" > "$tmp"
        cat "$tmp" > "$f"; rm -f "$tmp"
        say "   $f: removed $n"
      done
      say "✅ done. Backups: $bk" ;;
    "")
      mc_dir="$(mc_find_dir)"
      [ -n "$mc_dir" ] || die "Mission Control not found (set MC_DIR, or clone it to ~/Projects/mission-control and start it once)"
      say "🛰️  Mission Control hooks ($mc_dir)"
      printf '%s' "   Will this device run Mission Control? Never on a work device. [y/N] "
      ans=""; IFS= read -r ans < "$MC_TTY" || ans=""
      case "$ans" in
        y|Y|yes|YES) mc_hooks_run install "$bk"; say "✅ done. Backups: $bk"
                     say "   Check: with the hub running, start a new Claude session; it appears on the Sessions page." ;;
        *) say "   nothing changed" ;;
      esac ;;
    *) die "mission-control takes only [--dir <folder>] [--remove]" ;;
  esac
  return 0
}

# -----------------------------------------------------------------------------
# Backup
# -----------------------------------------------------------------------------

backup_list() {
  ls -1 "$BACKUP_ROOT" 2>/dev/null || say "(no backups)"
}

backup_show() {
  ts="${1:-}"
  if [ -z "$ts" ]; then
    ts="$(ls -1 "$BACKUP_ROOT" 2>/dev/null | sort | tail -n1)"
    [ -n "$ts" ] || die "No backups found in $BACKUP_ROOT"
  fi
  root="$BACKUP_ROOT/$ts"
  [ -d "$root" ] || die "Backup not found: $ts"

  say "📦 Backup $ts  ($root)"
  for sect in home repo manual; do
    sect_dir="$root/$sect"
    [ -d "$sect_dir" ] || continue
    say "   $sect/"
    find "$sect_dir" -mindepth 1 -maxdepth 1 -print | sort | while read -r child; do
      cname="$(basename "$child")"
      if [ -d "$child" ] && [ "$cname" = ".config" ]; then
        find "$child" -mindepth 1 -maxdepth 1 -print | sort | while read -r sub; do
          sname="$(basename "$sub")"
          if [ -d "$sub" ]; then
            count="$(find "$sub" -type f | wc -l | tr -d ' ')"
            say "     .config/$sname/    ($count files)"
          else
            say "     .config/$sname"
          fi
        done
      elif [ -d "$child" ]; then
        count="$(find "$child" -type f | wc -l | tr -d ' ')"
        say "     $cname/    ($count files)"
      else
        say "     $cname"
      fi
    done
  done
}

backup_create() {
  bkroot="$BACKUP_ROOT/$TS/manual"
  deploy_pairs | while IFS="$TAB" read -r src dest mode; do
    backup_pair_into "$bkroot" "$src" "$dest" "$mode"
  done
  if [ -d "$bkroot" ]; then
    write_skip_summary "manual"
    say "✅ backup saved: $bkroot"
  else
    say "ℹ️  nothing to back up — none of the managed home paths exist yet."
  fi
}

backup_restore() {
  ts="${1:-}"
  if [ -z "$ts" ]; then
    ts="$(ls -1 "$BACKUP_ROOT" 2>/dev/null | sort | tail -n1)"
    [ -n "$ts" ] || die "No backups found in $BACKUP_ROOT"
  fi
  if   [ -d "$BACKUP_ROOT/$ts/home" ];   then src_root="$BACKUP_ROOT/$ts/home"
  elif [ -d "$BACKUP_ROOT/$ts/manual" ]; then src_root="$BACKUP_ROOT/$ts/manual"
  else die "No restorable contents under Backup/$ts (need home/ or manual/)"
  fi

  say "🧩 Restoring \$HOME from $ts ($src_root)"
  find "$src_root" -type f -print | while read -r f; do
    rel="${f#"$src_root"/}"
    dest="$HOME/$rel"
    mkdir -p "$(dirname "$dest")"
    cp -f "$f" "$dest"
    say "  ⬅️  $dest"
  done
  say "✅ restore complete."
}

cmd_backup() {
  sub="${1:-}"
  shift 2>/dev/null || true
  case "$sub" in
    list)    backup_list ;;
    show)    backup_show "$@" ;;
    create)  backup_create ;;
    restore) backup_restore "$@" ;;
    *) die "Usage: install_copy.sh backup {list|show [ts]|create|restore [ts]}" ;;
  esac
}

# -----------------------------------------------------------------------------
# Dispatch
# -----------------------------------------------------------------------------

verb="${1:-}"
shift 2>/dev/null || true
case "$verb" in
  ''|help|-h|--help) ;;
  *) platform_guard "$verb" ;;
esac
case "$verb" in
  setup)  cmd_setup "$@" ;;
  deploy) cmd_deploy "$@" ;;
  sync)   cmd_sync "$@" ;;
  backup) cmd_backup "$@" ;;
  identity) cmd_identity "$@" ;;
  agents)   cmd_agents "$@" ;;
  mission-control) cmd_mission_control "$@" ;;
  aiorca) cmd_aiorca "$@" ;;
  ''|help|-h|--help) usage ;;
  *) printf '%s\n' "Unknown verb: $verb" >&2; usage; exit 1 ;;
esac
