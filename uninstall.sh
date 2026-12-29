#!/usr/bin/env bash
#
# uninstall.sh — remove Agentic Research Kit from a manuscript project
#
# Removes a file only while it is still what the kit installed. Your own files,
# and kit files you edited, are kept and listed.
#
#   bash uninstall.sh [TARGET_DIR] [flags]
#
# Flags:
#   --dry-run        Show what would be removed; change nothing
#   --keep-reviews   Preserve tasks/ (reviews, decisions, todo)
#   --keep-project   Preserve overlay (CLAUDE.project.md, MANUSCRIPT_MAP.md, STYLE.md, agent_docs/field,
#                    vault/, artifacts/)
#   --force          Remove without confirmation
#   --skills-only    Remove what install.sh --skills-only added, except files you changed
#
set -euo pipefail

TARGET="$PWD"; DRYRUN=0; KEEP_REVIEWS=0; KEEP_PROJECT=0; FORCE=0; SKILLS_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRYRUN=1; shift ;;
    --keep-reviews) KEEP_REVIEWS=1; shift ;;
    --keep-project) KEEP_PROJECT=1; shift ;;
    --force) FORCE=1; shift ;;
    --skills-only) SKILLS_ONLY=1; shift ;;
    -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "Unknown flag: $1" >&2; exit 2 ;;
    *) TARGET="$1"; shift ;;
  esac
done

if [ "$SKILLS_ONLY" = "1" ]; then
  exec bash "$(cd "$(dirname "$0")" && pwd)/scripts/skills-only.sh" uninstall "$TARGET" "$DRYRUN" "$FORCE"
fi

# A skills-only project has none of the folders removed below from this kit, so
# its scripts/ or tasks/ would be the user's own.
if [ -f "$TARGET/.agents/kits/research-kit/manifest" ] && [ ! -e "$TARGET/.claude/hooks/citation-gate.sh" ]; then
  echo "uninstall: this folder has only the kit's skills. Nothing was removed." >&2
  echo "Run this again with --skills-only to remove them." >&2
  exit 2
fi

# Another Agentic kit uses the same paths for its hooks, agents and skills.
# Removing them here could switch that kit's checks off.
# Each kit is two files only it ships, as in install.sh.
for pair in MARKETING_MAP.md:.claude/hooks/claim-scan.sh DESIGN_MAP.md:.claude/hooks/motion-gate.sh .claude/hooks/secret-scan.sh:.claude/hooks/commit-gate.sh; do
  mark="${pair%%:*}"; hook="${pair#*:}"
  [ -e "$TARGET/$mark" ] && [ -e "$TARGET/$hook" ] || continue
  echo "uninstall: this folder also has another Agentic kit ($mark and $hook). Nothing was removed." >&2
  echo "Both kits use CLAUDE.md and the same hook folders, so this would delete that kit's rules and hooks too." >&2
  echo "To remove this kit and keep the other: move $mark out of the folder, rerun this with --keep-project --keep-reviews, put $mark back (make its folder again if this removed it), then rerun the other kit's install.sh with --force (the Code kit's with --upgrade) to restore its files." >&2
  exit 2
done

KIT_MANAGED=(
  "CLAUDE.md"
  ".claude/agents" ".claude/hooks" ".claude/skills" ".claude/settings.json"
  "agent_docs/writing-workflow.md" "agent_docs/citation-discipline.md"
  "agent_docs/finding-sources.md"
  "agent_docs/academic-style.md" "agent_docs/turkish-style.md" "agent_docs/statistics.md"
  "agent_docs/reproducibility.md" "agent_docs/peer-review.md"
  "scripts" "bench" "VAULT.md" "ARTIFACTS.md"
)
OVERLAY=( "CLAUDE.project.md" "MANUSCRIPT_MAP.md" "STYLE.md" "agent_docs/field" "vault" "artifacts" )
REVIEWS=( "tasks" )

to_remove=( "${KIT_MANAGED[@]}" )
[ "$KEEP_PROJECT" = "0" ] && to_remove+=( "${OVERLAY[@]}" )
[ "$KEEP_REVIEWS" = "0" ] && to_remove+=( "${REVIEWS[@]}" )

