---
name: factory-gates
description: Phase 5 of the factory setup. Fills <factory>/runner/build.sh and <factory>/runner/verify.sh with the project's real build, format, lint and test commands ordered cheap to expensive, adds changed-lines-only checks, hygiene checks, advisory checks for things already failing on main, bounded fix rounds with evidence in .factory/evidence/, and a factory-check helper for the agent. Use when the user wants to set up quality gates, build/test stages, fix rounds, base checks, or test setup for unit, long builds, emulator/device or web E2E tests.
---

# factory-gates

Background: `docs/07-quality-gates.md` (gate order, diff-only checks, advisory checks, base
check, fix rounds, helper tools, test setups). Fix prompt template:
`templates/agent-instructions/fix.md`.

## 1. Read state

- Read `<factory>/setup/answers.yaml` and `progress.md`. Use `assess:` (`build`, `tests`,
  `linters`, `tracker`, `main_green`), `runner:` (`cache`, `concurrency`), `agent_setup:`
  (`task_types`). Skip answered `gates:` questions. If `<factory>/runner/build.sh` does not exist, run `factory-runner` first.

## 2. Inspect the project

- Commands from the assessment; confirm them against build files (`Makefile`, `package.json`,
  `pyproject.toml`, `build.gradle`, `Android.bp`, `CMakeLists.txt`, `TEST_MAPPING`, CI config).
- Formatters and linters the project already uses (`.clang-format`, `.editorconfig`, prettier,
  ruff/black, ktlint, eslint, gofmt). Formatters run on changed files (`git clang-format` limits
  itself to changed lines). Linters run on changed files and their findings are filtered to the
  changed lines from `git diff -U0`; this works for any linter that prints `path:line:` (ruff
  `--output-format concise`, flake8, mypy, `eslint -f unix`, golangci-lint
  `--out-format line-number`, ktlint).
- Which tools are installed on the runner. A missing tool is an environment (infra) problem, not
  a failing gate: note it and install it in the runner image.
- Which CI checks fail on main today (recent pipeline status).
- Classify the test setup: unit/integration, long build, emulator/device, web E2E.

## 3. Ask (max 4 per round)

1. **Gate list and order** — show the proposed table (cheap → expensive) and ask to confirm:
   format (auto-fix) → hygiene → lint changed lines → build affected → unit tests (build.sh)
   → integration / device / E2E (verify.sh).
   - a) as proposed (recommended) b) drop or add steps (user edits)
2. **Checks already failing on main** (why: they would blame the agent for old failures)
   - a) run them once on main now to find out, then mark failing ones advisory (recommended)
   - b) mark the ones CI shows red as advisory without running
   - c) treat all as gates
3. **Base check** (`docs/07-quality-gates.md` "Did the agent break it")
   - a) on-failure: rerun a failing test on base (recommended for ticket runs)
   - b) base check in prepare, cached per base commits (recommended if evals are planned)
   - c) none yet
4. **Fix rounds**
   - a) 2 per stage, evidence in `.factory/evidence/` (recommended)
   - b) 3 per stage (higher cost)
   - c) 0 (stop on first failure; pilot only)

Second round, only the questions that fit the test setup:
- long builds: incremental build of affected targets + compiler cache? (recommended yes)
- emulator/device: boot/reuse policy — a) reuse a running emulator, reset app state (recommended)
  b) fresh boot per run; infra retry once on boot failure.
- web E2E: run against a local dev server with seeded data (recommended) or a shared test env.

## 4. Confirm

Show the final gate table (name, command, gate/advisory, stage, typical duration) and the fix
round settings; get a yes. No slow suites (no integration/device/E2E tests)? Say so: `verify.sh`
records `skipped` and `factory-check test` prints "skipped"; that is a valid setup.

## 5. Generate

Copy the reference scripts from `templates/runner/` and adapt only the marked parts. They are
bash 3.2-safe, need git + python3 (+ PyYAML for `result`), and each has a `--self-test`.

