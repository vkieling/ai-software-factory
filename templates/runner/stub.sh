#!/usr/bin/env bash
# Stage: __STAGE__ — placeholder created by factory-runner so the pipeline runs end to end.
# The real script comes from __OWNER__ (see skills/CONVENTIONS.md "Phases", stage-script owner).
# Install: sed -e 's/__STAGE__/<stage>/g' -e 's/__OWNER__/<skill>/g' stub.sh > <factory>/runner/<stage>.sh
# Arguments (e.g. --max-fix-rounds N) are accepted and ignored.
set -euo pipefail
R="$(cd "$(dirname "$0")" && pwd)"
export FACTORY_WS="${FACTORY_WS:-$PWD}"
cd "$FACTORY_WS"
# shellcheck source=lib/record.sh
. "$R/lib/record.sh"
REC_STATUS=skipped REC_REASON="stub: written by __OWNER__"
record_trap __STAGE__
echo "TODO(__OWNER__): __STAGE__ not implemented yet; recorded as skipped"
if [ "__STAGE__" = report ]; then rm -f .factory/owner; fi   # report always runs and frees the workspace
exit 0
