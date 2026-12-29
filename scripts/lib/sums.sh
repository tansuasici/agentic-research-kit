#!/usr/bin/env bash
#
# sums.sh — file checksums, sourced by install.sh, uninstall.sh and skills-only.sh
#

sums() {  # sums DIR < paths → "sha256  path" for those that are files, in one pass
  (cd "$1" && while IFS= read -r p; do [ -f "$p" ] && printf '%s\0' "$p"; done \
    | if command -v sha256sum >/dev/null 2>&1; then xargs -0 sha256sum; else xargs -0 shasum -a 256; fi) 2>/dev/null || true
}
