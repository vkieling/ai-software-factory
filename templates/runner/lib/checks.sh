#!/usr/bin/env bash
# Gate checks, one function per check. One implementation shared by build.sh, verify.sh,
# bin/factory-check and people (docs/07-quality-gates.md). Owner: factory-gates.
#
# Every check_<name>:
#   - writes its full output to .factory/evidence/<name>.log
#   - prints one summary line: "<name>: pass|FAIL|INFRA — <first error> (log: <path>)"
#   - returns 0 pass, 1 fail (agent can fix), 3 infra (missing tool, network, disk: no fix round)
#
# Generic helpers live above the PROJECT section; replace the PROJECT section with the project's
# real commands (factory-gates step 5). bash 3.2-safe. Needs git; check_result needs python3
# with PyYAML (jsonschema optional).
#
# Environment:
#   FACTORY_WS        workspace root (answers: runner.workspace); default $PWD
#   FACTORY_REPOS     repo dirs relative to FACTORY_WS; default: "." if FACTORY_WS is a git repo
#                     (in-repo factory), else every direct subdir with a .git
#   FACTORY_BASE_REF  what the agent's changes are compared to; default HEAD (the agent never commits)
#   FACTORY_EXCLUDE   paths never checked or delivered; default ".factory .opencode .claude
#                     AGENTS.md factory" (in-repo: the factory folder and copied configs).
#                     Untracked build output the repo's .gitignore misses (Python: __pycache__
#                     *.egg-info .pytest_cache; Node: node_modules dist coverage) belongs in
#                     each repo's .git/info/exclude (prepare) or here, else it counts as changed.
#   TICKET_RE         ticket-key regex for hygiene (from assess.tracker)
#   HOST_RE           internal host regex for hygiene (optional)
#
# Self-test: bash lib/checks.sh --self-test

_CHK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FACTORY_HOME="${FACTORY_HOME:-$(cd "$_CHK_DIR/../.." && pwd)}"
# shellcheck source=/dev/null
[ -f "$_CHK_DIR/redact.sh" ] && . "$_CHK_DIR/redact.sh"
command -v redact >/dev/null 2>&1 || redact() { cat; }

: "${FACTORY_WS:=$PWD}"
: "${FACTORY_BASE_REF:=HEAD}"
: "${FACTORY_EXCLUDE:=.factory .opencode .claude AGENTS.md factory}"
: "${TICKET_RE:=}"   # from assess.tracker, e.g. '(ORD|PAY)-[0-9]+' or 'GH-[0-9]+'; empty = skip.
                       # Name the project keys: a generic [A-Z]+-[0-9]+ also matches UTF-8, SHA-256.
: "${HOST_RE:=}"                             # e.g. '\.corp\.example\.com'
EVID="$FACTORY_WS/.factory/evidence"

# Secrets in added lines and file names. Shared with deliver.sh. Realistic token lengths, so
# placeholders like "ghp_xxx" in docs don't trigger.
SECRET_RE='-----BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|glpat-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|https?://[^/[:space:]:@]+:[^/[:space:]@]+@'
HISTORY_RE='previously|was changed to|no longer|used to be|(added|removed|changed) (in|for|by) (ticket|PR|MR)'

# ---------------------------------------------------------------- generic helpers

factory_repos() {
  if [ -n "${FACTORY_REPOS:-}" ]; then printf '%s\n' $FACTORY_REPOS; return; fi
  if [ -e "$FACTORY_WS/.git" ]; then echo .; return; fi
  local d
  for d in "$FACTORY_WS"/*/; do [ -e "$d.git" ] && basename "$d"; done
}

_excluded() {  # _excluded <path>: true if the path is under an excluded path
  local x
  for x in $FACTORY_EXCLUDE; do
    case "$1" in "$x"|"$x"/*|*/"$x"|*/"$x"/*) return 0 ;; esac   # any path component
  done
  return 1
}

changed_files() {  # changed_files <repo> [path-regex]: changed + untracked files vs base
  local repo="$1" re="${2:-.}" f
  {
    git -C "$FACTORY_WS/$repo" diff --name-only --diff-filter=ACMR "$FACTORY_BASE_REF" --
    git -C "$FACTORY_WS/$repo" ls-files --others --exclude-standard
  } | sort -u | while IFS= read -r f; do
    _excluded "$f" || printf '%s\n' "$f"
  done | grep -E -- "$re" || true
}

changed_lines() {  # changed_lines <repo>: "<file>:<line>" for every added/changed line
  local repo="$1" f n
  changed_files "$repo" | while IFS= read -r f; do
    if git -C "$FACTORY_WS/$repo" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      git -C "$FACTORY_WS/$repo" diff -U0 "$FACTORY_BASE_REF" -- "$f" \
        | sed -nE 's/^@@ [^+]*\+([0-9]+)(,([0-9]+))? @@.*/\1 \3/p' \
        | awk -v f="$f" '{n = ($2 == "") ? 1 : $2; for (i = 0; i < n; i++) print f ":" $1 + i}'
    else
      n=$(wc -l <"$FACTORY_WS/$repo/$f" 2>/dev/null || echo 0)
      awk -v f="$f" -v n="$n" 'BEGIN {for (i = 1; i <= n + 1; i++) print f ":" i}'
    fi
  done
}

