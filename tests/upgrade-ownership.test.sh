#!/usr/bin/env bash
#
# upgrade-ownership.test.sh — install.sh --upgrade and --force never lose a file
# the user wrote or edited: their CLAUDE.md stays, the rest is backed up first.
#
# Usage: bash tests/upgrade-ownership.test.sh
#
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
TMP=$(mktemp -d); trap 'rm -rf "${TMP:?}"' EXIT
PASS=0; FAIL=0
check() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "  FAIL: $what"; fi; }
not() { ! "$@"; }
inst() { bash "$KIT/install.sh" "$@" > "$TMP/out" 2>&1; }
snap() { (cd "$1" && find . -type f -exec cksum {} + | sort -k3); }
backup() { find "$P/.kit-backup" -path "*Z*/$1" -type f 2>/dev/null | sort | tail -1; }

for flag in --upgrade --force; do
  echo "own files, $flag"
  P="$TMP/own$flag"; mkdir -p "$P/.claude/skills/mine" "$P/scripts"
  printf '# CLAUDE.md\n\n## Session Boot\nmine\n' > "$P/CLAUDE.md"
  for f in .claude/settings.json .claude/skills/mine/SKILL.md scripts/run.sh scripts/doctor.sh; do echo "mine $f" > "$P/$f"; done
  cp "$P/CLAUDE.md" "$TMP/claude.md"
  snap "$P" > "$TMP/a"; inst "$P" $flag --dry-run; snap "$P" > "$TMP/b"
  check "$flag --dry-run changes something" cmp "$TMP/a" "$TMP/b"
  check "$flag --dry-run doesn't announce the backup" grep -q "  scripts/doctor.sh" "$TMP/out"
  check "$flag fails" inst "$P" $flag
  check "$flag replaces the user's CLAUDE.md" cmp "$P/CLAUDE.md" "$TMP/claude.md"
  check "$flag doesn't say CLAUDE.md is kept" grep -q "CLAUDE.md (not the kit's)" "$TMP/out"
  check "$flag doesn't say the rules aren't loaded" grep -q "rules aren't loaded" "$TMP/out"
  for f in .claude/settings.json scripts/doctor.sh; do
    check "$flag: no backup of $f" grep -qx "mine $f" "$(backup "$f")"
    check "$flag: $f isn't updated" cmp "$KIT/$f" "$P/$f"
  done
  for f in .claude/skills/mine/SKILL.md scripts/run.sh; do check "$flag touches $f" grep -qx "mine $f" "$P/$f"; done
  check "the user's CLAUDE.md is recorded as the kit's" not grep -q "  CLAUDE.md$" "$P/.claude/research-kit.sha256"
  check ".kit-backup isn't ignored by git" grep -qx '\*' "$P/.kit-backup/.gitignore"
done

echo "clean project"
P="$TMP/clean"; mkdir -p "$P"; inst "$P"; snap "$P" > "$TMP/a"
for flag in --upgrade --force; do
  inst "$P" $flag; snap "$P" > "$TMP/b"
  check "$flag over an unchanged install changes something" cmp "$TMP/a" "$TMP/b"
done
check "an unchanged install gets a backup folder" not test -e "$P/.kit-backup"

echo "edited kit files"
echo "my rule" >> "$P/CLAUDE.md"; echo "my edit" >> "$P/agent_docs/statistics.md"; echo "my thesis" > "$P/MANUSCRIPT_MAP.md"
inst "$P" --upgrade
for f in CLAUDE.md agent_docs/statistics.md; do
  check "an edited $f isn't backed up" grep -q "^my " "$(backup "$f")"
  check "an edited $f isn't updated" cmp "$KIT/$f" "$P/$f"
done
check "--upgrade touches the map" grep -qx "my thesis" "$P/MANUSCRIPT_MAP.md"
inst "$P" --force
check "--force doesn't back up the map" grep -qx "my thesis" "$(backup MANUSCRIPT_MAP.md)"
check "a second backup overwrites the first" grep -q "my rule" "$(backup CLAUDE.md)"

echo "older version"
f=agent_docs/statistics.md; P="$TMP/old"; mkdir -p "$P"; inst "$P"; echo "older" > "$P/$f"
h=$( (sha256sum "$P/$f" 2>/dev/null || shasum -a 256 "$P/$f") | cut -c1-64)
awk -v h="$h" -v p="$f" 'substr($0,67)==p{print h "  " p; next} {print}' "$P/.claude/research-kit.sha256" > "$TMP/r"; cp "$TMP/r" "$P/.claude/research-kit.sha256"
inst "$P" --upgrade
check "a recorded older file isn't updated" cmp "$KIT/$f" "$P/$f"
check "a recorded older file is backed up" not test -e "$P/.kit-backup"
echo "older" > "$P/$f"; rm "$P/.claude/research-kit.sha256"; inst "$P" --upgrade
check "without a record, a different file isn't backed up" grep -qx older "$(backup "$f")"

echo "symlinked file"
P="$TMP/link"; mkdir -p "$P/agent_docs"; echo shared > "$TMP/shared"; ln -s "$TMP/shared" "$P/$f"
inst "$P" --force
check "writes through a symlink" grep -qx shared "$TMP/shared"

echo ""; echo "upgrade-ownership: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
