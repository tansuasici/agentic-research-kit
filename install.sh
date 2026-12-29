#!/usr/bin/env bash
#
# install.sh — Agentic Research Kit installer
#
# Copies the kit into a manuscript project. Run from inside a kit checkout:
#
#   bash install.sh [TARGET_DIR] [flags]
#
# Flags:
#   --upgrade     Update kit files; never overwrite your overlay
#                 (CLAUDE.project.md, MANUSCRIPT_MAP.md, STYLE.md, tasks/, agent_docs/field, agent_docs/project)
#   --gitignore   Add kit files to the target's .gitignore (keep the kit local)
#   --dry-run     Print what would happen; change nothing
#   --force       Replace existing kit files, the overlay included
#   --skills-only Install only the skills, for Codex, Antigravity and other agents that
#                 read .agents/skills. Works next to other kits; combine with --upgrade or --dry-run
#
# --upgrade and --force keep a CLAUDE.md the kit didn't write. Any other file you
# may have changed is saved to .kit-backup/ before it is replaced.
#
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
TARGET="$PWD"
UPGRADE=0; GITIGNORE=0; DRYRUN=0; FORCE=0; SKILLS_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --upgrade) UPGRADE=1; shift ;;
    --gitignore) GITIGNORE=1; shift ;;
    --dry-run) DRYRUN=1; shift ;;
    --force) FORCE=1; shift ;;
    --skills-only) SKILLS_ONLY=1; shift ;;
    -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown flag: $1" >&2; exit 2 ;;
    *) TARGET="$1"; shift ;;
  esac
done

if [ "$SRC" = "$TARGET" ]; then
  echo "install: refusing to install the kit into itself ($SRC)." >&2
  echo "Run this from your manuscript project, pointing at a kit checkout:" >&2
  echo "  bash /path/to/agentic-research-kit/install.sh \"\$PWD\"" >&2
  exit 2
fi

if [ "$SKILLS_ONLY" = "1" ]; then
  if [ "$FORCE" = "1" ] || [ "$GITIGNORE" = "1" ]; then
    echo "install: --skills-only never overwrites your changes and doesn't edit .gitignore, so it can't be combined with --force or --gitignore." >&2
    exit 2
  fi
  exec bash "$SRC/scripts/skills-only.sh" install "$TARGET" "$UPGRADE" "$DRYRUN"
fi

# Another Agentic kit here uses the same CLAUDE.md and hook names. The map alone
# isn't enough to refuse: a repo can have its own DESIGN_MAP.md and no kit. So
# each kit is two files only it ships; session-start.sh won't do, because this
# kit installs one too. The Code Kit's minimal profile has no CODEBASE_MAP.md,
# so that kit is two of its hooks.
for pair in MARKETING_MAP.md:.claude/hooks/claim-scan.sh DESIGN_MAP.md:.claude/hooks/motion-gate.sh .claude/hooks/secret-scan.sh:.claude/hooks/commit-gate.sh; do
  mark="${pair%%:*}"; hook="${pair#*:}"
  [ -e "$TARGET/$mark" ] && [ -e "$TARGET/$hook" ] || continue
  echo "install: this folder already has another Agentic kit ($mark and $hook). Nothing was changed." >&2
  echo "Both kits use CLAUDE.md and the same hook names, so one kit's rules and checks would replace the other's, with or without --force." >&2
  echo "Install into a subfolder, and open Claude Code in that subfolder:" >&2
  echo "  bash \"$SRC/install.sh\" \"$TARGET/research\"" >&2
  exit 2
done

say() { printf '%s\n' "$1"; }
WORK=$(mktemp -d); trap 'rm -rf "${WORK:?}"' EXIT
COPIED="$WORK/copied"; : > "$COPIED"; : > "$WORK/backed-up"; : > "$WORK/kept"; : > "$WORK/unchanged"
RECORD="$TARGET/.claude/research-kit.sha256"
source "$SRC/scripts/lib/sums.sh"
# Files that are still exactly what an earlier run wrote: safe to replace.
if [ -f "$RECORD" ]; then
  cut -c67- "$RECORD" | sums "$TARGET" | awk 'NR == FNR { was[$0]; next } $0 in was { print substr($0, 67) }' "$RECORD" - > "$WORK/unchanged"
fi

# Every kit's CLAUDE.md has a "Session Boot" section; only this one has this heading.
kit_claude_md() { grep -q '^## Source-Grounded Writing (the cardinal rule)' "$1" 2>/dev/null; }

BACKUP_DIR=""
backup_file() {  # backup_file REL: copy it to .kit-backup/<UTC time>/ before it is replaced
  echo "$1" >> "$WORK/backed-up"
  if [ "$DRYRUN" = "1" ]; then return 0; fi
  if [ -z "$BACKUP_DIR" ]; then
    local stamp n=1; stamp=".kit-backup/$(date -u +%Y%m%dT%H%M%SZ)"; BACKUP_DIR="$stamp"
    while [ -e "$TARGET/$BACKUP_DIR" ]; do n=$((n + 1)); BACKUP_DIR="$stamp-$n"; done
    mkdir -p "$TARGET/$BACKUP_DIR"
    [ -f "$TARGET/.kit-backup/.gitignore" ] || printf '*\n!.gitignore\n' > "$TARGET/.kit-backup/.gitignore"
  fi
  mkdir -p "$(dirname "$TARGET/$BACKUP_DIR/$1")"
  cp -p "$TARGET/$1" "$TARGET/$BACKUP_DIR/$1"
}

