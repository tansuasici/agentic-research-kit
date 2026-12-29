#!/usr/bin/env bash
#
# skills-only.sh — the kit's skills for agents other than Claude Code
#
# Called by install.sh and uninstall.sh with --skills-only; not run directly:
#
#   skills-only.sh install   TARGET UPGRADE DRYRUN
#   skills-only.sh uninstall TARGET DRYRUN FORCE
#   skills-only.sh build     OUTDIR            (tests: the tree, before install)
#
# Writes .agents/skills/<skill>/ and .agents/kits/research-kit/, plus
# MANUSCRIPT_MAP.md when the project has none. The kit folder's VERSION holds the
# version of the installed skills, the number only. Nothing else is touched. The
# skills are built from .claude/skills at install time: paths point into
# .agents/kits/research-kit/, and the frontmatter keeps only name and description.
#
set -euo pipefail
export LC_ALL=C

SRC="$(cd "$(dirname "$0")/.." && pwd)"
KIT=".agents/kits/research-kit"
MANIFEST="$KIT/manifest"
VERSION_FILE="$KIT/VERSION"
MAP="MANUSCRIPT_MAP.md"

# Skill names that another kit also ships. They always get the prefix, so the
# result doesn't depend on which kit was installed first.
SHARED="note|retro|scorecard"
# scorecard reads a log only the SessionEnd hook writes. No hooks, no log.
EXCLUDED="scorecard"

say()  { printf '%s\n' "$1"; }
warn() { printf '%s\n' "$1" >&2; }

# ── Build ───────────────────────────────────────────────────────────────────

rewrite() {  # stdin → stdout: kit paths and prefixed skill names
  # A `/name` match eats the character after it, so two in a row need two passes.
  local name="s#(^|[^A-Za-z0-9_./-])/($SHARED)([^A-Za-z0-9_/-]|\$)#\\1/research-\\2\\3#g"
  sed -E \
    -e "s#(\./)?scripts/(note|review-resurface)\.sh#$KIT/scripts/\2.sh#g" \
    -e "s#(^|[^A-Za-z0-9_])\.claude/agents/#\1$KIT/agents/#g" \
    -e "s#(^|[^/A-Za-z0-9_-])agent_docs([/\`])#\1$KIT/agent_docs\2#g" \
    -e "s#(^|[^/A-Za-z0-9_-])CLAUDE\.md#\1$KIT/RULES.md#g" \
    -e "s#(^|[^/A-Za-z0-9_-])VAULT\.md#\1$KIT/VAULT.md#g" \
    -e "s#(^|[^/A-Za-z0-9_-])vault/_templates/#\1$KIT/vault/_templates/#g" \
    -e "s#(^|[^/A-Za-z0-9_-])tasks/reviews/_TEMPLATE\.md#\1$KIT/tasks/reviews/_TEMPLATE.md#g" \
    -e "$name" -e "$name"
}

body() { awk 'n >= 2 { print } /^---$/ && n < 2 { n++ }' "$1"; }

