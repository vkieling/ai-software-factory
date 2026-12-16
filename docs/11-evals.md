# Evals

Evals are practice tasks replayed from the project's own history: the factory gets the ticket
as it was, works on the code as it was, and is scored with the human's tests that it never saw.
Run them regularly and after every change to models, instructions or gates, so you know whether
the factory got better or worse instead of guessing from a few live runs.

## Why replay history

- Real tasks from your codebase, with your build, tests and conventions.
- A known-good answer exists: the merged human change and its tests.
- Repeatable: same base, same spec, same hidden tests, run after run.

Generic coding benchmarks don't tell you whether the factory handles *your* build system,
contracts and review rules.

## Selecting tasks

Pick 6–12 tasks to start, covering each task type the intake accepts
([05-spec-and-intake.md](05-spec-and-intake.md)):

| Task type | Good candidate | What it exercises |
|---|---|---|
| bugfix | a fix with a regression test | diagnosis, test at the right level |
| feature | small public API addition | contracts, API snapshot files, unit and E2E tests |
| test | a test-only change | test design; mutation scoring |
| documented recipe | "add a config property" style change | following a written guide |
| docs | a docs change, or a synthetic one | accuracy against code, checklist scoring |

Selection rules:

- Recent merged changes (months, not years), so the base still builds with today's tooling.
- Self-contained: one ticket, one logical change, possibly across several repos.
- Testable on the factory's runner. Tasks that only real hardware can verify are kept but
  marked unscored (see below).
- Mix of sizes, including one the factory is expected to fail today. A set that always
  passes measures nothing.
- No history of the task for a docs type? A synthetic task on a real base with a checklist
  works.

## Hiding the solution

The agent must not find the answer in the workspace.

- **Base commit.** Check out the parent of the human commit. For multi-repo tasks, check out
  the other repos at their last commit before the human commit's date, so all repos match in
  time. Record overrides when that date rule picks a broken combination.
- **Revert mode.** For tasks whose base is too old to build, start from current `main` with the
  human commit reverted. Cheaper to keep alive, but later commits may depend on the change; check
  that the revert applies and builds.
- **Hide later history.** Remove later commits, tags and remote refs from the workspace clone
  so `git log` can't reveal the solution.
- **Spec as a ticket would say it.** Symptom or goal, and the public API shape when the feature
  defines one, never the fix. Commit messages often describe the fix: don't copy them.
- **Never deliver.** Eval runs skip delivery, always.

## Hidden tests

After the agent finishes, copy the human's test files into the workspace, overwriting the
agent's versions of the same files, and run them against the agent's production code. This is
the main objective score: does the code behave like the accepted solution?

- Store the list of hidden test files and the test command (or test modules) per task.
- Run the agent's own tests too, separately; both results go into the score.
- If the hidden tests rely on a name or signature the spec didn't fix, the spec is
  under-specified; fix the spec, not the score.

## Scoring

| Score | Source | Decides status? |
|---|---|---|
| Hidden tests pass | test run after applying hidden tests | yes |
| Artifact checks | required files changed (for example API snapshot), must-match / must-not-match patterns, docs checklist | yes for docs tasks, otherwise partial |
| Agent status | result file: done or blocked | reported |
| Review cleanliness | blocking findings left after the review-fix loop | reported |
| Agent added its own tests | test files in the diff | reported |
| File overlap with the human change | files touched by both | reported (a hint, not a goal) |
| Mutation score | for test-writing tasks, see below | optional |
| Rounds, duration, tokens, cost | run record | reported |

Statuses: `passed`, `failed` (counts against the factory), `infra-failed` (environment, not the
model), `unscored` (no deciding check could run).

**Design rule:** keep the status binary and objective; show everything else beside it. A run
that passes hidden tests with a blocking review finding left is still worth knowing about,
but it's a different question.

### Mutation testing for test-writing tasks

When the task is "write tests", hidden tests say little. Instead, mutate the production code
(flip conditions, drop calls, change constants) and count how many mutants the agent's tests
kill, compared with the human's tests. Run a control first (unmutated code must pass), bound
the number of mutants and the time per mutant, and record surviving mutants as evidence.
Equivalent mutants need a short human adjudication. This is expensive on long builds; run it
less often than the main set.

## Base check

Evals always run the up-front base check from
[07-quality-gates.md](07-quality-gates.md#did-the-agent-break-it-or-was-main-already-broken);
a failing base makes the task `infra-failed` (or needs a base override) and the agent never starts.

## Running evals regularly

- **Same pipeline as real runs.** Evals use the real runner, build tree, gates and reviewer,
  selected by a task variable; only intake (task file instead of ticket) and delivery (none)
  differ. A separate eval harness drifts from the factory it's meant to measure.
- **Weekly** for the full set, plus on demand after changing model, instructions, gates or
  review prompts.
- **Yield to real work.** Run one task at a time in quiet hours; before each task, check for
  waiting ticket runs and stop if there are any. See [12-operations.md](12-operations.md).
- **A light local mode** (no long build, no devices, verify command optional) is useful for
  prompt iteration but is not the score of record.

## Tracking trends

- Keep a results report per eval round: task, status, scores, rounds, cost, failure category.
- Use the latest run per task on the newest task revision; keep all attempts in history.
- Separate model results from infrastructure: infra failures are excluded from the pass rate
  and listed with their cause.
- Version tasks: when you fix a spec or base, bump the task revision so old and new results
  aren't mixed.
- Chart pass rate, cost per passed task and rounds over time on the dashboard
  ([10-observability.md](10-observability.md)); feed regressions into the improvement loop
  ([15-improvement-loop.md](15-improvement-loop.md)).
- With a small set, one task flipping is noise. Look for repeated changes, and rerun a
  surprising result before acting on it.

## Unscorable tasks

Some tasks can only be verified on real hardware or in an environment the runner doesn't have
(for example code paths that emulators stub out). Keep them: they still show whether the agent
follows the documented recipe.

- Status `unscored`, never `passed` or `failed`.
- Report the partial evidence: build and host tests, artifact checks, file overlap, review.
- Say why in the report ("hidden tests need real hardware"), so nobody reads it as a pass.
- If a hardware lab becomes available later, these become your first device-scored tasks.

## Checklist

- [ ] 6–12 recent tasks cover every task type, including at least one current failure.
- [ ] Base commits per repo recorded; later history hidden; overrides documented.
- [ ] Specs describe the goal, never the fix.
- [ ] Hidden tests applied after the run as separate new files (e.g. Rust `tests/hidden_*.rs`,
  Go `*_hidden_test.go`), never overwriting files the agent may have changed.
- [ ] Status is objective (passed, failed, infra-failed, unscored); other scores shown beside it.
- [ ] Mutation scoring for test-writing tasks, bounded and with a control run.
- [ ] Base build and fast tests checked and cached before the agent runs.
- [ ] Evals run in the real pipeline, weekly and after factory changes, yielding to ticket runs.
- [ ] Results report per round; trends tracked; task revisions versioned.
- [ ] Hardware-only tasks reported as unscored with their reason.
