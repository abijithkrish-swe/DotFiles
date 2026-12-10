#!/bin/zsh -f
# Guide mode in the guard hook (tests/agents/guard-test.pl with a temporary
# mode file). Checks: guide mode allows and logs ordinary rules, keeps
# [always] rules, is limited to listed projects, and an expired mode is bouncer.
# Run: zsh -f tests/agents/guide-test.sh
cd ${0:A:h}/../.. || exit 1
A=DotFiles/config/agents
T=$(mktemp -d); trap 'rm -rf $T' EXIT
export TOOLSHELF_BLOCKLIST=$A/blocklist.txt TOOLSHELF_HOST_RULES=$A/host-rules.txt TOOLSHELF_MODE_FILE=$T/mode
fail=0
run() { perl tests/agents/guard-test.pl $A/guard.sh "$1" | tee $T/out | grep -E "^XX" ; tail -1 $T/out; grep -q " 0 failed" $T/out || fail=1; }

echo "== guide mode, all projects (until +1h)"
printf 'mode=guide\nuntil=%s\n' $(( $(date +%s) + 3600 )) > $T/mode
run tests/agents/guide-cases.txt

echo "== guide mode limited to /test: other projects stay in bouncer mode"
printf 'mode=guide\nuntil=%s\nproject=/test\n' $(( $(date +%s) + 3600 )) > $T/mode
printf '%s\n' 'ALLOW	brew install jq' 'BLOCK	cwd=/elsewhere brew install jq' 'ALLOW	cwd=/test/sub/dir pip install x' 'BLOCK	cwd=/testing pip install x' 'PASS	tool=mcp__toolshelf__run cwd=/elsewhere npm test' > $T/scoped.txt
run $T/scoped.txt

echo "== expired guide mode = bouncer"
printf 'mode=guide\nuntil=%s\n' $(( $(date +%s) - 60 )) > $T/mode
printf '%s\n' 'BLOCK	brew install jq' 'PASS	tool=mcp__toolshelf__run npm test' 'ASK	docker run --rm alpine true' > $T/expired.txt
run $T/expired.txt

echo "== no mode file = bouncer"
rm -f $T/mode
run $T/expired.txt

(( fail == 0 )) && echo "\nguide mode: all passed" || { echo "\nguide mode: FAILED"; exit 1; }
