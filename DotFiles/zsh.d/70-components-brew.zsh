# 70) components_brew: components that are links to Homebrew's builds
#
# Some component versions are links into Homebrew's Cellar instead of
# downloads (CocoaPods, Neovim: ~/Components/<Dir>/<ver> -> .../Cellar/<formula>/<ver>).
# `brew upgrade` would replace that folder and break the link, so each one is
# pinned, and updates (security fixes too) happen only when you choose. This
# lists them and what to do: broken links, missing pins, newer versions (with
# the unpin → upgrade → link → manifest → deploy → pin steps), versions the
# manifest doesn't list. Read-only: it prints commands, never runs them.
#
#   components_brew            # uses Homebrew's last formula data (no network)
#   components_brew --update   # brew update first, so "newer" is current

# Formulae a linked one runs on, which must stay pinned too.
typeset -gA COMPONENTS_BREW_EXTRA_PINS=(cocoapods ruby)

components_brew() {
  emulate -L zsh
  setopt extendedglob
  local update=0 a
  for a in "$@"; do
    case $a in
      --update) update=1 ;;
      # '--help' quoted: the user's global alias for --help expands even in a case pattern
      -h|'--help') echo "usage: components_brew [--update]   (read-only: links to Homebrew, pins, newer versions)"; return 0 ;;
      *) echo "usage: components_brew [--update]" >&2; return 2 ;;
    esac
  done
  local root=${COMPONENTS:-$HOME/Components}
  local manifest=${COMPONENTS_MANIFEST:-$HOME/.config/components/components.conf}
  local brew_bin=${COMPONENTS_BREW:-brew}
  command -v "$brew_bin" >/dev/null 2>&1 || { echo "components_brew: brew not found" >&2; return 1; }
  if (( update )); then
    echo "Updating Homebrew's formula data…"
    "$brew_bin" update --quiet || echo "  brew update failed: newer versions may be missing below"
  fi

  # Dir (as in @tool dir=) -> tool name, from the manifest.
  local -A tool_of
  local line w
  while IFS= read -r line; do
    [[ $line == @tool\ * ]] || continue
    local -a f=(${=line})
    for w in $f; do [[ $w == dir=* ]] && tool_of[${w#dir=}]=${f[2]}; done
  done < "$manifest"

  local -a pinned
  pinned=(${(f)"$("$brew_bin" list --pinned 2>/dev/null)"})
  # formula -> newest version Homebrew knows (only formulae with a newer one)
  local -A newest
  local name cur
  while IFS=$'\t' read -r name cur; do
    [[ -n $name ]] && newest[$name]=$cur
  done < <(HOMEBREW_NO_AUTO_UPDATE=1 "$brew_bin" outdated --json=v2 --formula 2>/dev/null \
             | jq -r '.formulae[]? | "\(.name)\t\(.current_version)"' 2>/dev/null)

  local link target dir ver formula cver tool listed state n=0 issues=0
  local -a todo seen_formulae
  printf '%-10s %-9s %-10s %-11s %-7s %-10s %s\n' COMPONENT VERSION FORMULA LINKED PINNED NEWEST STATE
  for link in $root/*/*(N@); do
    target=$(readlink "$link")
    [[ $target == */Cellar/*/* ]] || continue
    (( n++ ))
    dir=${link:h:t}; ver=${link:t}
    formula=${${target%/*}:t}; cver=${target:t}
    tool=${tool_of[$dir]:-?}
    seen_formulae+=($formula)
    listed=0
    [[ $tool != '?' ]] && grep -qE "^${tool}[[:space:]]+${ver}([[:space:]]|$)" "$manifest" && listed=1
    local pin=no; (( ${pinned[(Ie)$formula]} )) && pin=yes
    local new=${newest[$formula]:--}
    state=ok
    if [[ ! -d $target ]]; then
      state=BROKEN; (( issues++ ))
      local inst=$("$brew_bin" list --versions "$formula" 2>/dev/null | awk '{print $NF}')
      todo+=("$dir $ver: the link points to $target, which is gone (an upgrade or cleanup removed it). Installed now: ${inst:-nothing}.
     ln -s ${target%/*}/${inst:-<version>} $root/$dir/${${inst:-<version>}%_*}
     repo components.conf: '$tool ${${inst:-<version>}%_*}' (drop '$tool $ver'), then install_copy.sh deploy
     rm $root/$dir/$ver
     brew pin $formula")
    elif [[ $new != - ]]; then
      state=NEWER; (( issues++ ))
      local nv=${new%_*}
      todo+=("$dir $ver: Homebrew has $new (linked: $cver). To update:
     brew unpin $formula && brew upgrade $formula
     ln -s ${target%/*}/$new $root/$dir/$nv
     repo components.conf: '$tool $nv' (drop '$tool $ver'), then install_copy.sh deploy
     rm $root/$dir/$ver     # its folder is gone after the upgrade
     brew pin $formula")
    fi
    if [[ $pin == no && $state != BROKEN ]]; then
      [[ $state == ok ]] && state=UNPINNED
      (( issues++ ))
      todo+=("$dir $ver: not pinned, so the next brew upgrade breaks the link.
     brew pin $formula")
    fi
    if (( ! listed )); then
      (( issues++ ))
      todo+=("$dir $ver: not in the manifest, so agents and use_${tool//-/_} can't use it. Add '$tool $ver' to the repo's components.conf and deploy, or remove the link.")
    fi
    printf '%-10s %-9s %-10s %-11s %-7s %-10s %s\n' "${tool}" "$ver" "$formula" "$cver" "$pin" "$new" "$state"
  done
  local dep owner
  for owner dep in ${(kv)COMPONENTS_BREW_EXTRA_PINS}; do
    (( ${seen_formulae[(Ie)$owner]} )) || continue
    local dpin=no; (( ${pinned[(Ie)$dep]} )) && dpin=yes
    printf '%-10s %-9s %-10s %-11s %-7s %-10s %s\n' "($owner)" "runs on" "$dep" "$("$brew_bin" list --versions "$dep" 2>/dev/null | awk '{print $NF}')" "$dpin" "${newest[$dep]:--}" "$([[ $dpin == yes ]] && echo ok || echo UNPINNED)"
    if [[ $dpin == no ]]; then
      (( issues++ ))
      todo+=("$dep (what $owner runs on): not pinned, so an upgrade could break $owner.
     brew pin $dep")
    fi
  done
  (( n )) || { echo "  (no component links to Homebrew)"; return 0; }
  echo
  if (( issues == 0 )); then
    echo "All $n linked: pinned, current, listed."
    (( update )) || echo "(Newer versions come from Homebrew's last update: components_brew --update to check now.)"
    return 0
  fi
  echo "To do:"
  local i=1 t
  for t in $todo; do echo "  $i. $t"; (( i++ )); done
  echo "Then: components_check.  After an update, check the tool still works for the projects that use it."
  return 0
}
