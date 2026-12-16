# Spec and intake

The spec is the small, machine-readable part of a ticket that the factory works from: a few
required fields the pipeline relies on, and a free-form body the agent reads on a best-effort
basis. Intake finds the spec, checks it safely and strictly, freezes a snapshot for the run, and
routes the work by task type. This chapter covers spec design, validation, task types and
routing, inferred acceptance criteria, and how to spot tickets that are a poor fit.

## Design goals

- **Easy to write.** A developer fills in a spec in two minutes from a template. Three lines are
  enough to start a run.
- **Strict where machines read it, forgiving where the agent reads it.** The pipeline needs a
  version marker and valid routing values; the agent can cope with a vague goal and records what
  it assumed.
- **One ticket, one spec, one change set.** Every run maps to exactly one set of branches and
  PR/MRs, so rework and records stay simple.
- **Reproducible.** The spec a run used is stored with the run, so you can always answer "what
  did the agent actually see?".

## Envelope and body

Split the spec into two parts with different rules.

| Part | Read by | Rule on bad input |
|---|---|---|
| Envelope: version marker, `kind`, `targets`, `repos` | pipeline | Fail at intake with a clear message |
| Body: `goal`, `context`, `acceptance`, `verify`, `constraints`, `out_of_scope`, `details` | agent, reviewer | Best effort; the agent fills gaps and lists assumptions |

Design rule: keep the envelope tiny. Every required field is a reason for a run to fail before it
starts. In the case study only the version marker ended up required; `kind`, `targets` and
`repos` became optional with sensible defaults once the agent proved it could choose them.

## Fields

| Field | Required | Purpose | Default when omitted |
|---|---|---|---|
| `factory` | yes | Version marker (`v1`). Identifies the block and its schema | none: no marker, no spec |
| `kind` | no | Task type; selects the workflow file and branch prefix | The agent receives all task-type sections, picks one and reports it in the result file |
| `targets` | no | Build/test target(s), e.g. a device or browser profile | The project's main target |
| `repos` | no | Repositories expected to change (a hint, not a fence) | The agent decides from the goal |
| `goal` | recommended | What should be true when done, 1–2 sentences | Derived from the ticket text |
| `context` | no | Background, links, logs, related docs | Ticket text outside the spec |
| `acceptance` | recommended | Observable criteria; also the reviewer's checklist | Inferred by the agent (see below) |
| `verify` | no | Test modules or manual steps to focus on | The task type's default checks |
| `constraints` | no | Things not to do | none |
| `out_of_scope` | no | Explicit exclusions | none |
| `details` | no | Task-type-specific hints (e.g. `observed`/`expected` for a bug) | none |

Optional fields some teams add: `risk` (`low | normal | contract`, raising emphasis on
compatibility) and `deliver` (`pr | report`). Add them only when the pipeline actually does
something different with them.

Trade-off: optional `kind` makes specs easier to write but moves one decision to the agent. Show
"chosen by the agent" in the PR/MR so reviewers notice a wrong choice. Unknown extra fields are
passed to the agent as context rather than rejected, so a team can experiment without a schema
change.

A ready-to-copy template with an example per task type is in
[templates/spec-template.md](../templates/spec-template.md).

## Where the spec lives

Put the spec in a **fenced code block in the ticket description** (YAML is a good fit: readable,
comments allowed, supported by most issue-tracker editors). Text outside the block is still
useful: pass it to the agent as extra context.

- Find the block by its marker (`factory: v1`), not by its position.
- Support one fallback source for when the tracker is unavailable, e.g. a request file in the
  factory repository with the same content. Use one lookup order and log which source was used.
- For independent changes, use sub-tickets with one spec each. Each gets its own branches,
  PR/MRs and rework.

Rich-text trackers store descriptions as a document tree, not plain text. Read code blocks from
that tree (and from panels or quotes that may wrap them) instead of scraping rendered text.

## Intake validation

Intake is the first stage and the cheapest place to stop a bad run. It runs before any build slot
or model tokens are spent.

| Check | Why | On failure |
|---|---|---|
| Ticket is real and readable with the factory's own credentials | Runs must start from a verified source, not from text pasted by a launcher | Stop: "ticket could not be read or verified" |
| Ticket key matches an allow-listed project | Keeps the factory on tickets it is meant for | Stop |
| Exactly one spec block | Two blocks mean two change sets; guessing which one is wrong | Stop and name both |
| Size limits on the spec and the description | Bounded prompts, bounded parsing cost | Stop: "spec too large" with the limit |
| Safe parse | Untrusted text must not create objects or expand aliases | Stop: "spec is not valid YAML" with line and hint |
| Envelope values valid | Routing depends on them | Stop with allowed values |
| Body consistency (e.g. `kind: docs` with `risk: contract`) | Probably a mistake, but not fatal | Warning in the intake log; continue |
| No open factory PR/MR for the ticket (new runs) | Avoid overwriting work in review | Stop, suggest a rework run |

### Parse safely, but don't be paranoid about plain text

Use a safe loader (no custom types, no code execution) and limit nesting depth and node count.
Reject anchors and aliases on real nodes so a small spec cannot expand into a huge one.

Lesson learned: decide "unsafe" from the parser's events, not from regular expressions over the
raw text. An early check rejected any word starting with `!`, `&` or `*` as a YAML tag, anchor or
alias, which refused a perfectly good spec mentioning "the interface change in PR/MR !44". Text
such as `!44`, Markdown `*` bullets, or `&` inside a sentence is content. Only tags, anchors and
aliases that the parser actually attaches to nodes are syntax.

