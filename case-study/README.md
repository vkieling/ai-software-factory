# Case study: a factory for a multi-repository platform service

This is the real factory the blueprint was derived from, anonymised. A small team built it for an
Android platform configuration service split over three repositories, in about four weeks from first
design, with about three weeks of real runs along the way, and used
it for routine features, fixes, tests and docs. The pages below give the context, the phases it
went through, rounded numbers, and how each blueprint chapter maps to what it actually did.

## Context

| Aspect | Setup |
|---|---|
| Product | A configuration service in an Android-based OS image: a contract repository (interfaces, schemas, frozen published files), a hardware-abstraction repository, and a service repository with a client SDK |
| Change shape | Many changes cross all three repositories in a fixed order: contract first, then implementation, then service and SDK |
| Builds | A full OS image build in a large source tree; module builds take minutes, full image builds much longer |
| Tests | Host unit tests, then device and integration tests on an emulator booted from the built image; a mock backend replaces real hardware on the emulator |
| Infrastructure | One shared build host with one build slot; GitLab CI with a shell runner on that host |
| Tickets | Issue tracker tickets with a YAML spec block in the description |
| Agent runtime | OpenCode with separate, permission-restricted agent configs for implementer and reviewer |

## Timeline

| Phase | Time | What happened | What we learned |
|---|---|---|---|
| 1. Design | days 1–3 | Design docs: spec, intake, routing, pipeline, security | Writing the spec format and the "never merge" rule first made every later decision easier |
| 2. First runs | week 1 | Intake, workspace, agent session, build and emulator gates, delivery as MRs | A preflight check of the agent runtime and failing hard on agent errors saved many confusing runs |
| 3. Review and rework | week 1–2 | Read-only AI reviewer, review-fix round, rework from MR threads | Rework from review comments turned the factory from a demo into a teammate |
| 4. Measurement | week 2 | Cost per session and run, failure categories, evals with hidden tests and mutation checks | Measuring made "is it better?" a question with an answer |
| 5. Dashboard and launch | weeks 2–3 | Dashboard with run overview, guarded one-step launch, used-spec display | Launching needed as much care as running: verified tickets, clear refusal reasons |
| 6. Operations | weeks 3–4 | Periodic jobs (stale MRs, host housekeeping), rebase with conflict resolution for reworks | Keeping MRs fresh matters as much as creating them |
| 7. Polish | week 4 | Clearer MR text and titles, leaner instructions, better tool output for the agent | Small text improvements had an outsized effect on reviewer trust |

## Lessons in short

- **Optional beats required.** Task type, targets and repositories started required and became
  optional once the agent chose them well; fewer runs stopped at intake.
- **Parse safely, not suspiciously.** An over-eager "unsafe YAML" check refused plain text such
  as an MR reference with `!`; deciding from the parser's events fixed it.
- **Lean-output rules pay off.** Explicit rules against pinned counts, duplicate tests and
  history comments, plus a reviewer that checks them, cut review comments noticeably.
- **Tools over prose.** A helper that runs the gate checks and prints a ready verification
  snippet replaced paragraphs of instructions.
- **One build slot needs a queue.** Serialising runs and never auto-cancelling a run kept the
  shared host healthy.
- **Titles by meaning.** Commit subjects built from the agent's summary and shortened at clause
  boundaries read like a person wrote them.

## Key numbers (rounded)

| Measure | Value |
|---|---|
| Runs in about three weeks of operation | dozens |
| Outcome | the majority delivered an MR ready for review |
| Typical run (excluding queueing) | under 20 minutes with a warm build tree |
| AI cost per run | well under one US dollar at list prices |
| Instruction size | common workflow ~120 lines; task-type files 10–25 lines |
| Factory code | one runner package in Python, CI definition, instruction files, a small dashboard |

Of the runs that didn't succeed, roughly two in five were caused by problems already present in
the existing code on main (*product*), a similar share by the environment and infrastructure
(*infra*), a few by the agent, and one by its input. The useful lesson: the factory learned to
tell these apart, so a red main or a flaky host no longer counts against the agent, and each
category goes to the right owner.

## Blueprint chapter → how the case study did it

| Chapter | Case study |
|---|---|
| [01 Concept](../docs/01-concept.md) | Ticket in, reviewed MRs out; people merge |
| [02 Architecture](../docs/02-architecture.md) | Intake in a parent pipeline; prepare, base check, implement, build, verify, review, eval scoring, deliver, report as jobs of a child pipeline; a run record per run |
| [03 Runners](../docs/03-runners.md) | GitLab CI shell runner on the build host; one build slot serialised; runs never auto-cancelled |
| [04 Git flows](../docs/04-git-flows.md) | One branch per repository with the same name; MRs in three repos with sibling links; rework rebases with force-with-lease |
| [05 Spec and intake](../docs/05-spec-and-intake.md) | YAML block in the ticket; only the marker required; one block per ticket; spec snapshot and hash per run |
| [06 Agent instructions](../docs/06-agent-instructions.md) | Workspace rules, common workflow, five task types including a recipe type, environment files for two build systems, a tools file |
| [07 Quality gates](../docs/07-quality-gates.md) | Module build, format and hygiene checks, host tests, full image build, emulator boot and device tests; failures sent back as fix rounds |
| [08 AI review](../docs/08-ai-review.md) | Separate read-only reviewer session; criteria from spec and inferred; bloat checks; one review-fix round |
| [09 Delivery and rework](../docs/09-delivery-and-rework.md) | Secret scan, bot commits with ticket trailer, MRs with summary, verification, AI review, assumptions; rework from unresolved threads incl. AI review threads |
| [10 Observability](../docs/10-observability.md) | Run record JSON, cost per session, failure categories, a dashboard with run overview and reasons |
| [11 Evals](../docs/11-evals.md) | Practice tasks replayed from history with hidden tests, checklist scoring and mutation checks |
| [12 Operations](../docs/12-operations.md) | Periodic jobs for stale MRs and host housekeeping; guarded launch from the dashboard |
| [13 Security](../docs/13-security.md) | Agent denied commit, push, network, questions and env files; reviewer read-only; tokens only in the jobs that need them |
| [14 Build-up](../docs/14-build-up.md) | Design docs → first runs → review and rework → measurement → dashboard → operations |
| [15 Improvement loop](../docs/15-improvement-loop.md) | Improvement rounds driven by measured findings; so far one large round with parallel streams split by file ownership |
