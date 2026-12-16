#!/usr/bin/env bash
# Commit subject, scope and branch slug for deliver.sh (docs/09-delivery-and-rework.md).
# Owner: factory-delivery. bash 3.2-safe, no external tools beyond sed/tr/awk.
#
#   commit_type <kind>                       feature->feat bugfix->fix test docs refactor, else chore
#   commit_scope <repo> [multi]              multi-repo: the repo name; single repo: the top-level
#                                            dir all staged files share, else empty (no scope)
#   commit_subject <type> <scope> <summary> [max=60]
#                                            "type(scope): text", whole line <= max chars
#   branch_slug <text> [max=40]              lowercase ASCII slug, cut at a word boundary
#
# Shortening: first sentence only; lead verb to imperative (Fixed/Fixes -> Fix); drop trailing
# clauses (", so that", " because ", " so ", " via ", " by ", " when "); then trailing words;
# then dangling articles/prepositions. Never cuts mid-word, never adds "...".
# Self-test: bash lib/subject.sh --self-test

commit_type() {
  case "$1" in
    feature|feat) echo feat ;; bugfix|fix) echo fix ;; test) echo test ;; docs) echo docs ;;
    refactor) echo refactor ;; *) echo chore ;;
  esac
}

commit_scope() {  # commit_scope <repo> [multi]; reads staged files of <repo>
  local repo="$1" dirs
  if [ "${2:-}" = multi ]; then basename "$(cd "$repo" && pwd)"; return; fi
  dirs=$(git -C "$repo" diff --cached --name-only | awk -F/ 'NF > 1 {print $1} NF == 1 {print "."}' | sort -u)
  [ "$(printf '%s\n' "$dirs" | grep -c .)" -eq 1 ] && [ "$dirs" != . ] && case "$dirs" in
    src|lib|app|test|tests|pkg|internal) ;;          # too generic to be a useful scope
    *) echo "$dirs" ;;
  esac
  return 0
}

_imperative() {  # lead verb to imperative; extend the map with the project's frequent verbs
  local w="${1%% *}" rest="" v
  case "$1" in *" "*) rest=" ${1#* }" ;; esac
  case "$w" in
    Fixed|Fixes) v=Fix ;; Added|Adds) v=Add ;; Removed|Removes) v=Remove ;;
    Updated|Updates) v=Update ;; Changed|Changes) v=Change ;; Renamed|Renames) v=Rename ;;
    Handled|Handles) v=Handle ;; Returned|Returns) v=Return ;; Retried|Retries) v=Retry ;;
    Raised|Raises) v=Raise ;; Made|Makes) v=Make ;; Moved|Moves) v=Move ;;
    Implemented|Implements) v=Implement ;; Supported|Supports) v=Support ;;
    Allowed|Allows) v=Allow ;; Prevented|Prevents) v=Prevent ;; Ensured|Ensures) v=Ensure ;;
    Used|Uses) v=Use ;; Introduced|Introduces) v=Introduce ;; Replaced|Replaces) v=Replace ;;
    Improved|Improves) v=Improve ;; Refactored|Refactors) v=Refactor ;; Set|Sets) v=Set ;;
    Corrected|Corrects) v=Correct ;; Dropped|Drops) v=Drop ;; Stopped|Stops) v=Stop ;;
    *) v="$w" ;;
  esac
  printf '%s%s' "$v" "$rest"
}

commit_subject() {  # commit_subject <type> <scope> <summary> [max]
  local type="$1" scope="$2" s="$3" max="${4:-60}" prefix c budget
  prefix="$type${scope:+($scope)}: "
  budget=$((max - ${#prefix}))
  s=$(printf '%s' "$s" | tr '\n' ' ' | sed -E 's/^[[:space:]]+//; s/\[[^]]*\][[:space:]]*//g; s/[[:space:]]+/ /g')
  s=$(printf '%s' "$s" | sed -E 's/([.!?])[[:space:]].*$/\1/; s/[.!?]+$//; s/[[:space:]]+$//')
  s=$(_imperative "$s")
  for c in ', so that' ' so that' ' because ' ', which' ' so ' ' via ' ' by ' ' when ' ' if '; do
    [ ${#s} -le "$budget" ] && break
    case "$s" in *"$c"*) s="${s%%"$c"*}" ;; esac
  done
  while [ ${#s} -gt "$budget" ] && [ "${s% *}" != "$s" ]; do s="${s% *}"; done
  while [ "${s% *}" != "$s" ]; do
    case "${s##* }" in
      a|an|the|to|of|for|in|on|with|and|or|by|at|from|into|when|if|so|that|is|are) s="${s% *}" ;;
      *) break ;;
    esac
  done
  s="${s%,}"
  # Conventional Commits: lower-case first letter after the prefix
  printf '%s%s%s\n' "$prefix" "$(printf '%s' "${s:0:1}" | tr '[:upper:]' '[:lower:]')" "${s:1}"
}

branch_slug() {  # branch_slug <text> [max]
  local s max="${2:-40}"
  s=$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')
  while [ ${#s} -gt "$max" ] && [ "${s%-*}" != "$s" ]; do s="${s%-*}"; done
  printf '%s\n' "${s:0:$max}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = --self-test ]; then
  rc=0
  check() {  # check <got> <want>
    local n=${#1}
    if [ "$1" = "$2" ] && [ "$n" -le 60 ]; then echo "ok   ($n) $1"; else echo "FAIL ($n) got '$1' want '$2'"; rc=1; fi
  }
  check "$(commit_subject fix api 'Fixed the retry loop in the settings loader so that the first call after startup returns the configured value. More text.')" \
        "fix(api): fix the retry loop in the settings loader"
  check "$(commit_subject feat orders-client 'Adds pagination support to the orders client list call because large accounts time out')" \
        "feat(orders-client): add pagination support to the orders"
  check "$(commit_subject fix '' '[ORD-12] Handle empty input in word_count by returning zero instead of raising an IndexError on blank strings.')" \
        "fix: handle empty input in word_count"
  check "$(commit_subject docs '' 'Update README.')" "docs: update README"
  check "$(branch_slug 'Handle empty input in word_count by returning zero')" "handle-empty-input-in-word-count-by"
  exit $rc
fi
