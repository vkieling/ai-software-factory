---
name: factory-evals
description: Phase 9 of the factory setup. Builds an eval set from git history (5–10 candidates per task type, 6–12 tasks in total to start; smaller sets as smoke tests), hides the solution (base commit or revert mode), stores hidden tests outside the agent's reach, adds a scoring script stub, base-check cache and a weekly schedule that yields to real runs. Use for "evals", "benchmark the factory", "practice tasks", "hidden tests", "measure quality", "score runs".
---

# factory-evals

Replay the project's own history with hidden human tests to measure the factory. Background:
docs/11-evals.md (selection, hiding, scoring, statuses), docs/07-quality-gates.md (base check),
docs/12-operations.md (scheduling).

## 1. Read state

- Read `<factory>/setup/answers.yaml`: `assess.repos`, `assess.tests`, `assess.build`,
  `design.first_task_type`, `design.later_task_types`, `design.eval_tickets`, `design.runner`,
  `gates.base_check`, `observability.store`.
- Skip questions answered under `evals:`. If `evals.tasks` exists, offer to add/replace tasks only.

## 2. Inspect: find candidates

Per repo, search recent history (default last 9 months) for small merged changes with tests:

```sh
git log --since=9.months --no-merges --format='%H|%ad|%s' --date=short \
  | while IFS='|' read -r sha d s; do
      files=$(git show --name-only --format= "$sha")
      t=$(grep -cE '(^|/)(test|tests|__tests__|spec)/|_test\.|\.test\.|Test\.' <<<"$files")
      n=$(wc -l <<<"$files")
      [ "$t" -gt 0 ] && [ "$n" -le 15 ] && echo "$sha $d tests=$t files=$n $s"
    done
```

- Map each to a task type by commit type/prefix and paths (fix → bugfix, feat → feature, test-only → test,
  docs-only → docs, guide-following changes → documented recipe).
- For multi-repo, match commits sharing a ticket key in trailers/subjects.
- Drop: huge diffs, dependency bumps, reverted commits, commits whose message is the only spec.
- Check the base still builds cheaply when possible (dry `build` of the parent, or note "unchecked").
- Shortlist 5–10 candidates per task type (start with `design.eval_tickets`); the accepted set
  is 6–12 tasks in total to start (docs/11-evals.md). Include one the factory will likely fail;
  mark hardware-only ones as `unscored` candidates.
- **Fewer than 6 candidates** (young repo, few tested changes): widen the window (all history,
  up to 30 files, other task types), then accept what there is and say plainly that the set is
  too small for a pass rate — use it as a smoke test (does a run complete, does scoring work)
  and add tasks as real factory tickets are merged (a delivered and merged factory PR with a
  human-written test is a new candidate). Record `evals.too_small: true` until there are 6.

## 3. Ask

1. **Accept candidates** — show a table (sha, date, type, files, tests, why). Options: accept the
   proposed set (recommended) · edit (drop/add by sha) · take only N per type.
