# Git flows: branches, PR/MRs and multi-repo changes

The factory delivers like a careful colleague: one branch per ticket and repository, a clear
commit, a PR/MR ready for review, and it never merges. This document covers naming, the review
flow, coordinated changes across several repositories, and how rework keeps open PR/MRs current
with main safely.

## Branch naming

Use a predictable pattern so tools and people recognise factory branches:

```
<type>/<TICKET>-<short-slug>
e.g. feat/PROJ-123-add-retry-timeout
```

- `type` from the task type: `feat`, `fix`, `test`, `docs`, `refactor`, `chore`.
- The same branch name in every repository of a multi-repo change; it makes cross-linking and
  lookup trivial.
- Keep slugs ASCII, lowercase, short; strip tracker decorations like bracket tags from titles.
- Design rule: the pattern is part of the trust check for rework (below), so keep it strict.

## Commits

- Conventional Commits: `type(scope): subject`, subject from the result file's one-sentence
  summary, imperative, no ticket bracket tags.
- Body: what and why in a few lines; assumptions when the spec was silent.
- Trailer with the ticket reference in the team's format (for example `Issue-ID: PROJ-123`).
- Author and committer: the factory's technical user. This identifies factory commits and later
  allows safe rewriting.
- One commit per repository per run keeps history tidy; rework adds commits or is rebased (see
  below), following the team's preference.

## PR/MR flow

1. Deliver pushes the branch and opens a PR/MR **ready for review** (or draft, if your team
   prefers draft until CI is green).
2. Apply a label such as `ai-factory` so factory work is easy to filter.
3. Description: goal, what changed per repository, assumptions, verification done, AI review
   findings that were not fixed, links to related PR/MRs, ticket link, run link. See
   [09-delivery-and-rework](09-delivery-and-rework.md).
4. Product CI runs as on any PR/MR. Code owners review.
5. People merge. The technical user has no merge rights on protected branches; the factory has no
   merge code path.

**Never merge.** Not after green CI, not for "trivial" changes, not in a periodic job. The
trade-off is human latency; the benefit is that responsibility for main never moves to the
factory.

## Multi-repository changes

One ticket can span several repositories, for example an interface contract, a backend that
implements it, and a client that uses it.

**One run, one agent session, all repos.** The agent sees every affected repository, so it keeps
contract and consumers consistent. Gates build and test the combination.

**Contract first.** Changes to shared interfaces, schemas or published APIs start in the
repository that owns the contract; implementations and consumers follow in the same run.

**Coordinated PR/MRs.**

- One PR/MR per repository, same branch name, each listing the others with links.
- State the **merge order** in each description: contract, then implementation, then consumers.
- When the forge supports dependencies (merge request dependencies, stacked PRs, merge trains),
  use them to enforce order.

**Temporarily inconsistent main.** Between the first and the last merge, main of one repository
may reference something not yet merged in another, or build only with the matching change.

- Prefer additive, backwards-compatible contract changes (new fields, new methods, defaults), so
  each merge leaves every main buildable. Instruct the agent and the reviewer to check this.
- When a breaking change is unavoidable, say so in all descriptions, ask reviewers to merge
  together, and expect product CI on the later PR/MRs to need a re-run after the earlier merge.
- The factory's own gates build all repositories at the branch state, so they prove the
  combination works, not each merge step. Frozen or versioned contracts help: a new version is
  added, old ones keep working.
- Rework after a partial merge: the merged repository's branch is gone; prepare takes it from
  main and only updates the remaining open PR/MRs.

```mermaid
flowchart LR
  C[PR/MR: contract repo] -->|merge 1| M1[main contract]
  I[PR/MR: implementation repo] -->|merge 2| M2[main impl]
  U[PR/MR: client repo] -->|merge 3| M3[main client]
  C -.links.- I -.links.- U
```

## Rework: keeping open PR/MRs current

PR/MRs wait in review while main moves. Reviewers ask for changes or "rebase on main". A rework
run handles both: it updates the branches, then addresses unresolved comments.

### Update from main, safely

Before the agent runs, prepare brings each open factory branch up to latest main.

**Eligibility, all required; otherwise stop and touch nothing:**

- The branch matches the factory pattern for this ticket and is not main or protected.
- The PR/MR carries the factory label.
- The PR/MR was **created by the factory's technical user**. The author is set by the forge and
  cannot be edited, unlike labels or descriptions, so it is the real trust signal.

**Rebase or merge:**

- If every commit since the merge base was authored and committed by the technical user, rebase
  onto main: the factory rewrites only its own commits.
- If a person pushed commits to the branch, do not rewrite their work: merge main into the
  branch with a normal merge commit and push without force.

**Conflicts:** let the agent resolve them in a dedicated step with the conflicting files, both
sides and the spec as context, then run the normal gates. If the agent cannot resolve them, stop
with a clear status rather than pushing a guess.

**Lease-protected push:**

- Prepare records each branch head it fetched.
- Before pushing anything, deliver checks all branches are still at their recorded heads; if one
  moved (someone pushed meanwhile), stop before any push.
- Push rebased branches with `git push --force-with-lease=refs/heads/<branch>:<recorded-head>`,
  never plain `--force`. The delivery code refuses a lease push on a branch that fails the
  eligibility checks.

Trade-off: force pushes reset review diffs on some forges. The clean, linear history and the
removal of manual "rebase and re-run" steps are worth it; reviewers see the new head with a short
note explaining it was rebased.

### Address comments

- Input: unresolved review threads on the factory PR/MRs, with file and line context.
- The agent changes code, the usual gates and review run, deliver pushes and replies in each
  addressed thread with what changed (resolving is left to the reviewer, unless the team prefers
  otherwise).
- A rework with no code change is still rebuilt and verified, so "updated from main" means
  "tested on latest main".

A periodic job can apply the same rules to all stale factory PR/MRs; see
[09-delivery-and-rework](09-delivery-and-rework.md#keeping-prmrs-fresh).

## Checklist

- [ ] Strict branch pattern `<type>/<TICKET>-<slug>`, same name across repositories.
- [ ] Conventional commits with ticket trailer, authored by the technical user.
- [ ] PR/MRs labelled, cross-linked, with merge order stated; no merge code path exists.
- [ ] Contract changes first and backwards-compatible where possible.
- [ ] Rework checks pattern, label and author before touching a branch.
- [ ] Only factory-only branches are rebased; others get a merge commit.
- [ ] Rebased branches pushed only with `--force-with-lease` against the recorded head.
- [ ] Conflicts resolved by the agent and re-verified, or the run stops cleanly.