filter_changed() {  # filter_changed <repo>: keep "path:line:..." findings (stdin) on changed lines
  # Works for any linter with a "path:line[:col]: message" format: ruff --output-format concise,
  # flake8, mypy, eslint -f unix, golangci-lint --out-format line-number, ktlint, clang-tidy.
  local repo="$1" abs tmp
  abs="$(cd "$FACTORY_WS/$repo" && pwd)"
  tmp=$(mktemp)
  changed_lines "$repo" >"$tmp"
  sed -e "s#^$abs/##" -e 's#^\./##' | awk -F: -v keep="$tmp" '
    BEGIN { while ((getline l < keep) > 0) ok[l] = 1 }
    NF >= 2 && ($1 ":" $2) in ok'
  rm -f "$tmp"
}

lint_changed() {  # lint_changed <repo> <path-regex> <linter cmd...>: lint changed files, keep
  # findings on changed lines (from git diff -U0). Prints findings; 0 none, 1 findings, 3 infra.
  local repo="$1" re="$2" files rc=0 out; shift 2
  files=$(changed_files "$repo" "$re")
  [ -z "$files" ] && return 0
  command -v "$1" >/dev/null 2>&1 || { echo "factory: missing tool: $1"; return 3; }
  # shellcheck disable=SC2086
  out=$(cd "$FACTORY_WS/$repo" && "$@" $files 2>&1) || rc=$?
  [ "$rc" -eq 127 ] && { printf '%s\n' "$out"; return 3; }
  out=$(printf '%s\n' "$out" | filter_changed "$repo")
  [ -z "$out" ] && return 0
  printf '%s\n' "$out"
  return 1
}

run_cmd() {  # run_cmd <repo> <cmd...>: run a command in a repo; 127 / missing tool -> rc 3
  local repo="$1" rc=0; shift
  if ! command -v "$1" >/dev/null 2>&1; then echo "factory: missing tool: $1"; return 3; fi
  (cd "$FACTORY_WS/$repo" && "$@") 2>&1 || rc=$?
  [ "$rc" -eq 127 ] && return 3
  return "$rc"
}

is_infra_failure() {  # is_infra_failure <log>: environment problem, not the agent's change
  grep -qiE 'factory: missing tool|command not found|not installed|No module named (pip|pytest)|no space left|connection (refused|reset|timed out)|could not resolve host|Temporary failure in name resolution|TLS handshake timeout|runner (lost|system failure)|emulator.*(failed to boot|offline)|ENOSPC|EAI_AGAIN|npx canceled due to missing packages|Failed to connect|Couldn.t connect' "$1" 2>/dev/null
}

failing_tests() {  # failing_tests <junit.xml>...: "class::name" of failed or errored test cases
  [ $# -gt 0 ] || return 0
  python3 - "$@" <<'PY' 2>/dev/null || true
import sys, xml.etree.ElementTree as ET
for p in sys.argv[1:]:
    try:
        root = ET.parse(p).getroot()
    except Exception:
        continue
    for tc in root.iter("testcase"):
        if tc.find("failure") is not None or tc.find("error") is not None:
            print(f'{tc.get("classname", "")}::{tc.get("name", "")}')
PY
}

_check() {  # _check <name> <function> [args]: log, summary line, normalised return code
  local name="$1" fn="$2" log rc=0 first="" word; shift 2
  mkdir -p "$EVID"; log="$EVID/$name.log"
  "$fn" "$@" >"$log" 2>&1 || rc=$?
  [ "$rc" -eq 127 ] && rc=3
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ] && is_infra_failure "$log"; then rc=3; fi
  case "$rc" in 0) word=pass ;; 3) word=INFRA ;; *) word=FAIL; rc=1 ;; esac
  [ "$rc" -ne 0 ] && first=$(grep -m1 -iE 'error|fail|missing|stale|secret|ticket|^[^:]+:[0-9]+:' "$log" | cut -c1-160 | redact)
  printf '%s: %s%s (log: %s)\n' "$name" "$word" "${first:+ — $first}" "${log#"$FACTORY_WS"/}"
  return "$rc"
}