2. **Hidden tests location** — why: the agent must never see them. Safety comes from the
   eval **workspace**, not the folder name: `eval-prepare.sh` makes a fresh clone of each repo
   at the base into a separate eval workspace, so the factory folder (and its
   `evals/hidden/`) is not inside what the agent can read. Options: `<factory>/evals/hidden/<task-id>/`
   (recommended for a separate factory repo, and also fine for an in-repo factory because the
   eval workspace is a separate clone at the base, which predates the hidden folder — check
   that `evals/hidden` does not exist at any base) · separate private eval repo fetched only in
   the scoring step (recommended when the in-repo factory folder exists at the bases or the
   agent's runner can read the factory checkout) · CI artifact/secure files fetched after the
   agent stage. Never rely on permission rules alone.
3. **Base mode** — base commit = parent of the human commit, other repos by date (recommended) ·
   revert mode on current main (for old bases that no longer build) · per task.
4. **Schedule** — weekly full set in quiet hours, one task at a time, skip if a ticket run is
   queued (recommended) · nightly subset · on demand only (after model/instruction/gate changes).

Second round if needed: mutation scoring for test tasks (off at start, recommended) ·
light local mode for prompt iteration (yes, recommended).

## 4. Confirm

Show the accepted task list, hidden-test location, base mode, schedule and files. Get a yes.

## 5. Generate

- `<factory>/evals/tasks/<task-id>/task.yaml` per task: `id`, `revision: 1`, `kind`, `repos` with
  `base` sha (or `revert: <sha>` + `main_at`), `base_overrides`, `spec` (goal/symptom and public
  API shape as a ticket would state it — write it from the diff, never copy the commit message's fix),
  `hidden_tests` (paths + test command/modules), `artifact_checks` (required files, must/must-not
  patterns, docs checklist), `scored: true|false` + `unscored_reason`.
  Spec file follows the project spec template from phase 4.
- Hidden tests copied (from the human commit) into the chosen location, not into the task folder
  if that folder reaches the workspace.
- `<factory>/runner/eval-prepare.sh` ← `templates/runner/eval-prepare.sh`: separate clone per
  repo from `EVAL_SOURCE_DIR` (default: the factory's parent dir — `runner.workspace` for a
  separate factory repo; for an in-repo factory that parent is the product repo itself, which
  the script then clones directly) at `base` (or `main_at` + revert), no remotes or other refs,
  reflog expired, gc'd; hidden tests are never copied; `.factory/spec.yaml` from the task
  (missing `kind` filled from `FACTORY_DEFAULT_KIND` like intake), `.factory/mode` = eval so
  delivery is skipped; agent installed like prepare (`lib/install-agent.sh`: `.factory/agent/`,
  `agent.env`, git excludes) so eval sessions run with the real permissions; cached broken base → exit 75 (`infra-failed`).
- `<factory>/runner/eval-score.sh` ← `templates/runner/eval-score.sh`: own tests
  (`own_tests_command`), artifact checks on the diff, then hidden tests copied into the
  workspace and `hidden_tests.command`. Hidden tests are **separate new files**, never edits
  of files the agent may change: in languages where tests share the file with the code, write
  them as their own test files — Rust `tests/hidden_<x>.rs` (integration tests, public API),
  Go `<pkg>/<x>_hidden_test.go` (same package, so internals are reachable), Python
  `tests/test_hidden_<x>.py`, JS `<x>.hidden.test.ts`, JVM `src/test/.../Hidden<X>Test.kt`.
  A hidden path that already exists in the workspace is never overwritten: the task scores
  `infra-failed` (fix the task); side scores (review verdict,
  result status, file overlap with `human:` commits); `.factory/eval-score.json` with `status`
  `passed|failed|infra-failed|unscored`; `report.sh` merges it into `run.json`.
  Task fields these scripts read: `repos.<name>.base|revert|main_at`, `human.<name>`, `spec`,
  `hidden_tests.paths|command`, `own_tests_command`, `artifact_checks.*`, `scored`,
  `unscored_reason`. Hidden files live at `<hidden>/<task-id>/<repo>/<path>`.
- Base-check cache: `<factory>/evals/base-cache/<repo>@<sha>.json` (build + fast tests result);
  failing base → `infra-failed` without starting the agent.
- `<factory>/runner/eval-run-all.sh` ← `templates/runner/eval-run-all.sh`: runs the tasks one
  at a time (prepare → `EVAL_STAGES` with `FACTORY_MODE=eval` → score → report) in `EVAL_WS`, a
  separate workspace. Before each task it yields (exit 0, "yielded") when a real run waits
  (`FACTORY_QUEUE` non-empty, or `EVAL_YIELD_CMD` succeeds) or the build slot is busy (same
  `FACTORY_LOCK` as `loop.sh`). Summary in `<factory>/evals/reports/<date>.json`.
- Schedule stub per `design.runner` (cron workflow / GitLab schedule / local cron) calling
  `eval-run-all.sh`; hosted CI: put it in the ticket pipeline's concurrency group. Do not enable
  it; tell the user how.
- `<factory>/evals/README.md`: how to add a task, bump `revision`, read the round report.

## 6. Verify

- `bash -n` / `shellcheck`; YAML parse of every `task.yaml`.
- `bash <factory>/runner/eval-prepare.sh --self-test` (fixture repo: history stripped, hidden
  tests absent, base fails, human change passes) and `bash <factory>/runner/eval-run-all.sh
  --self-test` (tasks run one by one in eval mode, yields to a queued run and a busy slot).
- For every task: run `eval-prepare.sh`, confirm `git log --all` in the workspace does not show
  the human commit and that the hidden test files are **absent** (a bugfix commit often edits an existing test file:
  move those human test cases into a new hidden file instead, since scoring never overwrites an
  existing file). Then apply the hidden tests on
  the **human** commit → they pass (sanity) and on the base → they fail (task is meaningful).
  Report tasks failing these checks.

## 7. Update state

Under `evals:` write `tasks` (ids), `too_small`, `hidden_location`, `base_mode`, `schedule`, `mutation`,
`local_mode`, `generated`. Mark phase 9 done in `progress.md`.

## 8. Next

Run the full set once to get the baseline and save the report; this is the "before" number for
`factory-iterate` (phase 10).