echo ""
echo "Agentic Research Kit uninstall → $TARGET"
[ "$DRYRUN" = "1" ] && echo "  (dry run)"
echo ""
SRC="$(cd "$(dirname "$0")" && pwd)"
source "$SRC/scripts/lib/sums.sh"
RECORD="$TARGET/.claude/research-kit.sha256"
WORK=$(mktemp -d); trap 'rm -rf "${WORK:?}"' EXIT

through_symlink() {
  local p="$1"
  while :; do
    [ -L "$TARGET/$p" ] && return 0
    case "$p" in */*) p="${p%/*}" ;; *) return 1 ;; esac
  done
}

# Candidates: what install.sh recorded, plus this version's own files and those
# of 0.1.7 and older, which kept no record. Only under the paths listed above.
: > "$WORK/record"
for f in "$RECORD" "$SRC/.kit-released.sha256"; do
  if [ -f "$f" ]; then cat "$f" >> "$WORK/record"; fi
done
{ cut -c67- "$WORK/record"; (cd "$SRC" && find "${to_remove[@]}" -type f 2>/dev/null || true); } | sort -u > "$WORK/all"
printf '%s\n' "${to_remove[@]}" > "$WORK/roots"
awk 'NR == FNR { root[$0]; next }
  /(^|\/)\.\.(\/|$)/ { next }
  { for (r in root) if ($0 == r || index($0, r "/") == 1) { print; next } }' "$WORK/roots" "$WORK/all" > "$WORK/paths"
sums "$TARGET" < "$WORK/paths" > "$WORK/current"
{ cat "$WORK/record"; sums "$SRC" < "$WORK/paths"; } > "$WORK/kit"
awk 'NR == FNR { kit[$0]; next } { print (($0 in kit) ? "remove" : "keep") "\t" substr($0, 67) }' "$WORK/kit" "$WORK/current" > "$WORK/plan"

: > "$WORK/remove"; kept=0
while IFS=$'\t' read -r what rel; do
  if [ "$what" = "remove" ] && ! through_symlink "$rel"; then
    echo "  remove  $rel"; printf '%s\n' "$rel" >> "$WORK/remove"
  else
    echo "  keep    $rel (yours, or changed since the kit installed it)"; kept=$((kept + 1))
  fi
done < "$WORK/plan"
# Written by the hooks while they ran.
for rel in .hook-state reports/session-audit.log; do
  if [ -e "$TARGET/$rel" ] && ! through_symlink "$rel"; then echo "  remove  $rel"; fi
done

if [ "$DRYRUN" = "1" ]; then echo ""; echo "Dry run — nothing removed."; exit 0; fi
if [ "$FORCE" = "0" ]; then
  printf "\nProceed? [y/N] "; read -r ans
  case "$ans" in y|Y|yes) ;; *) echo "Aborted."; exit 0 ;; esac
fi
while IFS= read -r rel; do
  rm -f "${TARGET:?}/${rel:?}"
  d="$rel"
  while case "$d" in */*) true ;; *) false ;; esac; do
    d="${d%/*}"; rmdir "${TARGET:?}/${d:?}" 2>/dev/null || break
  done
done < "$WORK/remove"
[ -L "$TARGET/.hook-state" ] || rm -rf "${TARGET:?}/.hook-state"
through_symlink reports/session-audit.log || rm -f "${TARGET:?}/reports/session-audit.log"
through_symlink .claude/research-kit.sha256 || rm -f "${RECORD:?}"
for d in reports .claude; do rmdir "${TARGET:?}/$d" 2>/dev/null || true; done
echo ""
echo "Removed."
if [ "$kept" -gt 0 ]; then echo "$kept file(s) kept, listed above. Delete them yourself if you don't need them."; fi
if grep -q 'hooks/citation-gate\.sh' "$TARGET/.claude/settings.json" 2>/dev/null; then
  echo "Your .claude/settings.json still runs the kit's hooks. Remove those entries from it."
fi
