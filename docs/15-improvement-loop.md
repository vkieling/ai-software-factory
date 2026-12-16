# The improvement loop

A factory gets better the same way it ships code: in measured, reviewed, parallel steps. This
guide describes a repeatable loop: measure real data, analyse it with parallel read-only
agents, rank findings, decide with the owner, implement in parallel streams split by file
ownership, merge one at a time with tests on the real runner, then measure again. One round
takes two to three days and pays for itself in shorter runs, smaller PR/MRs and fewer fix rounds.

## The loop at a glance

1. **Measure**: collect run records, transcripts, PR/MR diffs, human review threads, eval results.
2. **Analyse**: several read-only analysis agents, one question each, evidence required.
3. **Rank**: merge findings into one list, scored by gain and effort.
4. **Decide**: the factory owner picks items.
5. **Plan**: group chosen items into streams by file ownership.
6. **Implement**: one fresh agent per stream, each in its own worktree.
7. **Integrate**: review each diff, merge one stream at a time, test on the real runner.
8. **Second wave**: work that depends on merged streams.
9. **Measure again**: evals plus at least one real ticket, compared with the baseline.

Design rule: **no change without evidence before and a measurement after.**

## Step 1: measure

Gather the data into a read-only folder for the round. Typical sources:

| Source | Answers |
|---|---|
| Run records ([observability](10-observability.md)) | Where time and money go, which stages fail, how many fix rounds |
| Agent transcripts | What the agent does repeatedly by hand, where it gets lost |
| Reviewer transcripts and findings | What the reviewer flags, how rounds converge |
| Delivered PR/MR diffs | Size, share of tests and docs, unrequested changes |
| Human review threads | What people actually comment on |
| Eval results ([evals](11-evals.md)) | Quality baseline per task |
| Periodic job status ([operations](12-operations.md)) | Infra noise, broken main, flaky tests |

Use at least the last 20–30 runs, or all runs since the previous round. Remove secrets and
personal data before handing transcripts to analysis agents.

## Step 2: analyse with parallel agents

Run four to six analysis agents in parallel, each with one focused question. Examples that
worked well:

- Repetitive work in transcripts that a script or tool could replace.
- Static-analysis options: which formatters, linters and hygiene checks fit the repositories.
- Instruction bloat: which instruction rules show up in real diffs, which are ignored or
  harmful.
- Run time, cost and failure data: where the time goes, what causes failures.
- Human review comments compared with AI review findings: what people catch that the reviewer
  misses, and the other way round.

Rules for analysis agents:

- **Read-only.** They don't change the factory or the products.
- **Evidence for every claim:** run IDs, file paths, line ranges, counts.
- **Proposals with effort and gain**, in a fixed table format, so merging is mechanical.
- **Say what they did not look at.** Gaps are useful too.

### Prompt skeleton: analysis agent

```text
You are an analysis agent for an AI software factory. Read only; change nothing.

Question: <one focused question>
Data: <paths to run records / transcripts / diffs / review threads>, covering <period>.
Context: <one paragraph: stages, gates, what the factory delivers>.

Do:
1. Study the data. Count, don't guess.
2. List findings. For each: what you saw, evidence (run IDs, file:line, counts),
   proposed change, files it would touch, effort (S/M/L), expected gain (S/M/L) and how
   to measure it.
3. List what you could not check.

Output: a Markdown file at <path> with a findings table (format below), then details.
Keep it under <N> lines. No secrets, no personal names.
```

## Step 3: rank findings

Merge all reports into one list. Remove duplicates, keep the best evidence, and score.

### Findings table template

The rows are illustrative (example values), showing the format and typical findings.

| # | Finding | Evidence | Proposed change | Files | Effort | Gain | Score | Measure |
|---|---|---|---|---|---|---|---|---|
| 1 | Agents write build and test commands by hand in most runs | 18 of 24 transcripts | One check command that builds, tests and prints relevant log lines | agent tools | M | L | 6 | Steps per run, fix rounds |
| 2 | Reviewer only penalises missing tests | 0 findings on test bloat, many human comments | Reviewer rule on proportional tests and docs | reviewer prompt | S | M | 6 | Lines of tests per PR/MR |
| 3 | Failures blamed on the agent when main was broken | 4 of 30 failures | Build main first, classify as product | build stage | M | M | 4 | Failure category share |

