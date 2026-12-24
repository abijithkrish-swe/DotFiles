#!/usr/bin/env zsh -f
# components_brew: components linked to Homebrew's builds, with a fake brew,
# a fake Cellar and a fake manifest (no real Homebrew or ~/Components touched).
# Run: zsh -f tests/components/brew-test.zsh
emulate -L zsh
setopt extendedglob
here=${0:A:h}
# The user's shell has global aliases like this one, which expand even inside a
# case pattern: the module must still parse (an unquoted --help) broke login shells).
alias -g -- --help='--help 2>&1 | cat'
source $here/../../DotFiles/zsh.d/70-components-brew.zsh || { echo "FAIL: module doesn't parse with a global --help alias"; exit 1; }
unalias -- --help

T=$(mktemp -d "${TMPDIR:-/tmp}/cbrew.XXXXXX")
trap 'rm -rf $T' EXIT
C=$T/Cellar; R=$T/Components
mkdir -p $C/neovim/0.12.0 $C/cocoapods/1.16.2_2 $C/ruby/3.4.1 $C/fd/9.0.0 $R/Neovim $R/CocoaPods $R/Fd $R/Gone $R/Real/1.0
ln -s $C/neovim/0.12.0 $R/Neovim/0.12.0
ln -s $C/cocoapods/1.16.2_2 $R/CocoaPods/1.16.2
ln -s $C/fd/9.0.0 $R/Fd/9.0.0
ln -s $C/gonetool/2.0 $R/Gone/2.0          # its Cellar folder is gone
cat > $T/components.conf <<'EOF'
@tool neovim    dir=Neovim    check=nvim
@tool cocoapods dir=CocoaPods check=pod
@tool gone      dir=Gone      check=gone
@tool real      dir=Real      check=real
neovim    0.12.0  default
cocoapods 1.16.2  default
gone      2.0
real      1.0
EOF
# fake brew: neovim pinned and newer upstream; cocoapods pinned; ruby not; fd not in the manifest
cat > $T/brew <<'EOF'
#!/bin/sh
case "$1 $2" in
  "list --pinned") printf 'neovim\ncocoapods\nfd\n' ;;
  "list --versions") case "$3" in gonetool) echo "gonetool 2.1" ;; ruby) echo "ruby 3.4.1" ;; esac ;;
  "outdated --json=v2") echo '{"formulae":[{"name":"neovim","current_version":"0.12.1"},{"name":"ruby","current_version":"3.4.2"}],"casks":[]}' ;;
  "update --quiet") echo updated ;;
esac
EOF
chmod +x $T/brew
export COMPONENTS=$R COMPONENTS_MANIFEST=$T/components.conf COMPONENTS_BREW=$T/brew

pass=0 fail=0
check() { if print -r -- "$out" | grep -qE -- "$2"; then (( pass++ )); else (( fail++ )); echo "FAIL: $1 (want /$2/)"; fi; }

out=$(components_brew 2>&1); rc=$?
if (( rc == 0 )); then (( ++pass )); else (( ++fail )); echo "FAIL: exit $rc"; fi
check "neovim newer"          'neovim +0\.12\.0 +neovim +0\.12\.0 +yes +0\.12\.1 +NEWER'
check "update steps"          'brew unpin neovim && brew upgrade neovim'
check "new link"              "ln -s $C/neovim/0.12.1 $R/Neovim/0.12.1"
check "repin"                 'brew pin neovim'
check "cocoapods ok"          'cocoapods +1\.16\.2 +cocoapods +1\.16\.2_2 +yes +- +ok'
check "ruby dependency row"   '\(cocoapods\) +runs on +ruby +3\.4\.1 +no +3\.4\.2 +UNPINNED'
check "pin ruby"              'brew pin ruby'
check "broken link"           'gone +2\.0 +gonetool +2\.0 .*BROKEN'
check "broken: relink to installed" "ln -s $C/gonetool/2.1 $R/Gone/2.1"
check "not in manifest"       'Fd 9\.0\.0: not in the manifest'
if print -r -- "$out" | grep -qE '^real '; then (( ++fail )); echo "FAIL: a real (non-link) folder was listed"; else (( ++pass )); fi
out=$(components_brew --update 2>&1)
check "--update runs brew update" 'Updating Homebrew'
out=$(components_brew --bogus 2>&1); rc=$?
if (( rc == 2 )); then (( ++pass )); else (( ++fail )); echo "FAIL: bad option exit $rc"; fi

# all good: nothing to do
cat > $T/brew <<'EOF'
#!/bin/sh
case "$1 $2" in
  "list --pinned") printf 'neovim\ncocoapods\nruby\nfd\n' ;;
  "list --versions") echo "ruby 3.4.1" ;;
  "outdated --json=v2") echo '{"formulae":[],"casks":[]}' ;;
esac
EOF
rm $R/Gone/2.0; rm $R/Fd/9.0.0
out=$(components_brew 2>&1)
check "all good" 'All 2 linked: pinned, current, listed'

echo "$pass passed, $fail failed"
(( fail == 0 ))