1. **`<factory>/runner/lib/checks.sh`** ← `templates/runner/lib/checks.sh`. One function per
   check, shared by gates, helper and people. Each writes `.factory/evidence/<check>.log`,
   prints one summary line and returns 0 pass, 1 fail, 3 infra. Keep the generic part
   (`changed_files`, `changed_lines`, `filter_changed`, `lint_changed`, `run_cmd`,
   `check_hygiene`, `check_result`); replace the PROJECT section:
   - format: project formatter on changed files, auto-fix, never fails. Formatters that
     rewrite whole files (rustfmt, gofmt, black without line ranges): format a changed file only
     if its base version was already clean (`git show <base>:<file> | <formatter> --check`);
     otherwise skip that file, so the diff never carries unrelated reformatting.
   - lint: `lint_changed <repo> '<path-regex>' <linter> <args>` per repo/language — lints
     changed files, keeps findings on changed lines
   - build, unit, slow: `_each <command>` (every repo) or a `case "$r"` per repo with
     `run_cmd <repo> <command>`; Node tools via `npx --no-install <tool>` so a missing package
     fails fast as infra instead of downloading at run time; JUnit XML into `$EVID` when the runner
     supports it (failing test names go into the fix prompt). Interpreted languages: "build" is
     the install/compile step (`pip install -e .`, `npm ci`), or drop it.
   - set `BUILD_CHECKS`, `VERIFY_CHECKS` (empty = no slow suites), `BASE_CHECKABLE`,
     `ADVISORY_CHECKS` (Q2), `TICKET_RE` with the project's real keys (from `assess.tracker`;
     a generic `[A-Z]+-[0-9]+` also matches `UTF-8`), optional `HOST_RE`
   - hygiene (generic): ticket keys, history phrases, secrets, internal hosts in added lines;
     stale references to removed definitions
   - missing tool / `command not found` / `npx canceled due to missing packages` / connection
     failures → rc 3 (infra): retried once, then the stage stops without a fix round
   - untracked build output the repos' `.gitignore` misses would count as "changed" (lint,
     hygiene, deliver scan): add it to `FACTORY_EXCLUDE` (matches any path component) or to each
     repo's `.git/info/exclude` in prepare — Python `__pycache__ *.egg-info .pytest_cache
     .mypy_cache .venv`, Node `node_modules dist coverage .next`. Ask the user only if unsure.
2. **`<factory>/runner/lib/fixloop.sh`** ← template as is. `gate_loop <stage> <max> <checks…>`:
   infra → retry once then stop; base check on first failure (Q3a) for checks in
   `BASE_CHECKABLE`; else render `instructions/workflows/fix.md` + evidence and call
   `run_agent factory <prompt> [--session <id>]` (`lib/agent.sh`), rerun from the first check;
   after N rounds `blocked`.
3. **`<factory>/runner/build.sh`**, **`verify.sh`** ← templates (replace the factory-runner stubs;
   keep `--max-fix-rounds N`; they call `record_start`/`record_end`). `verify.sh` records
   `skipped` when `VERIFY_CHECKS` is empty.
4. **Base check** writes `.factory/base-check.json`, the schema `report.sh` reads:
   `{"base": "<sha>", "checks": {"<check-or-test-name>": {"fails_on_base": true|false}}}`.
   fixloop runs the failing check on the base commit in a throwaway `git worktree` (agent
   changes untouched). Fails on base → stage `failed` with reason `product: <check> fails on
   base`. Q3b (prepare mode): run the checks once in prepare and write the same file.
5. **`<factory>/bin/factory-check`** ← `templates/runner/bin/factory-check`:
   `factory-check checks|build|test|result`. `result` validates `.factory/result.yaml` (schema
   + common.md rules); agent-setup names it in `common.md`. prepare puts `<factory>/bin` on the
   agent's PATH.
6. **`<factory>/setup/gates.md`** — the gate table, advisory list with reason and date checked on
   main, missing tools found, setup notes (caching, incremental builds, emulator policy, E2E data).

## 6. Verify

- `bash -n` and `shellcheck` (if present) on all scripts; `chmod +x`.
- `bash <factory>/runner/lib/checks.sh --self-test` and `bash <factory>/runner/lib/fixloop.sh
  --self-test` (changed-line filter, hygiene, missing tool = infra, fix round, base check).
- Run `factory-check build` and `factory-check test` on a clean checkout of main: all gates
  pass or are listed advisory. `INFRA` lines mean a tool is missing on this machine: install it
  or record "cannot run here" in `gates.md`; don't mark the check advisory for that.
- If Q2a: run the advisory candidates once on main, record results in `gates.md`.
- Optional: make a trivial bad edit (misformatted line) and confirm format auto-fixes it.

## 7. Update state

Under `gates:` write `gates` (ordered list: `name`, `command`, `stage`, `advisory`), `advisory`,
`base_check`, `max_fix_rounds`, `test_setup`, `helper`, `generated`. Mark phase 5 `done` in `progress.md`.

## 8. Next

Continue with `factory-review`.
