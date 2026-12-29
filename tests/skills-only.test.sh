#!/usr/bin/env bash
#
# skills-only.test.sh — install.sh / uninstall.sh / the CLI with --skills-only,
# and convert.sh's guard for files it didn't generate.
#
# Usage: bash tests/skills-only.test.sh
#   CODE_KIT=/path/to/claude-code-kit   also test next to the real Code Kit
#
set -uo pipefail
unset CLAUDE_PROJECT_DIR
KIT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
KIT=".agents/kits/research-kit"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $1"; }
check() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then ok; else bad "$what"; fi; }
refute() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$what"; else ok; fi; }
snap() { (cd "$1" && find . \( -type f -o -type l \) -exec cksum {} + 2>/dev/null | sort -k3); }
crk() { bash "$KIT_ROOT/install.sh" "$1" --skills-only "${@:2}"; }
uncrk() { bash "$KIT_ROOT/uninstall.sh" "$1" --skills-only --force "${@:2}"; }
new() { mkdir -p "$TMP/$1"; echo "$TMP/$1"; }

echo "empty project"
P=$(new empty)
crk "$P" --dry-run >/dev/null || bad "dry run failed"
[ -z "$(ls -A "$P")" ] && ok || bad "dry run wrote something"
crk "$P" >"$TMP/out" 2>&1 || bad "install failed: $(cat "$TMP/out")"
[ "$(ls -A "$P" | tr '\n' ' ')" = ".agents MANUSCRIPT_MAP.md " ] && ok || bad "wrote outside .agents: $(ls -A "$P")"
want=$(( $(ls -d "$KIT_ROOT"/.claude/skills/*/ | wc -l) - 1 ))
[ "$(ls -d "$P"/.agents/skills/*/ | wc -l)" -eq "$want" ] && ok || bad "expected $want skills"
for s in note retro scorecard research-scorecard; do refute "$s is installed" test -e "$P/.agents/skills/$s"; done
for s in research-note research-retro; do check "$s is missing" test -f "$P/.agents/skills/$s/SKILL.md"; done
snap "$P" > "$TMP/a"; crk "$P" >/dev/null 2>&1; snap "$P" > "$TMP/b"
check "a second run changes something" cmp "$TMP/a" "$TMP/b"
crk "$P" --upgrade >/dev/null 2>&1; snap "$P" > "$TMP/b"
check "--upgrade at the same version changes something" cmp "$TMP/a" "$TMP/b"

echo "installed content"
for f in "$P"/.agents/skills/*/SKILL.md; do
  n=$(basename "$(dirname "$f")")
  [ "$(sed -n '2,4p' "$f" | cut -d: -f1 | tr '\n' ' ')" = "name description --- " ] && ok || bad "$n: frontmatter isn't name and description only"
  [ "$(sed -n 2p "$f")" = "name: $n" ] && ok || bad "$n: name doesn't match the folder"
  check "$n: no skills-only note" grep -q "Skills-only install" "$f"
done
stale=$(grep -rnE '\.claude/|(^|[^/A-Za-z0-9_-])(agent_docs|VAULT\.md|CLAUDE\.md|vault/_templates)|(^|[^/A-Za-z0-9_-])scripts/|(^|[^A-Za-z0-9_./-])/(note|retro|scorecard)([^A-Za-z0-9_/-]|$)' "$P/.agents" || true)
[ -z "$stale" ] && ok || bad "paths or names from the full kit: $stale"
missing=$(grep -rhoE '\.agents/(kits|skills)/[A-Za-z0-9_./-]+' "$P/.agents/skills" "$P/$KIT/RULES.md" "$P/$KIT/VAULT.md" "$P/$KIT/agent_docs" "$P/$KIT/agents" \
  | sed 's/[.]$//' | sort -u | while IFS= read -r p; do [ -e "$P/$p" ] || echo "$p"; done)
[ -z "$missing" ] && ok || bad "references to files that aren't installed: $missing"
(cd "$P" && bash "$KIT/scripts/note.sh" finding "kept across sessions" >/dev/null 2>&1)
check "note.sh doesn't write the journal" grep -q "kept across sessions" "$P/.hook-state/session-journal.md"
check "review-resurface.sh fails" bash -c "cd '$P' && mkdir -p tasks/reviews && bash '$KIT/scripts/review-resurface.sh' overclaim"

echo "project with its own files"
P=$(new own); mkdir -p "$P/tasks" "$P/scripts" "$P/.claude" "$P/.agents/skills/mine" "$P/.agents/skills/outline"
for f in AGENTS.md CLAUDE.md GEMINI.md MANUSCRIPT_MAP.md tasks/todo.md scripts/run.sh .claude/settings.json .agents/skills/mine/SKILL.md .agents/skills/outline/SKILL.md; do
  printf 'mine: %s\n' "$f" > "$P/$f"
done
snap "$P" > "$TMP/before"
crk "$P" >"$TMP/out" 2>&1 || bad "install failed"
check "a taken skill folder isn't reported" grep -q "skipped  .agents/skills/outline" "$TMP/out"
(cd "$P" && while read -r sum size f; do [ "$(cksum "$f" | cut -d' ' -f1,2)" = "$sum $size" ] || echo "$f"; done < "$TMP/before") > "$TMP/diffs"
[ -s "$TMP/diffs" ] && bad "changed the user's files: $(cat "$TMP/diffs")" || ok
refute "uninstall.sh without --skills-only runs here" bash "$KIT_ROOT/uninstall.sh" "$P" --force
uncrk "$P" >/dev/null 2>&1; snap "$P" > "$TMP/after"
check "install + uninstall doesn't restore the project" cmp "$TMP/before" "$TMP/after"

echo "changed and outdated files"
P=$(new changed); crk "$P" >/dev/null 2>&1
echo "my edit" >> "$P/.agents/skills/abstract/SKILL.md"; echo "my thesis" > "$P/MANUSCRIPT_MAP.md"
# An older install: two files whose content the manifest knows, one of them gone since.
old="$P/$KIT/agent_docs/statistics.md"; gone="$P/.agents/skills/old-skill/SKILL.md"
echo "old" > "$old"; mkdir -p "$(dirname "$gone")"; echo "old" > "$gone"
h=$( (sha256sum "$old" 2>/dev/null || shasum -a 256 "$old") | cut -c1-64)
awk -v h="$h" -v p="$KIT/agent_docs/statistics.md" 'NR==1{print "# research-kit 0.0.1"; next} substr($0,67)==p{print h "  " p; next} {print}' "$P/$KIT/manifest" > "$TMP/m"
echo "$h  .agents/skills/old-skill/SKILL.md" >> "$TMP/m"; cp "$TMP/m" "$P/$KIT/manifest"
crk "$P" >"$TMP/out" 2>&1
check "outdated files aren't reported" grep -q "from version 0.0.1" "$TMP/out"
check "a plain rerun updates outdated files" grep -qx old "$old"
check "a plain rerun removes files" test -f "$gone"
snap "$P" > "$TMP/a"; crk "$P" --upgrade --dry-run >/dev/null 2>&1; snap "$P" > "$TMP/b"
check "--upgrade --dry-run writes" cmp "$TMP/a" "$TMP/b"
crk "$P" --upgrade >"$TMP/out" 2>&1
refute "--upgrade leaves an outdated file" grep -qx old "$old"
refute "--upgrade leaves a dropped skill" test -e "$(dirname "$gone")"
check "--upgrade overwrites an edit" grep -q "my edit" "$P/.agents/skills/abstract/SKILL.md"
check "a kept edit isn't reported" grep -q "kept     .agents/skills/abstract/SKILL.md" "$TMP/out"
refute "manifest keeps the old version" grep -q "^# research-kit 0.0.1" "$P/$KIT/manifest"
uncrk "$P" >/dev/null 2>&1
[ "$(cd "$P" && find . -type f | sort | tr '\n' ' ')" = "./.agents/skills/abstract/SKILL.md ./MANUSCRIPT_MAP.md " ] && ok || bad "uninstall left or removed the wrong files: $(cd "$P" && find . -type f)"

echo "installed version"
NUM=$(sed 's/[[:space:]]*#.*//' "$KIT_ROOT/VERSION"); VER="$KIT/VERSION"
sum() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -c1-64; }
is() { [ "$(od -c < "$P/$VER")" = "$(echo "$1" | od -c)" ]; }
listed() { grep -qxF "$(sum "$P/$VER")  $VER" "$P/$KIT/manifest"; }
# A second copy of the kit: version 0.0.9, with one skill that reads differently.
OLD="$TMP/oldkit"; mkdir "$OLD"
(cd "$KIT_ROOT" && tar cf - install.sh uninstall.sh scripts agent_docs vault tasks VAULT.md CLAUDE.md MANUSCRIPT_MAP.md VERSION .claude/skills .claude/agents) | (cd "$OLD" && tar xf -)
echo "0.0.9 # x-release-please-version" > "$OLD/VERSION"
echo "An older line." >> "$OLD/.claude/skills/outline/SKILL.md"
oldcrk() { bash "$OLD/install.sh" "$1" --skills-only "${@:2}" >/dev/null 2>&1; }
older() { grep -q "An older line" "$P/.agents/skills/outline/SKILL.md"; }

P=$(new version); oldcrk "$P"
check "version: a fresh install doesn't write the number only" is 0.0.9
check "version: the manifest doesn't list it" listed
crk "$P" >/dev/null 2>&1
check "version: a plain rerun updated the skills" older
check "version: a plain rerun changed the number of the older skills" is 0.0.9
snap "$P" > "$TMP/a"; crk "$P" --upgrade --dry-run >"$TMP/out" 2>&1; snap "$P" > "$TMP/b"
check "version: a dry run changes something" cmp "$TMP/a" "$TMP/b"
check "version: a dry run doesn't mention it" grep -q "would write  $VER" "$TMP/out"
crk "$P" --upgrade >/dev/null 2>&1
check "version: --upgrade doesn't write the new number" is "$NUM"
check "version: the manifest is stale after --upgrade" listed
uncrk "$P" --dry-run >/dev/null 2>&1; check "version: an uninstall dry run removes it" is "$NUM"
uncrk "$P" >/dev/null 2>&1
[ -z "$(ls -A "$P")" ] && ok || bad "version: uninstall leaves $(cd "$P" && find . -type f)"

# 0.1.8 and older wrote no VERSION; their manifest has the number.
unversioned() { rm "$P/$VER"; grep -v "  $VER\$" "$P/$KIT/manifest" > "$TMP/m"; cp "$TMP/m" "$P/$KIT/manifest"; }
P=$(new noversion); oldcrk "$P"; unversioned; crk "$P" >/dev/null 2>&1
check "version: a plain rerun doesn't add the older skills' number" is 0.0.9
unversioned; sed 1d "$P/$KIT/manifest" > "$TMP/m"; cp "$TMP/m" "$P/$KIT/manifest"; crk "$P" >/dev/null 2>&1
refute "version: guesses the number of older skills" test -e "$P/$VER"
crk "$P" --upgrade >/dev/null 2>&1; check "version: --upgrade doesn't add a missing one" is "$NUM"
echo "mine" > "$P/$VER"; crk "$P" --upgrade >"$TMP/out" 2>&1
check "version: overwrites an edited one" is mine
check "version: a kept edit isn't reported" grep -q "kept     $VER" "$TMP/out"
P=$(new verlink); crk "$P" >/dev/null 2>&1; echo outside > "$TMP/verout"; ln -sf "$TMP/verout" "$P/$VER"
crk "$P" --upgrade >/dev/null 2>&1; check "version: writes through a symlink" grep -qx outside "$TMP/verout"
P=$(new fullkit); bash "$KIT_ROOT/install.sh" "$P" >/dev/null 2>&1
check "version: the full install didn't run" test -f "$P/CLAUDE.md"
refute "version: the full install writes .agents" test -e "$P/.agents"

echo "unsafe targets"
P=$(new traversal); crk "$P" >/dev/null 2>&1; echo keep > "$TMP/outside"
h=$( (sha256sum "$TMP/outside" 2>/dev/null || shasum -a 256 "$TMP/outside") | cut -c1-64)
echo "$h  .agents/skills/../../../outside" >> "$P/$KIT/manifest"
uncrk "$P" >/dev/null 2>&1; check "uninstall follows .. out of the project" test -f "$TMP/outside"
P=$(new link); mkdir "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$P/.agents"
refute "installs through a symlinked .agents" crk "$P"
[ -z "$(ls -A "$TMP/elsewhere")" ] && ok || bad "wrote through a symlink"
for l in .agents .agents/skills .agents/kits; do
  P=$(new "claude-link-${l##*/}"); mkdir -p "$P/.claude/skills/mine"; echo mine > "$P/.claude/skills/mine/SKILL.md"
  if [ "$l" = .agents ]; then ln -s .claude "$P/.agents"; else mkdir "$P/.agents"; ln -s ../.claude/skills "$P/$l"; fi
  snap "$P" > "$TMP/before"
  crk "$P" >"$TMP/out" 2>&1; [ $? -eq 2 ] && ok || bad "$l linked into .claude: exit code isn't 2"
  check "$l linked into .claude: no reason given" grep -q "$l is a symlink" "$TMP/out"
  snap "$P" > "$TMP/after"; check "$l linked into .claude: changed something" cmp "$TMP/before" "$TMP/after"
done
P=$(new nomanifest); mkdir -p "$P/$KIT"; echo x > "$P/$KIT/x"
refute "installs over a kit folder without a manifest" crk "$P"
refute "installs into the kit itself" crk "$KIT_ROOT"
P=$(new flags)
refute "accepts --force" crk "$P" --force
refute "accepts --gitignore" crk "$P" --gitignore

echo "next to another kit"
P=$(new other); mkdir -p "$P/.claude/skills/note" "$P/scripts"
touch "$P/CODEBASE_MAP.md" "$P/.kit-manifest"; echo "code kit" > "$P/.claude/skills/note/SKILL.md"
snap "$P" > "$TMP/before"
check "stops because another kit is there" crk "$P"
uncrk "$P" >/dev/null 2>&1; snap "$P" > "$TMP/after"
check "changed the other kit" cmp "$TMP/before" "$TMP/after"
if [ -n "${CODE_KIT:-}" ]; then
  P=$(new realcode); (cd "$P" && git init -q)
  bash "$CODE_KIT/install.sh" "$P" >"$TMP/out" 2>&1 || (cd "$P" && bash "$CODE_KIT/install.sh") >"$TMP/out" 2>&1
  [ -e "$P/CLAUDE.md" ] && ok || bad "Code Kit didn't install: $(tail -3 "$TMP/out")"
  snap "$P" > "$TMP/before"
  check "stops next to the real Code Kit" crk "$P"
  check "skills missing next to the real Code Kit" test -f "$P/.agents/skills/research-note/SKILL.md"
  uncrk "$P" >/dev/null 2>&1; snap "$P" > "$TMP/after"
  check "changed the real Code Kit's files" cmp "$TMP/before" "$TMP/after"
else
  echo "  (real Code Kit skipped: set CODE_KIT)"
fi

if command -v node >/dev/null 2>&1; then
  echo "CLI"
  P=$(new cli)
  (cd "$P" && node "$KIT_ROOT/bin/agentic-research-kit.js" init --skills-only) >/dev/null 2>&1
  check "crk init --skills-only doesn't install" test -f "$P/.agents/skills/outline/SKILL.md"
  (cd "$P" && node "$KIT_ROOT/bin/agentic-research-kit.js" uninstall --skills-only --force) >/dev/null 2>&1
  [ -z "$(ls -A "$P")" ] && ok || bad "crk uninstall --skills-only leaves files"
  # The package npm would publish
  P=$(new fromnpm); mkdir "$TMP/npm"
  (cd "$TMP/npm" && npm pack --silent --ignore-scripts "$KIT_ROOT" >/dev/null && tar xzf ./*.tgz) >/dev/null 2>&1
  (cd "$P" && node "$TMP/npm/package/bin/agentic-research-kit.js" init --skills-only) >/dev/null 2>&1
  check "npm package: no version written" is "$NUM"
fi

echo "convert.sh"
P=$(new convert); cp "$KIT_ROOT/CLAUDE.md" "$P/"
conv() { (cd "$P" && bash "$KIT_ROOT/scripts/convert.sh" "$@"); }
echo "mine" > "$P/AGENTS.md"
refute "overwrites an AGENTS.md it didn't generate" conv
[ "$(cat "$P/AGENTS.md")" = "mine" ] && ok || bad "AGENTS.md changed"
refute "writes other targets before stopping" test -e "$P/CONVENTIONS.md"
check "a free target is refused" conv aider
check "--force is refused" conv agents-md --force
check "--force doesn't replace" grep -q "Agentic Research Kit" "$P/AGENTS.md"
check "refuses to update its own output" conv

echo ""
echo "skills-only: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