# ---------------------------------------------------------------- generic checks

_hits() {  # _hits <label> <grep flags> <regex>: grep $added; print redacted hits; 1 if any
  local out
  out=$(printf '%s\n' "$added" | grep -n "$2" -- "$3") || return 0
  printf '%s\n' "$out" | redact | sed "s#^#$1: #"
  return 1
}

_hygiene() {
  local r f rc=0 added removed name
  for r in $(factory_repos); do
    added=$(git -C "$FACTORY_WS/$r" diff -U0 "$FACTORY_BASE_REF" -- . | grep -E '^\+[^+]' || true)
    for f in $(changed_files "$r"); do  # untracked files count as fully added
      git -C "$FACTORY_WS/$r" ls-files --error-unmatch -- "$f" >/dev/null 2>&1 \
        || added="$added
$(sed 's/^/+/' "$FACTORY_WS/$r/$f" 2>/dev/null)"
    done
    [ -n "$TICKET_RE" ] && { _hits "$r: ticket key" -E "$TICKET_RE" || rc=1; }
    _hits "$r: history note" -iE "$HISTORY_RE" || rc=1
    _hits "$r: secret" -E "$SECRET_RE" || rc=1
    [ -n "$HOST_RE" ] && { _hits "$r: internal host" -E "$HOST_RE" || rc=1; }
    # Stale references: names whose definition was removed and not re-added, still used.
    removed=$(git -C "$FACTORY_WS/$r" diff -U0 "$FACTORY_BASE_REF" -- . \
      | sed -nE 's/^-[[:space:]]*(export[[:space:]]+)?(public[[:space:]]+|private[[:space:]]+|static[[:space:]]+|async[[:space:]]+)*(def|class|function|func|fun|interface|struct|enum|const|let|var)[[:space:]]+([A-Za-z_][A-Za-z0-9_]*).*/\4/p' | sort -u)
    for name in $removed; do
      printf '%s\n' "$added" | grep -qE "(def|class|function|func|fun|interface|struct|enum|const|let|var)[[:space:]]+$name([^A-Za-z0-9_]|$)" && continue
      if git -C "$FACTORY_WS/$r" grep -nw -e "$name" -- . ':!*.lock' 2>/dev/null | head -5 | sed "s#^#$r: stale reference to $name: #" | grep .; then rc=1; fi
    done
  done
  return "$rc"
}
check_hygiene() { _check hygiene _hygiene; }

# Validates .factory/result.yaml against schema/result-file.schema.yaml and the common.md rules.
# This is the validator `factory-check result` runs; deliver.sh runs the same function.
_result() {
  python3 - "$FACTORY_WS/.factory/result.yaml" "$FACTORY_HOME/schema/result-file.schema.yaml" \
    "$FACTORY_WS/.factory/threads.json" <<'PY'
import json, os, re, sys
try:
    import yaml
except ImportError:
    print("factory: missing tool: PyYAML (pip install pyyaml)"); sys.exit(3)
path, schema_path, threads_path = sys.argv[1:4]
if not os.path.exists(path):
    print(f"error: {path} missing; write it, also when you stop early"); sys.exit(1)
try:
    d = yaml.safe_load(open(path))
except yaml.YAMLError as e:
    print(f"error: result.yaml is not valid YAML: {e}"); sys.exit(1)
errs = []
if not isinstance(d, dict):
    print("error: result.yaml must be a mapping"); sys.exit(1)
schema = yaml.safe_load(open(schema_path)) if os.path.exists(schema_path) else None
if schema:
    try:
        import jsonschema
        for e in jsonschema.Draft202012Validator(schema).iter_errors(d):
            errs.append(f"{'/'.join(map(str, e.path)) or '(root)'}: {e.message}")
    except ImportError:  # minimal fallback: required keys, unknown keys, enums
        props = schema.get("properties", {})
        errs += [f"missing: {k}" for k in schema.get("required", []) if k not in d]
        errs += [f"unknown key: {k}" for k in d if k not in props]
        for k, p in props.items():
            if k in d and "enum" in p and d[k] not in p["enum"]:
                errs.append(f"{k}: {d[k]!r} not in {p['enum']}")
else:
    errs.append(f"schema not found: {schema_path}")
summary = str(d.get("summary") or "")
first = re.split(r"(?<=[.!?])\s", summary.strip(), maxsplit=1)[0].rstrip(".")
if len(first) > 72:
    errs.append(f"summary: first sentence is {len(first)} chars; keep it under about 60 (commit subject)")
texts = [summary] + [str(r.get("reply", "")) for r in d.get("review_responses") or [] if isinstance(r, dict)]
if any(".factory/" in t for t in texts):
    errs.append("summary/replies mention .factory/ files; reviewers can't see them")
if d.get("status") == "blocked" and not d.get("blocked_reason"):
    errs.append("blocked_reason: required when status is blocked")
if os.path.exists(threads_path):  # rework: one response per thread
    t = json.load(open(threads_path))
    ids = {str(x.get("thread")) for x in (t if isinstance(t, list) else t.get("threads", []))}
    got = {str(r.get("thread")) for r in d.get("review_responses") or [] if isinstance(r, dict)}
    if ids - got:
        errs.append(f"review_responses: missing threads {sorted(ids - got)}")
for e in errs:
    print("error:", e)
print("result.yaml ok" if not errs else f"{len(errs)} problem(s)")
sys.exit(1 if errs else 0)
PY
}
check_result() { _check result _result; }

