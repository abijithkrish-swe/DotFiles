#!/bin/zsh -f
# macOS parity: a login shell built from a git ref (default main) and one
# from the working tree must define the same aliases, functions, options and
# environment, apart from the variables the Linux work adds (DOTFILES_*,
# DOT_BAT, DOT_FD). Copies only ~/.zshrc and ~/.zsh.d into two fake homes
# (no installer, nothing real touched). Also times both startups.
#   zsh -f tests/linux/macos-parity.zsh [ref]
R=${0:A:h}/../..
ref=${1:-main}
T=${TMPDIR:-/tmp}/macos-parity; rm -rf $T; mkdir -p $T/old/src $T/new
git -C $R archive $ref DotFiles/zshrc DotFiles/zsh.d | tar -xf - -C $T/old/src
cp $T/old/src/DotFiles/zshrc $T/old/.zshrc; cp -R $T/old/src/DotFiles/zsh.d $T/old/.zsh.d
cp $R/DotFiles/zshrc $T/new/.zshrc; cp -R $R/DotFiles/zsh.d $T/new/.zsh.d
for d in old new; do   # the real manifest and Components, read-only use
  mkdir -p $T/$d/.config; ln -s ~/.config/components $T/$d/.config/components; ln -s ~/Components $T/$d/Components
done

dump() {  # home → sorted aliases, functions, options, env (paths made relative)
  TERM=xterm-256color HOME=$1 ZDOTDIR=$1 zsh -i -c '
    alias | sort | sed "s/^/alias /"
    print -l ${(ok)functions} | sed "s/^/function /"
    setopt | sort | sed "s/^/option /"
    env | grep -vE "^(_|SHLVL|PWD|OLDPWD|HOME|ZDOTDIR|STARSHIP_SESSION_KEY|DOTFILES_[A-Z]*|DOT_BAT|DOT_FD)=" | sort | sed "s/^/env /"
  ' 2>&1 | sed "s|$1|HOME|g"
}
dump $T/old > $T/old.txt; dump $T/new > $T/new.txt
# only the functions the Linux work adds may differ
d=$(diff $T/old.txt $T/new.txt | grep '^[<>]' | grep -vE '^> function _tsm_(epoch|mtime_fmt)$')
t() { local s=$EPOCHREALTIME; TERM=xterm-256color HOME=$1 ZDOTDIR=$1 zsh -i -c true >/dev/null 2>&1; print $(( int((EPOCHREALTIME - s) * 1000) )); }
zmodload zsh/datetime
local -a to tn; for i in 1 2 3 4 5; do to+=$(t $T/old); tn+=$(t $T/new); done
printf 'startup ms (5 runs)  %s: %s   branch: %s\n' $ref "${(j:, :)to}" "${(j:, :)tn}"
print "compared: $(wc -l < $T/new.txt | tr -d ' ') aliases/functions/options/env lines"
if [[ -z $d ]]; then print "ok  macOS shell identical to $ref (except the new DOTFILES_* / DOT_* vars and 2 helper functions)"
else print "XX  differences:"; print -r -- "$d" | head -40; exit 1; fi
