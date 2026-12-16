# Quality gates and test strategy

Gates are the deterministic checks a change must pass before the reviewer sees it and before
delivery: formatting, hygiene, references, build and tests. They run cheapest first, judge only
what the agent changed, and feed failures back to the agent as compact, structured evidence for
a bounded number of fix rounds. This doc covers gate order, the gate/advisory split, fix rounds,
and how to set up tests for unit, long-build, device and web projects.

## Gate order: cheap first

Run gates in order of cost so a run fails fast and cheaply. Typical order:

| # | Gate | Scope | Typical cost |
|---|---|---|---|
| 1 | Formatting | changed lines only, auto-fixed | seconds |
| 2 | Hygiene | added lines and changed docs | seconds |
| 3 | Stale references | whole repo, for names the diff deleted or renamed | seconds |
| 4 | Generated files | API snapshots, lockfiles, generated code in sync | seconds to minutes |
| 5 | Lint and static analysis | findings on changed lines only | minutes |
| 6 | Build | affected targets, incremental | minutes to hours |
| 7 | Fast tests | unit and host-side integration tests | minutes |
| 8 | Slow tests | emulator, device, browser end-to-end | tens of minutes |

Steps 1–5 can run inside the implement stage (the agent runs them itself through a helper,
see below) and again as a gate afterwards. Steps 6–8 are their own stages
(see [02-architecture.md](02-architecture.md)).

**Design rule:** never start an expensive stage while a cheap gate is red. A formatting
failure found after a two-hour build costs a second two-hour build.

### Formatting: auto-fix, don't fail

The factory runs the project's formatter itself and keeps the result on changed lines only.
Reformatting whole files buries the real change in noise and touches code the ticket never
asked for. Report the gate as `fixed` (not `failed`) and list the touched files so the agent
and reviewer know.

### Hygiene

Simple pattern checks on added lines that catch what agents habitually add:

- ticket keys and issue numbers in code, comments, tests and docs (they belong in the
  commit trailer, not the source);
- history notes in docs ("previously", "was changed to", "new in this change");
- debugging leftovers, absolute local paths, credentials and internal URLs;
- files outside the allowed paths (for example frozen or published contract files).

Keep each rule a short regular expression or path list with a clear message. The agent should
understand a hygiene finding without reading the checker.

### Stale references

When the diff deletes or renames a symbol, file, option or test, search the whole repository
(docs, diagrams, build files, agent instruction files) for the old name. This is the one
check that must look at the whole repo: the stale text is by definition outside the diff.

### Generated files and contracts

If the project keeps generated artifacts under version control (API signature files, schema
snapshots, lockfiles), rerun the generator and fail when the output differs. Check that frozen
contract files were not edited by hand.

## Diff-only versus whole-repo checks

Existing code is rarely clean. A whole-repo lint on a mature codebase reports hundreds of
findings the agent did not cause and must not fix (scope creep). So:

| Check | Scope | Why |
|---|---|---|
| Format, lint, static analysis | changed lines | old findings are not this ticket's job |
| Hygiene | added lines | old ticket keys are a separate cleanup |
| Stale references | whole repo, for removed names | the stale text lives outside the diff |
| Generated files | whole artifact | a partial snapshot is meaningless |
| Build and tests | affected targets | a change can break any dependant |

Compute "changed" against the run's base commit per repository, recorded at prepare time,
not against a moving `main`. For multi-repo changes, keep one base per repo.

**Trade-off:** diff-only checks miss a new problem that shows up on an unchanged line (for
example a now-unused import). Accept that; the build, tests and reviewer catch most of these.

## Gates versus advisory checks

A gate blocks delivery. An advisory check is run and reported but does not block.

- A suite that already fails on `main` is advisory until someone fixes it. Making it a gate
  only teaches the agent to "fix" unrelated code or give up.
- Keep the advisory list in configuration, small and visible on the dashboard, each entry
  with an owner. Review it in the improvement loop ([15-improvement-loop.md](15-improvement-loop.md)).
- Report advisory failures in the run record and the PR/MR text, clearly marked as
  pre-existing.

**Design rule:** a gate must be green on the unchanged base. If it isn't, it is advisory or
it is broken.

## Did the agent break it, or was main already broken?

This section is the one place for the "check the base first" rule; architecture, evals and
observability link here. Before blaming the agent, know whether the base passes. Two practical
options:

1. **Base check** (at the end of prepare, or as its own stage). Build and run the fast tests on
   the unchanged base before the agent starts. If the base fails, stop with failure category `product`; the agent never runs.
   Cache the result per set of base commits, so later runs on the same bases skip it.
2. **On-failure base check.** When a test fails after the change, run that one test on the
   base. Fails there too: `product`. Passes there: `agent`.

The base check costs a build per new base but makes every later failure attributable. Evals
need it always ([11-evals.md](11-evals.md)); for ticket runs the on-failure check is often
enough. A recent healthy-main result from a periodic smoke run can stand in for either.
Failure categories and the classification order are in [10-observability.md](10-observability.md).

## Fix rounds

When a gate fails, the factory sends the failure back to the agent for another attempt.

- **Bounded.** Two or three rounds per stage is enough. After that the run stops as
  `blocked` with the evidence; a human looks at it.
