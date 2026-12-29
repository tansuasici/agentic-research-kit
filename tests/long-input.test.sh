#!/usr/bin/env bash
#
# long-input.test.sh — the hooks decide the same on long input as on short input
#
# "echo TEXT | grep -q" under pipefail reads as "no match" when TEXT is longer
# than the pipe holds: grep stops at the first match and echo dies of SIGPIPE.
# A here-string does the same when its temp file can't be written.
# The commands below are only passed to the hooks as JSON; nothing runs them.
#
# Usage: bash tests/long-input.test.sh
#        HOOKS=/other/.claude/hooks bash tests/long-input.test.sh
#
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
HOOKS="${HOOKS:-$KIT/.claude/hooks}"
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
export CLAUDE_PROJECT_DIR="$TMP/project"; mkdir -p "$CLAUDE_PROJECT_DIR"
unset RESEARCH_APPROVED CLAUDE_APPROVED CLAUDE_PLUGIN_ROOT
HOOK_SHELL=(bash)
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }

# 120 KB: harmless words, on one line and on many.
WORDS=$(awk 'BEGIN { for (i = 0; i < 15000; i++) printf "filler%s", (i % 10 == 9) ? "\\n" : " " }')
LINE=$(awk 'BEGIN { for (i = 0; i < 17000; i++) printf "filler " }')

run() {  # run HOOK JSON → exit code in RC, stdout in $TMP/out, stderr in $TMP/err
  printf '%s' "$2" | "${HOOK_SHELL[@]}" "$HOOKS/$1" > "$TMP/out" 2> "$TMP/err"; RC=$?
}
want() {  # want CODE HOOK LABEL JSON
  run "$2" "$4"
  [ "$RC" -eq "$1" ] && ok || bad "$2 exits $RC, not $1: $3"
  if [ "$1" -eq 2 ]; then grep -q BLOCKED "$TMP/err" && ok || bad "$2 gives no reason: $3"; fi
}
bash_json() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$1"; }
bib_json()  { printf '{"tool_name":"Write","tool_input":{"file_path":"%s/references.bib","content":"%s"}}' "$CLAUDE_PROJECT_DIR" "$1"; }

echo "block-dangerous-commands"
while IFS= read -r c; do
  want 2 block-dangerous-commands.sh "$c" "$(bash_json "$c")"
  want 2 block-dangerous-commands.sh "$c + many lines" "$(bash_json "$c\\n$WORDS")"
  want 2 block-dangerous-commands.sh "$c + one long line" "$(bash_json "$c ; echo $LINE")"
  want 2 block-dangerous-commands.sh "many lines + $c" "$(bash_json "$WORDS\\n$c")"
done <<'EOF'
rm -rf /
rm -rf /etc
rm -rf ~
rm -rf /Users/someone
rm -rf .
rm -rf *
rm --no-preserve-root x
git reset --hard
git clean -fd
psql -c 'DROP TABLE t'
psql -c 'TRUNCATE TABLE t'
docker system prune -a
chmod -R 777 /etc
EOF
want 0 block-dangerous-commands.sh "a long harmless command" "$(bash_json "echo hi\\n$WORDS")"

echo "branch-protect"
while IFS= read -r c; do
  want 2 branch-protect.sh "$c" "$(bash_json "$c")"
  want 2 branch-protect.sh "$c + many lines" "$(bash_json "$c\\n$WORDS")"
  want 2 branch-protect.sh "$c + one long line" "$(bash_json "$c $LINE")"
  want 2 branch-protect.sh "many lines + $c" "$(bash_json "$WORDS\\n$c")"
done <<'EOF'
git push origin main
git push origin HEAD:main
git push --force origin feat/x
EOF
want 0 branch-protect.sh "a long push to a feature branch" "$(bash_json "git push origin feat/x\\n$WORDS")"

want 0 branch-protect.sh "lease, then a normal push" "$(bash_json "git push --force-with-lease origin feat/x\\ngit push origin feat/y")"
want 2 branch-protect.sh "lease, then a force push" "$(bash_json "git push --force-with-lease origin feat/x\\ngit push -f origin feat/y")"
# A hook that times out checks nothing. These took over 45 seconds.
MANY=$(awk 'BEGIN { for (i = 0; i < 7000; i++) printf "echo filler line %d\\n", i }')
PUSHY=$(awk 'BEGIN { for (i = 0; i < 7000; i++) printf "git push origin feat/%d\\n", i }')
SECONDS=0
want 2 branch-protect.sh "7,000 lines, then a push to main" "$(bash_json "${MANY}git push origin main")"
want 2 branch-protect.sh "7,000 pushes, then one to main" "$(bash_json "${PUSHY}git push origin main")"
want 2 block-dangerous-commands.sh "7,000 lines, then rm -rf /" "$(bash_json "${MANY}rm -rf /")"
[ "$SECONDS" -le 10 ] && ok || bad "three commands with 7,000 lines took ${SECONDS}s"

echo "block-fabrication"
while IFS= read -r c; do
  entry="@article{a, $c}"  # in a variable: bash 3.2 expands braces inside "$(f "…")"
  want 2 block-fabrication.sh "$c" "$(bib_json "$entry")"
  want 2 block-fabrication.sh "$c + many lines" "$(bib_json "$entry\\n$WORDS")"
done <<'EOF'
doi = {10.xxxx/abc}
doi = {placeholder}
url = {https://doi.org/example.com}
author = {}
title = {TODO}
EOF
entry="@article{a, author = {Real Name}}"
want 0 block-fabrication.sh "a long real entry" "$(bib_json "$entry\\n$WORDS")"

echo "prompt-router"
run prompt-router.sh "{\"prompt\":\"we found a novel result, p-value, caused by, cite, reviewer, methods $LINE\"}"
for tag in "Claim calibration" Statistics Causation Sourcing "Reviewer response" Methods; do
  grep -qF "[$tag]" "$TMP/out" && ok || bad "prompt-router misses [$tag] on a long prompt"
done

echo "no temp file can be written"
if command -v sandbox-exec >/dev/null 2>&1; then
  HOOK_SHELL=(sandbox-exec -p '(version 1)(allow default)(deny file-write*)(allow file-write* (subpath "/dev"))' /bin/bash)
  mkdir -p "$CLAUDE_PROJECT_DIR/.hook-state"
  echo '{"status":"failed"}' > "$CLAUDE_PROJECT_DIR/.hook-state/last_quality_gate.json"
  want 2 block-dangerous-commands.sh "rm -rf /" "$(bash_json "rm -rf /")"
  want 2 branch-protect.sh "push to main" "$(bash_json "git push origin main")"
  want 2 branch-protect.sh "force push" "$(bash_json "git push -f origin feat/x")"
  entry="author = {}"
  want 2 block-fabrication.sh "empty author" "$(bib_json "$entry")"
  want 2 protect-sources.sh "sources/" "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$CLAUDE_PROJECT_DIR/sources/a.md\"}}"
  want 2 stop-gate.sh "failed citation gate" '{"session_id":"t"}'
  want 0 block-dangerous-commands.sh "ls" "$(bash_json "ls")"
  HOOK_SHELL=(bash)
else
  echo "  (skipped: needs macOS sandbox-exec)"
fi

echo "matching goes through matches()"
left=$(grep -nE '[^|]\|[[:space:]]*grep -[a-zA-Z]*q|grep .*<<<' "$HOOKS"/*.sh "$HOOKS"/lib/*.sh | grep -vE ':[0-9]+:#' || true)
[ -z "$left" ] && ok || bad "use matches from lib/json-parse.sh instead: $left"

echo ""; echo "long-input: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
