#!/bin/zsh -f
# docker_clean containers: which stopped containers it would remove, with
# --keep, DOCKER_CLEAN_KEEP and dry runs. A fake `docker` function stands in
# for the CLI, so no Colima is needed. The interactive "keep any others?"
# prompt and the y/N confirmation need a terminal and aren't driven here;
# without one, the command must refuse to remove anything.
# Run: zsh -f tests/colima/docker-clean-test.zsh
cd ${0:A:h}/../.. || exit 1
source DotFiles/zsh.d/63-colima.zsh

LOG=$(mktemp "${TMPDIR:-/tmp}/docker-clean.XXXXXX")
docker() {
  case $1 in
    info) return 0 ;;
    ps)   print -l mysqllab k8s_coredns_1 bmark-bmark-1 ;;
    rm)   echo "rm ${*:2}" >> $LOG ;;
  esac
}

pass=0 fail=0
check() {  # check NAME OUTPUT PATTERN
  if [[ $2 == *$~3* ]]; then (( ++pass )); echo "ok   $1"
  else (( ++fail )); echo "FAIL $1"; echo "     wanted: $3"; echo "$2" | sed 's/^/     got: /'; fi
}
nocheck() {  # nocheck NAME OUTPUT PATTERN (must NOT appear)
  if [[ $2 != *$~3* ]]; then (( ++pass )); echo "ok   $1"
  else (( ++fail )); echo "FAIL $1 (found: $3)"; fi
}

out=$(docker_clean containers -n </dev/null)
check "dry run lists all three" "$out" "Remove 3: mysqllab k8s_coredns_1 bmark-bmark-1"
check "dry run removes nothing" "$out" "\(dry run: nothing removed\)"

out=$(docker_clean containers --keep mysqllab -n </dev/null)
check "--keep marks it" "$out" "mysqllab  \(keep\)"
check "--keep leaves it out" "$out" "Remove 2: k8s_coredns_1 bmark-bmark-1"

out=$(docker_clean containers --keep=mysqllab,bmark-bmark-1 -n </dev/null)
check "--keep=a,b" "$out" "Remove 1: k8s_coredns_1"

out=$(DOCKER_CLEAN_KEEP=(mysqllab); docker_clean containers --keep k8s_coredns_1 -n </dev/null)
check "DOCKER_CLEAN_KEEP plus --keep" "$out" "Remove 1: bmark-bmark-1"

out=$(docker_clean containers --keep mysqllab --keep k8s_coredns_1 --keep bmark-bmark-1 -n </dev/null)
check "everything kept" "$out" "Nothing to remove."

: > $LOG
out=$(docker_clean containers --keep mysqllab </dev/null)
check "no terminal: refuses" "$out" "Needs a terminal to confirm"
check "no terminal: nothing removed" "$(cat $LOG)" ""
nocheck "no terminal: no rm call" "$(cat $LOG)" "rm "

out=$(docker_clean containers --bogus </dev/null)
check "unknown option: usage" "$out" "usage: docker_clean containers"
out=$(docker_clean containers --keep </dev/null)
check "--keep without a name" "$out" "--keep needs a name"

rm -f $LOG
echo "\n$pass passed, $fail failed"
(( fail == 0 ))
