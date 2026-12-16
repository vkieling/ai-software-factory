# AI review

After the gates pass, a separate, read-only reviewer session reads the spec and the diff and
reports findings with severities. Blocking findings go back to the agent for a bounded number
of review-fix rounds; the rest reach the PR/MR for the human reviewer. The reviewer does not
replace human review: it removes the obvious problems so people can spend their time on design.

## Why a separate reviewer

- **Fresh context.** The agent is anchored on its own plan. A new session with only the spec,
  diff and repo sees what the change actually does.
- **Read-only.** The reviewer can read, search and run read-only commands. It cannot edit.
  Snapshot the workspace before review and discard the run if anything changed.
- **Optionally another model.** A different model or provider catches different mistakes.
  Measure it; don't assume it.

## Inputs

| Input | Why |
|---|---|
| Spec and acceptance criteria | what "done" means |
| Criteria the agent inferred (from the result file) | so the reviewer can judge whether the agent misread the goal |
| Diff per repository, with a size cap | what changed |
| Diff size per repo: production, test, doc lines | makes bloat visible without counting |
| Gate results | so it doesn't re-verify what the build and tests proved |
| Agent's assumptions and follow-ups | to check they are reasonable |
| Previous round's blocking findings (in fix rounds) | to check they were fixed |
| Pointers to repo rules (agent instruction files, coding standards) | the yardstick |

If the diff exceeds the cap, include a file list and let the reviewer read files itself;
a large diff is itself worth a finding.

## Checklist for the reviewer

1. **Acceptance.** Each criterion, from the spec and inferred: met, not met or unclear, with
   evidence (file and line, or test name). Missing an obvious expectation is a finding.
2. **Correctness.** Logic, error handling, concurrency and lifecycle, resource leaks,
   interface semantics.
3. **Tests.** New behaviour is tested once, at the lowest level that can see it.
4. **Bloat.** Redundant or trivial tests, tests of constants or generated code, tests that
   mirror the implementation, the same scenario at two levels, unused or defensive code,
   docs the spec doesn't need. Rule of thumb: test lines above about twice the production
   lines need a reason.
5. **History and ticket references** in code, comments, tests or docs.
6. **Stale references** to deleted or renamed names in docs, diagrams, instruction files.
7. **Contract consistency.** Interface, schema and permission changes are intended by the spec
   and consistent across all repos the change spans.
8. **Repo standards** and the style of the surrounding code.
9. **Secrets** and internal URLs.
10. **Scope creep.** Changes the spec doesn't need.

## Severity scale

| Severity | Meaning | Blocks? |
|---|---|---|
| critical | broken behaviour, security or permission problem, contract break | yes |
| high | acceptance criterion not met, new behaviour untested, likely bug; bloat that roughly doubles the diff | yes |
| medium | real problem with limited impact, edge case, bloat, history or stale reference | no, reported |
| low | style, minor | no, reported |

Design rules:

- **Hypothetical is at most medium.** A race no caller can produce or an input the system never
  sends is not high. If the reviewer can name a realistic path (a caller, a lifecycle event,
  a test that would fail), it's not hypothetical; rate it by impact.
- **Evidence or nothing.** Every finding names repo, file and line in the new code. Unsure
  findings are left out.
- **Cap the count** (around 15). A long list hides the important items and invites the
  agent to churn.

**Trade-off:** blocking only on critical and high keeps runs moving but lets medium bloat
through. Count medium findings in the run record and watch the trend.

## Documented repo rules are not taste

"Don't report matters of taste" is right, but it must not cover rules the repos write down.
If an instruction file says "update affected docs in the same change" or "no history in docs",
a violation is a finding. This keeps review consistent with what humans already agreed on and
gives the agent a citation it can act on.

## What not to report

- What gates already proved: it compiles, the listed tests pass, formatting.
- Pre-existing problems in code the change doesn't touch.
- Preferences not backed by a repo rule or a concrete risk.
- Suggestions to add features beyond the spec.

## Structured output

The reviewer answers with structured YAML and writes no files; the review stage saves the
answer as the review output `.factory/review.yaml`: a verdict, the acceptance list, and
findings with severity, repo, file, line, title, detail and suggestion. The factory parses it
tolerantly (unknown severities mapped to `low`, missing lines allowed) and treats an unparsable
answer as a review error, not as "no findings". Template:
[templates/agent-instructions/review.md](../templates/agent-instructions/review.md).

## Review-fix loop

```text
review → blocking findings? → fix round (agent) → checks → [rebuild, retest] → review again
```

- **Bounded rounds**, typically two or three.
- **Stop when blocking findings don't decrease.** If a re-review finds as many or more
  blocking findings as before the fix, further rounds rarely converge; stop and deliver
  as blocked or draft, with the findings.
- **Doc-only fixes skip the rebuild.** If a fix round changed only documentation and the
  doc checks (hygiene, stale references) pass, skip build and device tests and go straight
  to re-review. Any code change reruns the gates from build onwards.
- The fix prompt lists the blocking findings with location, detail and suggestion, and tells
  the agent it may disagree: a finding it judges wrong goes into the result file with a reason
  instead of a code change. The next review sees that reason.
- The re-review gets the previous findings and checks each one explicitly.

## How findings reach the PR/MR

- A short status line in the description: "AI review: 0 blocking, 2 medium, after 1 fix round".
- A table of remaining findings (severity, location, title), details collapsed.
- Acceptance criteria with met / not met / unclear.
- Optionally inline comments on the lines, if the forge API makes that easy.
- Unresolved blocking findings make the PR/MR a draft or label it clearly. Details in
  [09-delivery-and-rework.md](09-delivery-and-rework.md).

## Measuring the reviewer

A reviewer that finds nothing looks the same as one that works. Measure:

- **Recall versus humans.** For delivered PR/MRs, compare human review comments with the AI
  findings. Every human comment the reviewer could have seen from the diff and missed is a
  recall miss. Classify misses and turn frequent ones into checklist items or gates.
- **Precision.** Findings the agent or humans rejected with a good reason.
- **Rounds and convergence.** How often the loop stops because findings don't go down.
- **Shift to gates.** A finding category that recurs and is mechanically detectable
  (ticket keys, stale names) belongs in a deterministic gate ([07-quality-gates.md](07-quality-gates.md)).
- Evals give a controlled measure: plant known problems, check the reviewer flags them
  ([11-evals.md](11-evals.md)).

## Checklist

- [ ] Reviewer is a separate, read-only session; workspace changes discard the review.
- [ ] Inputs: spec, acceptance (spec and inferred), diff, diff size per repo, gate results, repo rules.
- [ ] Checklist covers acceptance, correctness, tests, bloat, history, stale refs, contracts, scope.
- [ ] Severity scale defined; only critical and high block; hypothetical is at most medium.
- [ ] Documented repo rules are enforced; taste and pre-existing issues are not reported.
- [ ] Output is structured, parsed tolerantly, unparsable treated as an error.
- [ ] Review-fix loop is bounded and stops when blocking findings don't decrease.
- [ ] Doc-only fixes skip rebuild but rerun doc checks.
- [ ] Remaining findings and acceptance status appear in the PR/MR.
- [ ] Reviewer recall versus human review is tracked; recurring findings become gates.