# ---------------------------------------------------------------- PROJECT section
# Replace these with the project's real commands (from assess/gates answers). Keep one function
# per check and the _check wrapper. Multi-repo: loop over $(factory_repos) or name repos.

_format() {  # auto-fix changed files; never fails the gate
  local r files
  for r in $(factory_repos); do
    files=$(changed_files "$r" '\.py$')
    [ -z "$files" ] && continue
    # shellcheck disable=SC2086
    run_cmd "$r" ruff format $files || true            # e.g. prettier --write, git clang-format
  done
  return 0
}
check_format() { _check format _format; }

_lint() {
  local r rc=0 one
  for r in $(factory_repos); do
    one=0; lint_changed "$r" '\.py$' ruff check --output-format concise || one=$?
    # JS/TS: lint_changed "$r" '\.(js|ts|tsx)$' npx eslint -f unix
    [ "$one" -gt "$rc" ] && rc=$one
  done
  return "$rc"
}
check_lint() { _check lint _lint; }

# Per-repo commands: name repos in a case when they differ (multi-repo), e.g.
#   case "$r" in orders-api) run_cmd "$r" npm ci ;; orders-client) run_cmd "$r" python3 -m pip install -q -e . ;; esac
# Node: call tools with `npx --no-install <tool>` so a missing package fails fast (infra) instead
# of downloading at run time.
_each() {  # _each <cmd...>: run in every repo; worst return code wins (3 infra > 1 fail)
  local r one rc=0
  for r in $(factory_repos); do
    one=0; run_cmd "$r" "$@" || one=$?
    [ "$one" -eq 3 ] && rc=3
    [ "$one" -ne 0 ] && [ "$rc" -eq 0 ] && rc=1
  done
  return "$rc"
}
_build() { _each python3 -m pip install -q -e '.[dev]'; }   # interpreted: install = build
check_build() { _check build _build; }

_unit() { _each python3 -m pytest -q -m "not slow" --junitxml="$EVID/unit.xml"; }   # multi-repo: one xml per repo
check_unit() { _check unit _unit; }

_slow() { _each python3 -m pytest -q -m slow --junitxml="$EVID/slow.xml"; }
check_slow() { _check slow _slow; }

# Checks that run in verify.sh. Empty = no slow suites; verify.sh records "skipped".
VERIFY_CHECKS="${VERIFY_CHECKS-slow}"
BUILD_CHECKS="${BUILD_CHECKS-format hygiene lint build unit}"
# Checks a failure may be compared on base for (diff-based checks can't fail on base).
BASE_CHECKABLE="${BASE_CHECKABLE-build unit slow}"
# Checks that only report (failing on main; see setup/gates.md).
ADVISORY_CHECKS="${ADVISORY_CHECKS-}"

# ---------------------------------------------------------------- self-test

