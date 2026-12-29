#!/usr/bin/env bash
#
# old-name.test.sh — a project set up by the last release under the old name,
# Claude Research Kit, still upgrades, re-exports and uninstalls.
#
# Usage: bash tests/old-name.test.sh     (needs the v0.1.0 to v0.1.7 tags)
#
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"; OLD_TAG="v0.1.7"
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
source "$KIT/scripts/lib/sums.sh"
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

# To rebuild the list: bash tests/old-name.test.sh --print > .kit-released.sha256
released() {
  local v
  for v in 0 1 2 3 4 5 6 7; do
    mkdir "$TMP/r$v"; git -C "$KIT" archive "v0.1.$v" | tar -x -C "$TMP/r$v"
    (cd "$TMP/r$v" && find CLAUDE.md CLAUDE.project.md MANUSCRIPT_MAP.md STYLE.md VAULT.md ARTIFACTS.md \
      .claude/agents .claude/hooks .claude/skills .claude/settings.json agent_docs scripts bench tasks vault artifacts \
      -type f 2>/dev/null) | sums "$TMP/r$v"
  done | LC_ALL=C sort -u -k2 -k1,1
}
released > "$TMP/released"
if [ "${1:-}" = "--print" ]; then cat "$TMP/released"; exit 0; fi
echo "checksums of the releases that kept no record"
check ".kit-released.sha256 doesn't match the tags" cmp "$TMP/released" "$KIT/.kit-released.sha256"

echo "plugin installs from the old marketplace entry"
check "marketplace.json doesn't move claude-research-kit to a plugin it lists" python3 -c '
import json, sys
m = json.load(open(sys.argv[1]))
assert m["renames"]["claude-research-kit"] in [p["name"] for p in m["plugins"]]' "$KIT/.claude-plugin/marketplace.json"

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
echo "<!-- my table -->" >> "$P/artifacts/index.html"
check "uninstall fails" bash "$KIT/uninstall.sh" "$P" --force
for f in CLAUDE.md .claude scripts bench tasks vault agent_docs artifacts/design-system.html; do check "$f is left" not test -e "$P/$f"; done
for f in MANUSCRIPT_MAP.md main.tex artifacts/index.html; do check "$f is gone" test -f "$P/$f"; done

echo "uninstall without an upgrade"
old_project direct
echo "# mine" >> "$P/.claude/hooks/branch-protect.sh"
check "uninstall fails" bash "$KIT/uninstall.sh" "$P" --force
left=$(cd "$P" && find . -type f | LC_ALL=C sort | tr '\n' ' ')
want="./.claude/hooks/branch-protect.sh ./.cursor/rules/claude-research-kit.md ./.windsurfrules ./AGENTS.md ./CONVENTIONS.md ./MANUSCRIPT_MAP.md ./main.tex "
check "left: $left" [ "$left" = "$want" ]

echo ""; echo "old-name: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