frontmatter() {  # frontmatter FILE NAME → name and description only, quoted for strict YAML
  printf -- '---\nname: %s\ndescription: "%s"\n---\n' "$2" \
    "$(sed -n 's/^description: *//p' "$1" | head -1 | rewrite | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

drop_paragraphs() {  # drop_paragraphs REGEX: blank-line separated blocks that match
  awk -v re="$1" 'BEGIN { RS=""; ORS="\n\n" } $0 !~ re'
}

drop_sections() {  # drop_sections REGEX: "## " sections whose heading matches
  awk -v re="$1" '/^## /{ skip = ($0 ~ re) } !skip'
}

note_block() {
  cat <<TXT

> **Skills-only install.** Read this before the steps below.
> - \`/name\` means the skill called \`name\`; start it the way your agent starts skills.
> - No kit hooks run here. Where this skill says a hook checks, blocks, or leaves a verdict in \`.hook-state/\`, that check has not happened: do it yourself, or run \`/citation-audit\` for \`\\cite\`, \`\\ref\` and DOIs. A missing verdict file is not a pass.
> - Where it names an agent (\`peer-reviewer\`, \`fact-checker\`, …), read \`$KIT/agents/<name>.md\` and run it as a subagent if you can, otherwise as a separate pass.
> - The project's own \`AGENTS.md\` rules win over this skill. If the project keeps tasks or decisions somewhere else, use that place instead of \`tasks/\`.
> - If a \`tasks/\` or \`vault/\` file named here doesn't exist, start it from the copy under \`$KIT/\`.
> - \`/research-scorecard\` needs hooks and isn't installed. Skip steps that use it.
TXT
}

build() {  # build OUTDIR
  local out="$1" f name dir rel
  mkdir -p "$out/$KIT/scripts" "$out/$KIT/agents"
  note_block > "$out/.note"

  for f in "$SRC"/.claude/skills/*/SKILL.md; do
    name=$(basename "$(dirname "$f")")
    case "|$EXCLUDED|" in *"|$name|"*) continue ;; esac
    dir="$name"
    case "|$SHARED|" in *"|$name|"*) dir="research-$name" ;; esac
    mkdir -p "$out/.agents/skills/$dir"
    {
      frontmatter "$f" "$dir"
      body "$f" | rewrite | awk -v note="$out/.note" \
        '{ print } /^# / && !done { while ((getline line < note) > 0) print line; done = 1 }'
    } > "$out/.agents/skills/$dir/SKILL.md"
  done
  rm -f "${out:?}/.note"

  {
    printf '# Research kit rules\n\n'
    printf '> The rules the kit'"'"'s skills refer to. The project'"'"'s own `AGENTS.md` wins where they conflict. No kit hooks run in a skills-only install, so every check named here is yours to do.\n\n'
    sed 1d "$SRC/CLAUDE.md" \
      | drop_sections '^## (Literature Vault|HTML Artifacts|Project Overlay)' \
      | drop_paragraphs '[.]claude/hooks/' \
      | sed -E 's/ _\(Currently: [^)]*\)_//' | rewrite
  } > "$out/$KIT/RULES.md"

  (cd "$SRC" && find agent_docs vault tasks VAULT.md -type f -name '*.md') | while IFS= read -r rel; do
    mkdir -p "$(dirname "$out/$KIT/$rel")"
    drop_sections '^## How the hooks enforce this' < "$SRC/$rel" \
      | drop_paragraphs '[.]claude/hooks/' | rewrite > "$out/$KIT/$rel"
  done
  for f in "$SRC"/.claude/agents/*.md; do
    { frontmatter "$f" "$(basename "$f" .md)"; body "$f" | rewrite; } > "$out/$KIT/agents/$(basename "$f")"
  done
  for name in note review-resurface; do
    rewrite < "$SRC/scripts/$name.sh" > "$out/$KIT/scripts/$name.sh"
    chmod +x "$out/$KIT/scripts/$name.sh"
  done
  cp "$SRC/$MAP" "$out/$MAP"
}

# ── Shared by install and uninstall ─────────────────────────────────────────

source "$SRC/scripts/lib/sums.sh"

# plan LIST NEWDIR → "path new recorded current" per path, tab-separated. A dash
# means there is no such checksum: not in the kit, not in the manifest, no file.
plan() {
  : > "$WORK/sums.new"; : > "$WORK/sums.was"
  [ -z "$2" ] || sums "$2" < "$1" > "$WORK/sums.new"
  [ ! -f "$TARGET/$MANIFEST" ] || sed '/^#/d' "$TARGET/$MANIFEST" > "$WORK/sums.was"
  sums "$TARGET" < "$1" > "$WORK/sums.cur"
  awk '
    FILENAME ~ /sums\.new$/ { new[substr($0, 67)] = substr($0, 1, 64); next }
    FILENAME ~ /sums\.was$/ { was[substr($0, 67)] = substr($0, 1, 64); next }
    FILENAME ~ /sums\.cur$/ { cur[substr($0, 67)] = substr($0, 1, 64); next }
    { printf "%s\t%s\t%s\t%s\n", $0, ($0 in new) ? new[$0] : "-", ($0 in was) ? was[$0] : "-", ($0 in cur) ? cur[$0] : "-" }
  ' "$WORK/sums.new" "$WORK/sums.was" "$WORK/sums.cur" "$1"
}

# The manifest is a file in the user's repo, so its paths are checked before use.
ours_only() {
  awk '!/^#/ { p = substr($0, 67)
    if (p ~ /(^|\/)\.\.(\/|$)/) next
    if (p == "MANUSCRIPT_MAP.md" || p ~ /^\.agents\/(skills|kits\/research-kit)\/./) print p }' "$TARGET/$MANIFEST"
}

through_symlink() {  # through_symlink PATH: PATH or a folder above it is a symlink
  local p="$1"
  while :; do
    [ -L "$TARGET/$p" ] && return 0
    case "$p" in */*) p="${p%/*}" ;; *) return 1 ;; esac
  done
}

untouched() {  # untouched PATH RECORDED CURRENT: still exactly what this kit wrote
  [ "$2" != "-" ] && [ "$2" = "$3" ] && ! through_symlink "$1"
}

check_folders() {
  local d
  for d in .agents .agents/skills .agents/kits "$KIT"; do
    if [ -L "$TARGET/$d" ]; then
      warn "skills-only: $d is a symlink, so writing there could change files elsewhere. Nothing was changed."
      exit 2
    fi
    if [ -e "$TARGET/$d" ] && [ ! -d "$TARGET/$d" ]; then
      warn "skills-only: $d exists and isn't a folder. Nothing was changed."
      exit 2
    fi
  done
}

remove_file() {  # remove_file PATH: one file, then the folders it leaves empty
  rm -f "${TARGET:?}/${1:?}"
  prune "$(dirname "$1")"
}

prune() {  # prune DIR: remove DIR and the folders above it, while they are empty
  local d="$1"
  while [ "$d" != "." ]; do
    rmdir "${TARGET:?}/${d:?}" 2>/dev/null || return 0
    d=$(dirname "$d")
  done
}

make_work() { WORK=$(mktemp -d); trap 'rm -rf "${WORK:?}"' EXIT; }

# ── Install / upgrade ───────────────────────────────────────────────────────

SKIPPED=" "
is_skipped() {  # is_skipped PATH: its skill folder is somebody else's
  case "$1" in .agents/skills/*) case "$SKIPPED" in *" ${1%/*} "*) return 0 ;; esac ;; esac
  return 1
}
keep_entry() { [ "$1" = "-" ] || printf '%s  %s\n' "$1" "$2" >> "$WORK/list"; }  # keep_entry SHA PATH

write_version() {  # write_version NUMBER RECORDED CURRENT; adds to $written
  local new
  printf '%s\n' "$1" > "$WORK/new/$VERSION_FILE"
  new=$(printf '%s\n' "$VERSION_FILE" | sums "$WORK/new" | cut -c1-64)
  if [ "$3" = "$new" ] && ! through_symlink "$VERSION_FILE"; then keep_entry "$new" "$VERSION_FILE"; return 0; fi
  if { [ -e "$TARGET/$VERSION_FILE" ] || [ -L "$TARGET/$VERSION_FILE" ]; } && ! untouched "$VERSION_FILE" "$2" "$3"; then
    warn "  kept     $VERSION_FILE (you changed it)"
    keep_entry "$2" "$VERSION_FILE"; return 0
  fi
  written=$((written + 1)); keep_entry "$new" "$VERSION_FILE"
  if [ "$DRYRUN" = "1" ]; then say "  would write  $VERSION_FILE"; return 0; fi
  cp "$WORK/new/$VERSION_FILE" "$TARGET/$VERSION_FILE"
}

install_skills() {
  local version installed rel top new was cur written=0 outdated=0 number_was="-" number_cur="-"
  version=$(sed 's/#.*//; s/[[:space:]]*$//' "$SRC/VERSION" | head -1)
  check_folders
  if [ ! -f "$TARGET/$MANIFEST" ] && [ -n "$(ls -A "$TARGET/$KIT" 2>/dev/null)" ]; then
    warn "skills-only: $KIT exists but has no manifest, so its files can't be told from yours. Nothing was changed."
    warn "Move that folder away and run this again."
    exit 2
  fi

  make_work
  mkdir "$WORK/new"; build "$WORK/new"
  printf '%s\n' "$version" > "$WORK/new/$VERSION_FILE"
  : > "$WORK/list"

  say ""
  say "Research Kit skills → $TARGET"
  [ "$DRYRUN" = "1" ] && say "  (dry run — no changes)"
  installed=$(sed -n '1s/^# research-kit //p' "$TARGET/$MANIFEST" 2>/dev/null || true)
  (cd "$WORK/new" && find . -type f | sed 's#^\./##' | sort) > "$WORK/files"
  : > "$WORK/old"
  [ -f "$TARGET/$MANIFEST" ] && ours_only > "$WORK/old"

  # A skill folder that is there but not in our manifest is somebody else's.
  for top in $(sed -n 's#^\(\.agents/skills/[^/]*\)/.*#\1#p' "$WORK/files" | sort -u); do
    [ -e "$TARGET/$top" ] || [ -L "$TARGET/$top" ] || continue
    if [ -L "$TARGET/$top" ] || ! grep -qF "$top/" "$WORK/old"; then
      warn "  skipped  $top (already there and not from this kit)"
      SKIPPED="$SKIPPED$top "
    fi
  done

  plan "$WORK/files" "$WORK/new" > "$WORK/plan"

  # First install: record everything up front, so a run that is cut short can
  # be finished or uninstalled instead of leaving files nobody owns.
  if [ "$DRYRUN" = "0" ] && [ ! -f "$TARGET/$MANIFEST" ]; then
    { echo "# research-kit $version"
      while IFS=$'\t' read -r rel new was cur; do
        is_skipped "$rel" && continue
        [ "$rel" = "$MAP" ] && { [ -e "$TARGET/$MAP" ] || [ -L "$TARGET/$MAP" ]; } && continue
        printf '%s  %s\n' "$new" "$rel"
      done < "$WORK/plan"
    } > "$WORK/first"
    mkdir -p "$TARGET/$KIT"
    cp "$WORK/first" "$TARGET/$MANIFEST"
  fi

  while IFS=$'\t' read -r rel new was cur; do
    # Which number is right depends on the other files, so it comes last.
    if [ "$rel" = "$VERSION_FILE" ]; then number_was="$was"; number_cur="$cur"; continue; fi
    is_skipped "$rel" && continue
    if [ -e "$TARGET/$rel" ] || [ -L "$TARGET/$rel" ]; then
      # The map is the user's from the moment it exists.
      if [ "$rel" = "$MAP" ]; then keep_entry "$was" "$rel"; continue; fi
      if through_symlink "$rel" || [ ! -f "$TARGET/$rel" ]; then
        warn "  kept     $rel (not a plain file any more)"
        keep_entry "$was" "$rel"; continue
      fi
      if [ "$cur" = "$new" ]; then keep_entry "$new" "$rel"; continue; fi
      if ! untouched "$rel" "$was" "$cur"; then
        warn "  kept     $rel (you changed it)"
        keep_entry "$was" "$rel"; continue
      fi
      if [ "$UPGRADE" = "0" ]; then
        outdated=$((outdated + 1)); keep_entry "$was" "$rel"; continue
      fi
    elif through_symlink "${rel%/*}"; then
      warn "  skipped  $rel (its folder is a symlink)"; continue
    fi
    written=$((written + 1)); keep_entry "$new" "$rel"
    if [ "$DRYRUN" = "1" ]; then say "  would write  $rel"; continue; fi
    mkdir -p "$(dirname "$TARGET/$rel")"
    cp "$WORK/new/$rel" "$TARGET/$rel"
  done < "$WORK/plan"

  # Files an older version installed and this one doesn't.
  grep -vxF -f "$WORK/files" "$WORK/old" > "$WORK/dropped" || true
  plan "$WORK/dropped" "" > "$WORK/plan"
  while IFS=$'\t' read -r rel new was cur; do
    [ -e "$TARGET/$rel" ] || continue
    if [ "$UPGRADE" = "0" ]; then
      outdated=$((outdated + 1)); keep_entry "$was" "$rel"
    elif ! untouched "$rel" "$was" "$cur"; then
      warn "  kept     $rel (no longer part of the kit, but you changed it)"
    elif [ "$DRYRUN" = "1" ]; then
      say "  would remove  $rel"
    else
      say "  removed  $rel (no longer part of the kit)"
      remove_file "$rel"
    fi
  done < "$WORK/plan"

  [ "$outdated" -gt 0 ] && version="${installed:-$version}"
  if [ "$outdated" -gt 0 ] && [ -z "$installed" ]; then
    keep_entry "$number_was" "$VERSION_FILE"  # older skills of an unknown version: don't guess
  else
    write_version "$version" "$number_was" "$number_cur"
  fi
  if [ "$DRYRUN" = "0" ]; then
    { echo "# research-kit $version"; sort -k2 "$WORK/list"; } > "$WORK/manifest"
    cmp -s "$WORK/manifest" "$TARGET/$MANIFEST" || cp "$WORK/manifest" "$TARGET/$MANIFEST"
    say "  $written file(s) written"
  fi
  [ "$outdated" -gt 0 ] && say "  $outdated file(s) are from version ${installed:-unknown}. Run again with --upgrade to update them."
  say ""
  say "Not included: scorecard (it reads a log that only the kit's hooks write)."
  say "Next: fill in $MAP, then ask your agent for a skill, e.g. outline or claim-check."
}

# ── Uninstall ───────────────────────────────────────────────────────────────

uninstall_skills() {
  local rel new was cur ans
  check_folders
  if [ ! -f "$TARGET/$MANIFEST" ]; then
    say "skills-only: nothing to remove, $MANIFEST isn't in $TARGET."
    return 0
  fi
  make_work
  ours_only > "$WORK/old"; : > "$WORK/remove"

  say ""
  say "Research Kit skills uninstall → $TARGET"
  [ "$DRYRUN" = "1" ] && say "  (dry run)"
  plan "$WORK/old" "" > "$WORK/plan"
  while IFS=$'\t' read -r rel new was cur; do
    [ -e "$TARGET/$rel" ] || [ -L "$TARGET/$rel" ] || continue
    if untouched "$rel" "$was" "$cur"; then
      say "  remove  $rel"; printf '%s\n' "$rel" >> "$WORK/remove"
    else
      say "  keep    $rel (you changed it)"
    fi
  done < "$WORK/plan"

  if [ "$DRYRUN" = "1" ]; then say "Dry run — nothing removed."; return 0; fi
  if [ "$FORCE" = "0" ]; then
    printf '\nProceed? [y/N] '; read -r ans || ans=""
    case "$ans" in y|Y|yes) ;; *) say "Aborted."; return 0 ;; esac
  fi
  while IFS= read -r rel; do remove_file "$rel"; done < "$WORK/remove"
  remove_file "$MANIFEST"
  say "Removed."
}

MODE="${1:-}"; TARGET="${2:-}"
[ -n "$TARGET" ] || { warn "skills-only: run install.sh --skills-only or uninstall.sh --skills-only"; exit 2; }
case "$MODE" in
  install)   UPGRADE="${3:-0}"; DRYRUN="${4:-0}"; install_skills ;;
  uninstall) DRYRUN="${3:-0}"; FORCE="${4:-0}"; uninstall_skills ;;
  build)     build "$TARGET" ;;
  *) warn "skills-only: unknown mode '$MODE'"; exit 2 ;;
esac