_checks_self_test() {
  local t rc=0 out
  t=$(mktemp -d)
  (
    set -e
    cd "$t"; git init -q; git config user.email t@t; git config user.name t
    printf 'def keep():\n    return 1\n\n\ndef gone():\n    return 2\n' >a.py
    printf 'from a import gone\n' >b.py
    git add .; git commit -qm init
    printf 'def keep():\n    return 10\n\n\n' >a.py          # line 2 changed, gone() removed
    printf 'x = 1  # see PROJ-123\n' >new.py
    printf 'token = "ghp_%s"\n' "abcdefghijklmnopqrstuvwxyz0123456789" >>new.py
    mkdir -p .factory; echo .factory >>.git/info/exclude
  ) || { echo "self-test setup failed"; return 1; }
  export FACTORY_WS="$t" FACTORY_REPOS=. EVID="$t/.factory/evidence" TICKET_RE='PROJ-[0-9]+'

  out=$(printf 'a.py:1:1: E1 old line\na.py:2:5: E2 changed line\n./new.py:2:1: E3 new file\nb.py:1:1: E4 untouched\n' | filter_changed .)
  [ "$out" = "$(printf 'a.py:2:5: E2 changed line\nnew.py:2:1: E3 new file')" ] \
    && echo "ok   filter_changed keeps only changed lines" || { echo "FAIL filter_changed: $out"; rc=1; }

  check_hygiene >/dev/null && { echo "FAIL hygiene passed"; rc=1; }
  grep -q 'ticket key' "$EVID/hygiene.log" && echo "ok   hygiene: ticket key" || { echo "FAIL hygiene: ticket key"; rc=1; }
  grep -q 'secret' "$EVID/hygiene.log" && echo "ok   hygiene: 36-char ghp_ token" || { echo "FAIL hygiene: token"; rc=1; }
  if [ -f "$_CHK_DIR/redact.sh" ] && grep -q 'ghp_abc' "$EVID/hygiene.log"; then echo "FAIL hygiene log not redacted"; rc=1; fi
  grep -q 'stale reference to gone' "$EVID/hygiene.log" && echo "ok   hygiene: stale reference" || { echo "FAIL hygiene: stale"; rc=1; }

  ( cd "$t" && git stash -q -u ) && printf 'def keep():\n    return 3\n' >"$t/c.py"
  check_hygiene >/dev/null && echo "ok   hygiene: clean change passes" || { echo "FAIL hygiene on clean change"; cat "$EVID/hygiene.log"; rc=1; }
  ( cd "$t" && rm c.py && git stash pop -q )

  _nolint() { lint_changed . '\.py$' no-such-linter-xyz; }
  _check lint _nolint >/dev/null; [ $? -eq 3 ] && echo "ok   missing tool = infra (rc 3)" || { echo "FAIL missing tool"; rc=1; }

  printf 'npm error npx canceled due to missing packages and no YES option: ["eslint"]\n' >"$t/npx.log"
  printf 'curl: (7) Failed to connect to registry port 443\n' >"$t/curl.log"
  is_infra_failure "$t/npx.log" && is_infra_failure "$t/curl.log" && echo "ok   npx/curl connection errors = infra" || { echo "FAIL infra patterns"; rc=1; }
  mkdir -p "$t/pkg/__pycache__"; echo x >"$t/pkg/__pycache__/m.pyc"
  FACTORY_EXCLUDE="$FACTORY_EXCLUDE __pycache__" changed_files . | grep -q pycache && { echo "FAIL nested exclude"; rc=1; } || echo "ok   nested __pycache__ excluded"
  rm -rf "$t/pkg"

  if python3 -c 'import yaml' 2>/dev/null; then
    local sd=""
    # installed: <factory>/runner/lib -> <factory>/schema; blueprint: templates/runner/lib -> templates
    for d in "$_CHK_DIR/../../schema" "$_CHK_DIR/../.."; do
      [ -f "$d/result-file.schema.yaml" ] && [ -f "$d/result-file.example.yaml" ] && { sd="$d"; break; }
    done
    FACTORY_HOME="$t/home"; mkdir -p "$FACTORY_HOME/schema"
    if [ -n "$sd" ]; then
      cp "$sd/result-file.schema.yaml" "$FACTORY_HOME/schema/"
      cp "$sd/result-file.example.yaml" "$t/.factory/result.yaml"
      check_result >/dev/null && echo "ok   result: example validates" || { echo "FAIL result: example"; cat "$EVID/result.log"; rc=1; }
      printf 'status: blocked\nsummary: See .factory/plan.md\nrepos_changed: []\nverification: []\nblocked_reason: ""\n' >"$t/.factory/result.yaml"
      check_result >/dev/null; [ $? -eq 1 ] && echo "ok   result: bad file rejected" || { echo "FAIL result: bad file"; rc=1; }
    else
      echo "skip result checks (schema not found from $_CHK_DIR)"
    fi
  else
    echo "skip result checks (PyYAML not installed)"
  fi
  rm -rf "$t"
  return "$rc"
}

if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = --self-test ]; then
  _checks_self_test; exit $?
fi