Scoring: gain (S=1, M=2, L=3) × (4 − effort). Use the score to sort, not to decide.

Common findings, so you know what to look for:

- Test and doc bloat in agent PR/MRs.
- A reviewer that rewards more code and penalises only missing things.
- No deterministic formatting or lint gates, so review rounds spend time on style.
- Review-fix loops that take most of the review time without converging.
- Failures counted against the agent when main itself was broken.
- Agents hand-writing build and test commands and log searches in every run.

## Step 4: decide with the owner

Show the ranked list to the factory owner. They choose items, defer others, and may add
constraints (for example "don't touch the delivery format this round"). Record the choice and
the reasons. Deferred items go to the next round's starting list.

Trade-off: big rounds give more change per measurement, small rounds make cause and effect
clearer. Five to ten items per round worked well.

## Step 5: plan streams by file ownership

Group chosen items into work streams so that **each file belongs to exactly one stream.** Two
agents editing the same file is the main source of merge pain.

Typical streams:

| Stream | Owns |
|---|---|
| Instructions | Agent and reviewer instruction files |
| Agent tools | Helper commands the agent calls |
| Build checks | Gate scripts and stage configuration for build and verify |
| Review and fix loop | Review stage, fix-round logic, loop limits |
| Rework and delivery text | PR/MR text, titles, rework input |
| Operations | Periodic jobs, dashboard, records |

For each stream write: items, owned files, files it may read, interfaces it relies on, tests to
add, and how to verify. Mark items that depend on another stream as **second wave**.

## Step 6: implement in parallel worktrees

Create one git worktree and branch per stream from the same base. Start one fresh agent per
stream. Fresh agents carry no assumptions from the analysis and stay inside their brief.

### Prompt skeleton: implementation agent

```text
You implement one work stream of a factory improvement round.

Worktree: <path> (branch <name>). Work only here. Do not merge or push.
Items: <numbered list, each with evidence and expected gain>.
You own: <files/dirs>. You may read anything. Do not edit other files; if you need a
change there, describe it in your final message.
Constraints: <project conventions, language version, style, no secrets>.
Tests: add or update tests for every behaviour change; run <test command>.
Done when: tests pass, diff is minimal, each item is addressed or explicitly skipped
with a reason.
Final message: per item what changed, files, test results, open questions.
```

## Step 7: review, merge one at a time, test on the real runner

The coordinator (a person, or a coordinating agent with a person approving) handles
integration:

1. Read each diff. Fix small issues directly; send larger ones back.
2. Merge **one stream at a time** into the main branch.
3. After each merge, run the **full** test suite on the real runner, not only locally.
   Runner-specific differences (old language versions, missing tools, paths) show up here.
4. Deploy the factory only when no run is in flight ([operations](12-operations.md)).

Design rule: merge order follows risk, lowest first. A failing stream then doesn't block the
others.

## Step 8: second wave

Some items need merged results from the first wave, for example one combined check command
that calls the new format, lint and test gates. Brief them like the first wave, based on the
new main branch.

## Step 9: measure again

- Run the eval set and compare with the baseline score, run time, fix rounds and cost.
- Run at least one real ticket end to end and compare its PR/MR with similar earlier ones.
- Record the before and after numbers in a short rollout note.
- Keep what improved; revert or rework what didn't.

## Cadence

| Situation | Cadence |
|---|---|
| First months of a factory | One round every two to four weeks |
| Stable factory | One round per month or per 30–50 runs |
| After a model or platform change | One focused round right away |
| Between rounds | Collect ideas in a backlog; no ad-hoc changes without evidence |

## Lessons

- Analysis agents found things nobody suspected, because they read all transcripts, not the
  memorable ones.
- Splitting by file ownership made six parallel streams merge without conflicts.
- Testing on the real runner after each merge caught issues that local tests could not.
- Measuring after the round kept the team honest about which changes helped.

## Checklist

- [ ] Data collected and redacted for the period
- [ ] Analysis agents briefed read-only with one question each
- [ ] Findings merged into one ranked table with evidence
- [ ] Owner decision recorded
- [ ] Streams split so each file has one owner
- [ ] Each stream merged alone and tested on the real runner
- [ ] Second wave done on the new main
- [ ] Before/after numbers recorded
