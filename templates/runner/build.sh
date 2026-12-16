#!/usr/bin/env bash
# Stage: build — cheap checks, build, unit tests (BUILD_CHECKS in lib/checks.sh), with bounded fix rounds.
# Owner: factory-gates. Usage: build.sh [--max-fix-rounds N]   (default 2; answers: gates.max_fix_rounds)
# Evidence: .factory/evidence/<check>.log. Exit 0 passed (or skipped), 1 failed/blocked.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
# shellcheck source=lib/fixloop.sh
. "$R/lib/fixloop.sh"
MAX=2
while [ $# -gt 0 ]; do
  case "$1" in --max-fix-rounds) MAX="$2"; shift 2 ;; *) echo "unknown option $1" >&2; exit 2 ;; esac
done
cd "$FACTORY_WS"
record_start build
rc=0
# shellcheck disable=SC2086
gate_loop build "$MAX" $BUILD_CHECKS || rc=$?
case $rc in
  0) record_end build passed ;;
  2) record_end build blocked "$GATE_REASON" ;;
  *) record_end build failed "$GATE_REASON" ;;    # 3 infra, 4 product: report.sh classifies
esac
[ $rc -eq 0 ]