put_file() {  # put_file REL: copy one file; never lose a version the kit didn't write
  local rel="$1" to="$TARGET/$1"
  if [ -L "$to" ]; then echo "$rel (a symlink)" >> "$WORK/kept"; return 0; fi
  if [ -e "$to" ] && ! cmp -s "$SRC/$rel" "$to"; then
    if [ "$rel" = "CLAUDE.md" ] && ! kit_claude_md "$to"; then echo "$rel (not the kit's)" >> "$WORK/kept"; return 0; fi
    grep -qxF -- "$rel" "$WORK/unchanged" || backup_file "$rel"
  fi
  if [ "$DRYRUN" = "1" ]; then return 0; fi
  mkdir -p "$(dirname "$to")"
  cp "$SRC/$rel" "$to"
  echo "$rel" >> "$COPIED"
}

do_cp() {  # do_cp SRC_REL  (file or dir);  honors --upgrade overlay protection + --dry-run
  local rel="$1" overlay="${2:-0}" f
  [ -e "$SRC/$rel" ] || return 0
  if [ "$overlay" = "1" ] && [ "$UPGRADE" = "1" ] && [ -e "$TARGET/$rel" ]; then
    say "  skip (overlay, kept)   $rel"; return 0
  fi
  if [ -e "$TARGET/$rel" ] && [ "$FORCE" = "0" ] && [ "$UPGRADE" = "0" ]; then
    say "  exists (use --force / --upgrade to replace)  $rel"; return 0
  fi
  (cd "$SRC" && find "$rel" -type f ! -name .DS_Store) > "$WORK/files"
  while IFS= read -r f; do put_file "$f"; done < "$WORK/files"
  if [ "$rel" = "CLAUDE.md" ] && [ -s "$WORK/kept" ]; then return 0; fi
  if [ "$DRYRUN" = "1" ]; then say "  would copy  $rel"; else say "  copied  $rel"; fi
}

say ""
say "Agentic Research Kit → $TARGET"
say "  source: $SRC"
[ "$DRYRUN" = "1" ] && say "  (dry run — no changes)"
say ""

# Kit-managed (updated by --upgrade)
do_cp "CLAUDE.md"
do_cp ".claude/agents"
do_cp ".claude/hooks"
do_cp ".claude/skills"
do_cp ".claude/settings.json"
do_cp "agent_docs/writing-workflow.md"
do_cp "agent_docs/citation-discipline.md"
do_cp "agent_docs/finding-sources.md"
do_cp "agent_docs/academic-style.md"
do_cp "agent_docs/turkish-style.md"
do_cp "agent_docs/statistics.md"
do_cp "agent_docs/reproducibility.md"
do_cp "agent_docs/peer-review.md"
do_cp "scripts"
do_cp "bench"
do_cp "VAULT.md"
do_cp "ARTIFACTS.md"
do_cp "STYLE.md" 1

# Project overlay (protected on --upgrade)
do_cp "CLAUDE.project.md" 1
do_cp "MANUSCRIPT_MAP.md" 1
do_cp "agent_docs/field" 1
do_cp "tasks" 1
do_cp "vault" 1
do_cp "artifacts" 1

# Record what was written, so uninstall.sh can tell the kit's files from yours.
if [ -s "$COPIED" ]; then
  NEW=$(sums "$TARGET" < "$COPIED")
  OLD=$(cat "$RECORD" 2>/dev/null || true)
  mkdir -p "$TARGET/.claude"
  printf '%s\n%s\n' "$NEW" "$OLD" | awk 'NF && !seen[substr($0, 67)]++' | LC_ALL=C sort -k2 > "$RECORD"
fi

# Hooks must stay executable
if [ "$DRYRUN" = "0" ] && [ -d "$TARGET/.claude/hooks" ]; then
  chmod +x "$TARGET"/.claude/hooks/*.sh 2>/dev/null || true
  chmod +x "$TARGET"/scripts/*.sh 2>/dev/null || true
fi

if [ "$GITIGNORE" = "1" ] && [ "$DRYRUN" = "0" ]; then
  GI="$TARGET/.gitignore"
  for line in "CLAUDE.md" ".claude/" "agent_docs/" "tasks/" "scripts/" "bench/" "MANUSCRIPT_MAP.md" "CLAUDE.project.md"; do
    grep -qxF "$line" "$GI" 2>/dev/null || echo "$line" >> "$GI"
  done
  # Always ignore transient state
  for line in ".hook-state/" "reports/"; do
    grep -qxF "$line" "$GI" 2>/dev/null || echo "$line" >> "$GI"
  done
  say "  updated .gitignore"
fi

if [ -s "$WORK/kept" ]; then
  say ""; say "Not replaced:"; sed 's/^/  /' "$WORK/kept"
fi
if [ -s "$WORK/backed-up" ]; then
  say ""
  if [ "$DRYRUN" = "1" ]; then say "Would be replaced, with your copy saved to .kit-backup/ first:"
  else say "Replaced, because they differ from the kit's copy. Your copies are in $BACKUP_DIR/:"; fi
  sed 's/^/  /' "$WORK/backed-up"
fi
if [ -f "$TARGET/CLAUDE.md" ] && ! kit_claude_md "$TARGET/CLAUDE.md"; then
  say ""; say "Your own CLAUDE.md is in place, so the kit's rules aren't loaded. To use them, copy the sections you want from the kit's CLAUDE.md."
fi

say ""
say "Done. Next steps:"
say "  1. Fill in MANUSCRIPT_MAP.md (thesis, contribution, target venue, sections)."
say "  2. Start a Claude Code session — session-start.sh injects your map."
say "  3. Sanity-check the hooks:  ./scripts/run-bench.sh  &&  ./scripts/doctor.sh"
say ""
