#!/usr/bin/env bash
#
# json-parse.sh — Shared JSON parsing for Claude Code Kit hooks
#
# Usage: source this file after reading INPUT from stdin.
#
#   INPUT=$(cat)
#   HOOK_LIB="$(cd "$(dirname "$0")/lib" 2>/dev/null && pwd)"
#   source "$HOOK_LIB/json-parse.sh"
#
#   TOOL_NAME=$(parse_json_field "tool_name")
#   FILE_PATH=$(parse_json_field "file_path")
#

# matches TEXT GREP_ARGS... — true when grep finds a match in TEXT. Use this, not
#   printf TEXT | grep -q   under pipefail: grep stops at the first match, printf
#                           dies of SIGPIPE on long text, and the match reads as a miss
#   grep -q <<< TEXT        needs a temp file: when none can be written, grep never
#                           runs, and that reads as a miss too
# Either way a blocking hook would let the command through.
matches() {
  local text="$1"; shift
  (set +o pipefail; printf '%s\n' "$text" 2>/dev/null | grep "$@")
}

# drop_invalid_utf8 — stdin without bytes that are not valid UTF-8, which would make
# the JSON unreadable. Passes everything through where iconv is missing.
drop_invalid_utf8() {
  if command -v iconv >/dev/null 2>&1; then
    iconv -c -f UTF-8 -t UTF-8 2>/dev/null || true
  else
    cat
  fi
}

# emit_context EVENT TEXT — tell Claude TEXT from a hook that exits 0. EVENT is the
# event the hook runs on. At exit 0 Claude sees neither stderr nor, on tool events,
# plain stdout, and a top-level "additionalContext" key is ignored. Call it at most
# once per run: two JSON objects on stdout are not valid JSON. A hook that blocks
# (exit 2) writes its reason to stderr instead.
emit_context() {
  local body
  body=$(printf '%s' "$2" | drop_invalid_utf8 | LC_ALL=C tr -d '\000-\010\013\014\016-\037' | LC_ALL=C tr '\t\r' '  ' \
    | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g' | LC_ALL=C awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }')
  printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}}\n' "$1" "$body"
}

parse_json_field() {
  local field="$1"
  if command -v jq &>/dev/null; then
    echo "$INPUT" | jq -r "(.tool_input.${field} // .${field}) // empty" 2>/dev/null || true
  elif command -v python3 &>/dev/null; then
    echo "$INPUT" | python3 -c "import sys,json;d=json.load(sys.stdin);v=d.get('tool_input',d);print(v.get('${field}',d.get('${field}','')))" 2>/dev/null || true
  else
    echo "$INPUT" | grep -oE "\"${field}\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -1 | sed 's/.*:[[:space:]]*"//;s/"$//' || true
  fi
}