- **Structured evidence, not a log dump.** The fix prompt contains:
  - the stage and command that failed;
  - the failing test names (from machine-readable results such as JUnit XML);
  - the first error, not the last one (later errors are usually consequences);
  - a few relevant log lines around it, with noise filtered out;
  - paths to full logs and test results in `.factory/evidence/`, which the agent can open.
- **Permission to say "not mine".** The fix instructions tell the agent: if the failure is
  unrelated to the change (environment, flaky device, code outside the repos), don't edit,
  record a follow-up and stop. See [06-agent-instructions.md](06-agent-instructions.md).
- **Rerun from the failed stage.** After a fix, rerun the cheap gates, then the failed stage
  and everything after it.
- **Don't fix infra.** Classify infrastructure failures (runner out of disk, emulator did not
  boot, network) before offering a fix round; retry or stop instead.

**Trade-off:** each fix round costs a model session plus a rebuild. More rounds raise the
success rate a little and the cost a lot; measure before raising the limit.

## Agent helper tools

Agents that hand-write build and test commands guess wrong targets, flags and paths, and
paste thousands of log lines into their context. Give them one helper instead:

```text
factory-check             # format (auto-fix), hygiene, stale refs, lint on changed lines
factory-check test        # the right fast tests for the changed files
factory-check build       # incremental build of affected targets
```

Each command:

- picks the right targets and tests itself (from test mappings, build graph or path rules);
- prints a short summary: pass/fail per check, failing test names, first error, log path;
- writes full output to a log file, never to the terminal;
- uses the same code as the factory gates, so "passes locally" means "passes the gate".

**Design rule:** one implementation of each check, called by the agent, the gate stage and
humans alike.

## Test setups

### Unit and integration tests

- Run the tests the project's test mappings or ownership rules select for the changed paths;
  fall back to the whole fast suite when no mapping matches.
- Collect machine-readable results; the fix prompt needs test names, not exit codes.
- Integration tests needing a database or service: start it in a container inside the
  sandbox, per run, not shared.

### Long builds (monorepos, OS images)

Cold builds of large trees take hours. The factory stays usable only if builds are warm:

- **Incremental builds** in a persistent build tree per runner; sync the agent's change into
  it rather than checking out fresh. Exclude version-control metadata and keep deletions in
  sync.
- **Build caches** (remote cache, compiler cache) shared between runs.
- **Keep warm output.** Don't clean between runs; clean only when the build system's inputs
  (toolchain, platform revision) changed.
- **Platform syncs** (the large upstream tree the product builds in) are a scheduled job,
  not part of a run, followed by a warm-up build. See [12-operations.md](12-operations.md).
- **Build only what's affected** during fix rounds; the full image only when the device
  stage needs it.
- The build tree is a single shared resource: one run at a time, with a lock
  ([03-runners.md](03-runners.md)).

**Trade-off:** a warm shared tree can hide a dependency the clean build would expose.
Run a periodic clean build as a separate job.

### Emulator and device tests

- **Boot check first.** Boot headless, wait for "boot completed", check that the services under
  test are running. A failed boot is `infra`, not `agent`.
- **Test selection** from the project's test mappings (presubmit groups) for the changed
  modules, plus tests the spec names.
- **Flaky tests.** Retry a failed test once in isolation. Pass on retry: mark flaky in the run
  record, don't fail the run. Track flake rates; a test that flakes repeatedly goes to
  **quarantine** (advisory) with an owner, and leaves it when fixed.
- **Evidence.** Keep result XML, the device log excerpt around the failure, and the list of
  running processes; copy them into the workspace for the fix round.
- The agent usually has no device: tell it so, and have it fix from evidence and host checks.

### Web and UI end-to-end tests

- Run browsers headless in the sandbox, pinned versions, one fixed viewport set.
- Test against a **preview deployment** of the branch (or a local server in the sandbox),
  never against shared staging data.
- Keep **screenshots and traces** of failures as evidence for the fix round and the
  reviewer; attach before/after screenshots to the PR/MR for visual changes.
- Wait on conditions, not sleeps; flaky handling and quarantine as for device tests.

## Reporting

Each gate produces a result with status `passed`, `failed`, `fixed`, `skipped` or
`advisory`, a short note (what ran) and capped findings. The reviewer receives these results
([08-ai-review.md](08-ai-review.md)), so it doesn't re-check what gates proved. The PR/MR text
lists them ([09-delivery-and-rework.md](09-delivery-and-rework.md)).

## Checklist

- [ ] Gates run cheapest first; no expensive stage starts while a cheap gate is red.
- [ ] Formatting is auto-fixed on changed lines only.
- [ ] Hygiene catches ticket keys, history notes, secrets and forbidden paths on added lines.
- [ ] Stale-reference search covers the whole repo for removed names.
- [ ] Lint and static analysis report changed lines only; base recorded per repo.
- [ ] Every gate is green on the unchanged base, or listed as advisory with an owner.
- [ ] Base check (up front or on failure) separates `agent` from `product` failures.
- [ ] Fix rounds are bounded and carry failing tests, first error, a few log lines, file paths.
- [ ] Agents use one helper command (`factory-check`) that shares code with the gates.
- [ ] Builds are incremental and warm; platform syncs run as scheduled jobs.
- [ ] Device and browser tests have a boot/readiness check, single retry, quarantine, evidence.
