#!/usr/bin/env bash
#
# old-name.test.sh — a project set up by the last release under the old name,
# Claude Research Kit, still upgrades, re-exports and uninstalls.
#
# Usage: bash tests/old-name.test.sh     (needs the v0.1.7 tag)
#
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"; OLD_TAG="v0.1.7"
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
PASS=0; FAIL=0
check() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  FAIL: $what"; fi; }
not() { ! "$@"; }

if ! git -C "$KIT" rev-parse -q --verify "refs/tags/$OLD_TAG" >/dev/null; then
  [ -n "${CI:-}" ] && { echo "old-name: $OLD_TAG is missing; check out with fetch-depth: 0"; exit 1; }
  echo "old-name: skipped, no $OLD_TAG tag here (git fetch --tags)"; exit 0
fi
mkdir "$TMP/old"; git -C "$KIT" archive "$OLD_TAG" | tar -x -C "$TMP/old"
old_project() {  # old_project NAME: installed and exported by the old release
  P="$TMP/$1"; mkdir "$P"
  bash "$TMP/old/install.sh" "$P" >/dev/null 2>&1
  (cd "$P" && bash scripts/convert.sh all >/dev/null 2>&1)
  echo "my thesis" > "$P/MANUSCRIPT_MAP.md"; echo "text" > "$P/main.tex"
}

echo "upgrade"
old_project up
check "the old release didn't install" test -f "$P/.cursor/rules/claude-research-kit.md"
check "upgrade fails" bash "$KIT/install.sh" "$P" --upgrade
check "upgrade doesn't update a hook" cmp "$KIT/.claude/hooks/branch-protect.sh" "$P/.claude/hooks/branch-protect.sh"
check "upgrade touches the map" grep -qx "my thesis" "$P/MANUSCRIPT_MAP.md"
check "doctor fails after the upgrade" bash "$P/scripts/doctor.sh" "$P"
check "convert refuses the old export" bash -c "cd '$P' && bash scripts/convert.sh all"
check "convert keeps the old name" grep -q "Agentic Research Kit" "$P/AGENTS.md"
check "convert leaves the old Cursor file" not test -e "$P/.cursor/rules/claude-research-kit.md"
check "convert writes no new Cursor file" test -f "$P/.cursor/rules/agentic-research-kit.md"

echo "uninstall after the upgrade"
check "uninstall fails" bash "$KIT/uninstall.sh" "$P" --force
for f in CLAUDE.md .claude scripts bench; do check "$f is left" not test -e "$P/$f"; done
for f in MANUSCRIPT_MAP.md main.tex; do check "$f is gone" test -f "$P/$f"; done

echo "uninstall without an upgrade"
old_project direct
bash "$KIT/uninstall.sh" "$P" --dry-run > "$TMP/plan" 2>&1
check "CLAUDE.md isn't recognised" grep -qx "  remove  CLAUDE.md" "$TMP/plan"
check "the map would be removed" not grep -qx "  remove  MANUSCRIPT_MAP.md" "$TMP/plan"
check "a file from the old release isn't listed" grep -q "keep    .claude/hooks/branch-protect.sh" "$TMP/plan"

echo ""; echo "old-name: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
