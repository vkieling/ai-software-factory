#!/usr/bin/env bash
# redact: stdin -> stdout. Masks the values of the factory secrets and common token patterns.
# Usage: source "<factory>/runner/lib/redact.sh"; some_cmd 2>&1 | redact >log
# Every script that writes or copies logs pipes them through this. See docs/13-security.md.
# Add project secrets (registry, device farm) to REDACT_VARS, e.g. REDACT_VARS="NPM_TOKEN".
redact() {
  local args name val
  args=""
  for name in TRACKER_TOKEN GIT_READ_TOKEN GIT_BOT_TOKEN MODEL_API_KEY ${REDACT_VARS:-}; do
    val="${!name:-}"
    [ "${#val}" -ge 4 ] || continue            # skip unset or trivially short values
    val=$(printf '%s' "$val" | sed 's/[][\.*^$/&|+?(){}]/\\&/g')
    args="$args -e s|$val|[redacted:$name]|g"
  done
  # shellcheck disable=SC2086  # $args is a list of -e expressions without spaces
  sed -E $args \
    -e 's/gh[pousr]_[A-Za-z0-9]{20,}/[redacted]/g' \
    -e 's/github_pat_[A-Za-z0-9_]{20,}/[redacted]/g' \
    -e 's/glpat-[A-Za-z0-9_-]{20,}/[redacted]/g' \
    -e 's/xox[abprs]-[A-Za-z0-9-]{10,}/[redacted]/g' \
    -e 's/sk-[A-Za-z0-9_-]{20,}/[redacted]/g' \
    -e 's#(https?://)[^/@[:space:]]+:[^/@[:space:]]+@#\1[redacted]@#g' \
    -e '/-----BEGIN [A-Z ]*PRIVATE KEY-----/,/-----END [A-Z ]*PRIVATE KEY-----/c\
[redacted private key]'
}
