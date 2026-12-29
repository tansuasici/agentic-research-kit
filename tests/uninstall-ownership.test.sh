#!/usr/bin/env bash
#
# uninstall-ownership.test.sh — uninstall.sh lists for removal only what the kit
# installed. Uses --dry-run, which prints the same plan a real run follows;
# scripts/test-install.sh does the real removal.
#
# Usage: bash tests/uninstall-ownership.test.sh
#
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }
plan() { bash "$KIT/uninstall.sh" "$1" --dry-run "${@:2}" > "$TMP/plan" 2>&1; }
removes() { grep -qx "  remove  $1" "$TMP/plan" && ok || bad "$2: doesn't remove $1"; }
spares()  { grep -qx "  remove  $1" "$TMP/plan" && bad "$2: removes $1" || ok; }

echo "no kit installed"
P="$TMP/nokit"; mkdir -p "$P/scripts" "$P/tasks" "$P/reports"
for f in CLAUDE.md scripts/run.sh tasks/todo.md reports/r.md; do echo mine > "$P/$f"; done
plan "$P"
grep -q "  remove  " "$TMP/plan" && bad "removes files from a project without the kit: $(cat "$TMP/plan")" || ok

echo "own files, then a normal install"
P="$TMP/own"; mkdir -p "$P/scripts" "$P/tasks" "$P/reports" "$P/.claude/skills/mine"
for f in CLAUDE.md .claude/settings.json .claude/skills/mine/SKILL.md scripts/run.sh tasks/todo.md reports/r.md; do echo mine > "$P/$f"; done
bash "$KIT/install.sh" "$P" >/dev/null 2>&1 || bad "install failed"
echo "my hook" > "$P/.claude/hooks/mine.sh"; echo "my edit" >> "$P/.claude/hooks/ai-tell.sh"; echo "my thesis" > "$P/MANUSCRIPT_MAP.md"
plan "$P"
for f in CLAUDE.md .claude/settings.json .claude/skills/mine/SKILL.md scripts scripts/run.sh tasks tasks/todo.md reports reports/r.md .claude/hooks .claude/hooks/mine.sh .claude/hooks/ai-tell.sh MANUSCRIPT_MAP.md; do spares "$f" "own files"; done
for f in .claude/hooks/citation-gate.sh agent_docs/statistics.md STYLE.md; do removes "$f" "own files"; done
grep -q "keep    CLAUDE.md" "$TMP/plan" && ok || bad "doesn't say CLAUDE.md is kept"
echo "my concept" > "$P/vault/index.md"; echo "my page" > "$P/artifacts/mine.html"; plan "$P"
for f in VAULT.md ARTIFACTS.md vault/log.md vault/_templates/source.md artifacts/index.html; do removes "$f" "unchanged"; done
for f in vault/index.md artifacts/mine.html; do spares "$f" "own notes"; done
grep -q "keep    vault/index.md" "$TMP/plan" && ok || bad "doesn't list a kept vault file"
plan "$P" --keep-project; spares STYLE.md "--keep-project"; spares vault/log.md "--keep-project"

echo "installed by another version"
# The record, not this version's files, says what the kit wrote.
P="$TMP/version"; mkdir -p "$P"; bash "$KIT/install.sh" "$P" >/dev/null 2>&1
f=.claude/hooks/citation-gate.sh; echo "older version" > "$P/$f"
h=$( (sha256sum "$P/$f" 2>/dev/null || shasum -a 256 "$P/$f") | cut -c1-64)
plan "$P"; spares "$f" "changed file"
awk -v h="$h" -v p="$f" 'substr($0,67)==p{print h "  " p; next} {print}' "$P/.claude/research-kit.sha256" > "$TMP/r"
echo "$h  scripts/../../outside" >> "$TMP/r"; cp "$TMP/r" "$P/.claude/research-kit.sha256"; cp "$P/$f" "$TMP/outside"
plan "$P"; removes "$f" "recorded file"; spares "scripts/../../outside" "path outside the project"
rm "$P/.claude/research-kit.sha256"
plan "$P"; removes CLAUDE.md "install without a record"; spares "$f" "install without a record"

echo "symlinked folder"
P="$TMP/link"; mkdir -p "$P"; bash "$KIT/install.sh" "$P" >/dev/null 2>&1
mv "$P/scripts" "$TMP/shared-scripts"; ln -s "$TMP/shared-scripts" "$P/scripts"
plan "$P"; spares scripts/doctor.sh "symlink"

echo ""; echo "uninstall-ownership: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