Design rule: every intake rejection carries a short reason code and a human message, both in the
run log and on the dashboard. A spec that can never work (too large, invalid YAML, unsafe) ends
the attempt immediately; do not retry it.

### Help authors avoid YAML traps

The common trap: a single-line value containing `: ` (for example
`observed: fails with "Empty result for: X"`) is not valid YAML. Teach the block style in the
template:

```yaml
goal: >
  The text goes on the next lines, indented.
  Colons: quotes, and !marks are fine here.
```

Put the parser's line number and this tip in the error message.

## Snapshot the spec per run

At intake, normalise the parsed spec (sorted keys, no anchors), store it as a run artifact, and
record its hash in the run record and the PR/MR description.

- Later ticket edits do not change a running job; start a new run to pick them up.
- Reworks reuse the spec from the last delivery unless the ticket changed on purpose.
- Redact anything secret-shaped before storing; keep the snapshot as long as the PR/MR exists.
- When asking "why did the agent do that?", the snapshot is the first thing to read.

## Task types and routing

`kind` selects a task-type workflow file that is added to the common instructions (see
[06-agent-instructions.md](06-agent-instructions.md)) and the branch prefix (see
[04-git-flows.md](04-git-flows.md)). The deterministic gates are the same for every type: the
type changes what the agent focuses on, not what is checked.

| Type | Agent focus | Agent's own checks | Expected output | Branch prefix |
|---|---|---|---|---|
| `feature` | Implement goal and acceptance; call out public API changes | Tests of the touched modules; API compatibility check | Code + tests, API changes listed | `feat/` |
| `bugfix` | Reproduce, fix root cause, regression test | Regression test red without the fix, green with it | Fix + one regression test | `fix/` |
| `test` | Add or extend tests; no production change unless a test exposes a real bug | New/changed test modules | Test-only changes where possible | `test/` |
| `docs` | Make docs match the code; no behaviour change | Read-through against the code | Doc changes | `docs/` |
| `<recipe>` (e.g. add-a-config-property) | Follow the project's own guide for a recurring change | The guide's checks | Changes across the layers the guide names | `feat/` |

What each type needs from the spec:

- **feature:** a goal and ideally 2–4 acceptance criteria; `out_of_scope` when the feature has an
  obvious bigger version.
- **bugfix:** `details.observed`, `details.expected`, and a reproduction or log excerpt in
  `context`. Without a reproduction the agent reasons from code, which works for clear bugs only.
- **test:** what behaviour to cover and at which level.
- **docs:** which doc or topic, and what is wrong in it.
- **recipe types:** the recipe's inputs in `details` (name, type, default, source).

Design rule: add a recipe type only for a change the team makes often and has a written guide
for. The guide is the instruction; the type file just points at it.

Paths are not restricted by type. A docs ticket that needs a one-line code fix to make an example
true should be able to do it; the reviewer flags scope creep instead.

Environment instructions are routed separately from type: add an environment file (e.g. for a
second build system) only when the change touches that environment. This keeps the prompt small
for the common case.

## Inferred acceptance criteria

Many tickets arrive without acceptance criteria. Instead of failing, let the agent derive them:

- **When:** the spec has no `acceptance`, or misses an expectation the goal clearly implies.
- **How many:** at most three, written before implementing.
- **What:** observable behaviour ("the setting survives a restart"), not tests ("add a test
  for X") and not implementation steps.
- **Not growing:** no new criteria during fix rounds to justify extra work. Problems found
  beyond the ticket go to follow-ups.
- **Visible:** the PR/MR lists them under their own heading, so reviewers can check the agent's
  reading of the ticket; the reviewer checks spec and inferred criteria alike and flags an
  inferred one that misreads the goal.

Trade-off: inference keeps vague tickets moving, at the cost of an occasional misread. Making the
reading explicit turns a silent misunderstanding into a one-line review comment.

## Poor-fit tickets

The factory is good at well-bounded changes in code the agent can build and test. Recognise the
others early and route them to people.

| Signal | Why it struggles | Better path |
|---|---|---|
| Goal is a question ("investigate why…", "evaluate…") | No change set to verify | Human spike, then a factory ticket per outcome |
| Needs hardware, a real backend, or a manual test the runner lacks | Gates cannot verify it | Factory drafts, human verifies; or extend the test setup first |
| Large redesign across many modules | Too big for one reviewable PR/MR | Split into sub-tickets with one spec each |
| Depends on decisions not yet made (naming, product behaviour) | Agent will guess | Decide first, write the decision into `constraints` |
| Frozen contracts or published interfaces must change | High blast radius | Human-led change; factory for follow-up adoption |
| Touches CI, ownership files, versions | Out of the agent's limits by design | Human change |

The agent itself is told to prefer finishing with documented assumptions over stopping, and to
report `blocked` only for real stop conditions. A blocked result with a clear reason is a useful
signal that the ticket belongs in this table; record it as failure category *input*.

## Checklist

- [ ] Spec template with a version marker as the only required field
- [ ] Optional `kind`, `targets`, `repos` with documented defaults
- [ ] Spec read from a fenced block in the verified ticket; one fallback source
- [ ] Exactly one spec block; size limits; safe parser with depth/alias limits
- [ ] Plain text like `!44`, `*` or `&` accepted as content
- [ ] Every rejection has a reason code and a human message; unusable specs not retried
- [ ] Normalised spec snapshot and hash stored per run and shown in the PR/MR
- [ ] Task-type table: focus, agent checks, branch prefix
- [ ] Inferred acceptance criteria: at most three, behaviour, listed in the PR/MR
- [ ] Poor-fit signals documented for ticket authors
