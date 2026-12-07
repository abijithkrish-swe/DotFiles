#!/bin/zsh -f
# Every use_<tool> wrapper (and anything else calling components_activate)
# must end with `return 0`; a failed activation returns 1 earlier.
# They print a version last (e.g. `cargo-ndk --version`, which exits 1 unless
# called as `cargo ndk`), and that status became the function's result:
# toolup then counted a good activation as failed (2026-12-07).
# Run: zsh -f tests/components/wrapper-return-test.zsh
cd ${0:A:h}/../../DotFiles/zsh.d || exit 1
ok=0 bad=0
for f in 7[1-9]-*.zsh; do
  # each function body that calls components_activate: is its last statement `return 0`?
  awk -v f=$f '
    /^[a-z_]+\(\) *\{/ { name=$1; body=""; infn=1; next }
    infn && /^\}/ { if (body ~ /components_activate/ || name ~ /^use_/) {
                      n=split(body, l, "\n"); last=""
                      for (i=n; i>0; i--) if (l[i] ~ /[^ \t]/) { last=l[i]; break }
                      sub(/^[ \t]+/, "", last); sub(/[ \t]*#.*$/, "", last)
                      print (last == "return 0" ? "ok " : "XX ") f ": " name (last == "return 0" ? "" : " ends with: " last) }
                    infn=0; next }
    infn { body = body "\n" $0 }' $f
done | while read -r line; do
  print -r -- "$line"; if [[ $line == ok* ]]; then (( ++ok )); else (( ++bad )); fi
done
echo "\n$ok passed, $bad failed"
(( bad == 0 ))
