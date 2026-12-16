---
name: factory-design
description: Phase 2 of the AI software factory setup. Decides scope with the user (task types and the first one, autonomy, where people decide, success measures with targets, spec source, launch mode, runner choice) and writes <factory>/setup/design.md plus 3–5 decision records in <factory>/decisions/. Use for "design the factory", "factory scope", "choose runner", "decision records", or when factory-guide reaches phase 2.
---

# Factory design

Produces `<factory>/setup/design.md` and `<factory>/decisions/NNNN-<slug>.md`. Background:
docs/01-concept.md (principles), docs/02-architecture.md (stages, boundaries), docs/03-runners.md
(choosing), docs/05-spec-and-intake.md (spec source, task types), docs/14-build-up.md (phase 0).

## 1. Read state

Read `answers.yaml` (`guide:`, `assess:`, existing `design:`). If `assess:` is missing, say so
and offer to run `factory-assess` first. Ask only for missing `design:` keys.

## 2. Inspect

From the assessment and the repos, derive proposals:

- **Task type candidates:** classify the last ~50–100 merged PR/MRs or commits (`git log`,
  titles, branch prefixes, ticket labels): bugfix, new config property, small feature,
  dependency bump, test addition, docs. Count each; note which touch few files and come with tests.
  With fewer than ~20 commits the counts mean little: say so, don't show counts, and propose
  bugfix (or the type the user names) from the open issues and the user's plans instead.
- **Runner proposal:** apply the "Choosing" table in docs/03-runners.md to `assess.ci`,
  build duration and constraints. Rule: start where product CI already runs; long builds or
  devices → self-hosted / shell executor / dedicated machine, one slot.
- **Spec source:** `assess.tracker`.

## 3. Ask

Round A: scope.

1. **First task type?** (why: one frequent, well-bounded type with clear tests gives fast,
   measurable wins; docs/14-build-up.md) Show the counted candidates, e.g.
   Bugfix (<n> in history, recommended if most have tests) · New configuration property ·
   Dependency bump · Small feature · Other. Then: **later types?** multi-select from the rest.
2. **Autonomy during a run?** Finish with documented assumptions, stop only when blocked
   (recommended; docs/06-agent-instructions.md) · Stop at the first ambiguity
3. **Where do people decide?** Fixed: people merge, the factory never merges. Choose extra
   points: Spec approval before launch · Launch only by maintainers (recommended at start) ·
   Draft PR/MR first, marked ready by a person · None extra
4. **Repos in scope for the first type?** All from assessment · Only <main> (recommended when
   the first type is single-repo)

Round B: measures and intake.

1. **Success measures and targets** (pick 2–4, edit targets):
   Mergeable PR/MR rate ≥ 60% of runs (recommended) · Median human review time ≤ 20 min per
   PR/MR (recommended) · Cost per run ≤ <amount> · Launch to PR/MR ≤ <build+tests+30> min
   (when durations are `unknown`: 60 min, revisit after the first runs) · Rework rounds per
   PR/MR ≤ 1
2. **Where do specs come from?** (docs/05-spec-and-intake.md) Fenced `factory: v1` block in the
   ticket description of <tracker> (recommended), with a request-file fallback in the factory
   repo · Request files only (recommended when there's no tracker or no API access)
3. **How are runs launched at first?** (docs/12-operations.md) Manual launch by maintainers
   (recommended; = "Run workflow"/"Run pipeline" in CI, or calling `runner/loop.sh` by hand for
   a local loop) · Label/comment on the ticket · Dashboard (later phase) · Periodic job

Round C: runner (show the trade-offs, docs/03-runners.md).

1. **Runner?**
   - GitHub Actions: UI, audit trail, environments for secrets; hosted runners only for small
     builds, self-hosted for long builds/devices.
   - GitLab CI: same strengths; shell executor on a dedicated machine for persistent trees,
     env-scoped variables.
   - Local/VM loop: fastest start, works where CI may not run agents; you build UI, retries,
     audit trail and secret storage yourself.
   Mark the one matching `assess.ci` and constraints as recommended.
2. **Heavy stages on a dedicated machine with one lock?** Yes (recommended when build > 30 min
   or devices/emulators) · No, ephemeral runners
3. **Factory location** (decided in `factory-guide`, `guide.factory_location`/`factory_path`;
   confirm only): keep (recommended) · change (re-run that question of `factory-guide`)

## 4. Confirm

Show a one-screen summary: first type, later types, autonomy, human decision points, measures
with targets, spec source, launch, runner, factory location; plus the list of decision records
to write. Get a yes.

## 5. Generate

`<factory>/setup/design.md`:

```markdown
# Factory design: <project>
## Scope            repos in scope, boundaries (factory delivers, people merge)
## Task types       first type and why; later types; out of scope
## Stage model      intake → prepare → implement → build → verify → review → deliver → report (docs/02-architecture.md)
## Autonomy and human decisions
## Success measures | measure | target | how measured |
## Spec source and launch
## Runner           choice, dedicated slot/lock, constraints carried from assessment
## Historical tickets for evals   5–10 candidate tickets of the first type (ids/links), for factory-evals
## Open questions   access rights, tokens, runner capacity
```

Decision records, 3–5, in `<factory>/decisions/NNNN-<slug>.md`, numbered from the highest
existing one: always runner, factory location, and spec source + launch (one record); add autonomy/human
decisions and first task type when they differ from the defaults or were debated. Copy
[templates/decision-record.md](../../templates/decision-record.md) (Status, Context, Decision,
Options considered, Consequences, See), status `accepted`, fill Context from the assessment. Links to blueprint chapters in "See" point
to `<blueprint_root>/docs/<chapter>.md` (absolute path, or relative from the decision file), not
to `docs/…` inside the user's project.

Write `design:` in `answers.yaml`: `first_task_type`, `later_task_types`, `repos_in_scope`,
`autonomy`, `human_decisions`, `measures` (name, target), `spec_source`, `spec_fallback`,
`launch`, `runner` (github-actions | gitlab-ci | local-loop), `dedicated_slot`, `eval_tickets`,
`decisions` (file list), `generated`.

## 6. Verify

- YAML parses (CONVENTIONS.md "Verify helpers"); every measure has a numeric target; `never merge` appears in design.md.
- 3–5 decision records, numbers unique, each links a blueprint doc and the link resolves.
- Runner choice consistent with constraints (e.g. no hosted runners for multi-hour builds); warn if not.

## 7. Update state

Phase 2 `done` in `progress.md` with the generated files; open questions into notes.

## 8. Next

Tell the user: find 5–10 candidate tickets of the first type if not listed yet, then hand
back to `factory-guide` (next: `factory-runner`, which uses `design.runner`).
