---
name: factory-delivery
description: Phase 7 of the factory setup. Generates <factory>/runner/deliver.sh (secret scan, branch per task type, one PR/MR per repo with sibling links, bot identity, labels, never merge, dry run), the PR/MR description template and <factory>/runner/rework-collect.sh plus the rework delivery path (unresolved threads incl. bot reviewers, lease-protected rebase, reply per thread). Use for "delivery", "open PR/MR", "push branches", "rework from review comments", "deliver stage".
---

# factory-delivery

Turns verified agent changes into branches and PR/MRs that people review and merge. Background:
docs/04-git-flows.md, docs/09-delivery-and-rework.md, docs/13-security.md (tokens, secret scan).

## 1. Read state

- Read `<factory>/setup/answers.yaml`. Use `assess.hosting`, `assess.repos`, `assess.tracker`,
  `design.first_task_type`, `design.later_task_types`, `design.runner`,
  `agent_setup.result_schema`.
- Skip every question below whose answer already exists under `delivery:`.
- Stop and run the missing phase if `<factory>/runner/lib/redact.sh` (phase 3) or the result file
  schema (phase 4) does not exist yet.

## 2. Inspect the project

- `git remote -v` per repo → GitHub or GitLab host, default branch (`git symbolic-ref refs/remotes/origin/HEAD`).
- Existing labels (`gh label list` / `glab label list`) if the CLI is authenticated; otherwise skip.
- Existing PR/MR templates (`.github/pull_request_template.md`, `.gitlab/merge_request_templates/`),
  commit conventions (commitlint config, recent `git log --format=%s -20`), trailer format.
- `docs/adr/` or `decisions/` folders → whether to offer an ADR section.
- Existing secret scanners (gitleaks, trufflehog config, pre-commit hooks).

## 3. Ask (max 4 per round, propose from findings)

1. **Forge** — "Your remotes point to <host>. Deliver to:" GitHub (PRs via `gh`/REST) ·
   GitLab (MRs via `glab`/REST) · both (per repo). Default: what the remotes show (recommended).
2. **Bot account and token** — "Delivery pushes as a technical user without merge rights:"
   dedicated bot/machine user with fine-grained token (recommended) · GitHub App / GitLab
   project access token · personal token for a pilot (needs owner + expiry note). Then confirm
   scope: GitHub `contents:write`, `pull_requests:write`, `issues:write` (labels) on listed repos
   only; GitLab `api` + `write_repository` with Developer role. The secret is `GIT_BOT_TOKEN`,
   scoped to the deliver stage; tell the user where to set it, never ask for the value.
   Several repos: one bot user with access to all of them and one token (recommended). With
   per-repo tokens (GitLab project access tokens, GitHub App installations per repo) set
   `GIT_BOT_TOKEN_<REPO>` (repo dir name upper-cased, non-alphanumerics → `_`, e.g.
   `GIT_BOT_TOKEN_ORDERS_API`); `deliver.sh` uses it when set, else `GIT_BOT_TOKEN`.
   Also ask the bot's user name and commit email (GitHub noreply: `<id>+<name>@users.noreply.github.com`).
3. **Labels** — factory label: `ai-factory` (recommended) · custom name; plus type labels
   (`feature`, `bugfix`, …) yes/no (recommended: no at start); `blocked` drafts: publish blocked
   partial work as draft (recommended: no, stop instead).
4. **PR/MR state** — ready for review (recommended) · draft until product CI is green.

Second round:

5. **Description sections** — keep all of templates/pr-description.md (recommended) or drop:
   contact person (from launcher) · how to test (from spec `verify`) · ADR links (only if a
   decisions folder exists) · run details block.
6. **Commit trailer** — `Issue-ID: <TICKET>` (recommended) · `Refs: <TICKET>` · existing team format found in step 2.
   **Branch name** — only if step 2 found a convention (branch protection patterns, CONTRIBUTING,
   names of recent merged branches): keep the team format (recommended) · factory default
   `<type>/<TICKET>-<slug>`. Without a convention use the default without asking.
7. **Rework trigger** — manual launch with mode `rework` (recommended to start) · periodic job
   scanning factory PR/MRs for new unresolved threads (hourly/daily) · both. Also: rebase on
   rework: rebase factory-only branches with lease push, merge main otherwise (recommended) · always merge main.
   (Two decisions; ask them as two questions if the user hesitates.)
8. **Thread replies** — reply in each thread, humans resolve (recommended) · reply and resolve.

## 4. Confirm

Show: files to create, forge, bot identity name/email, label, branch format
(team convention or `<type>/<TICKET>-<slug>`), type mapping from the design's task types, trailer, rework trigger.
Get a yes.

## 5. Generate

Copy the reference scripts and set the variables at their top from the answers; the logic stays.

- **`<factory>/runner/deliver.sh`** ← `templates/runner/deliver.sh` (with `lib/subject.sh`;
  uses `lib/checks.sh`, `lib/record.sh`, `lib/redact.sh`). Settings: `FORGE`, `FORGE_API`,
  `BOT_NAME`, `BOT_EMAIL`, `LABEL`, `PR_STATE`, `BLOCKED_POLICY`, `BRANCH_FORMAT`, `TRAILER`,
  `RESOLVE_THREADS`, `MERGE_ORDER` (contract repo first), `SECTIONS`. Mode from
  `.factory/mode` (written by prepare): `real`, `rework`, `dry-run` (= `--dry-run`: prints every
  push/API call and the rendered descriptions, pushes nothing), `eval` (records `skipped`,
  delivers nothing). The stage record comes from `record_trap deliver`; every forge API call is
  checked and a failure ends the stage `failed` with reason `infra: forge API <call>` (push
  failures: `push failed …`).
  Steps:
  0. `check_result` (same validator as `factory-check result`) must pass; `status: done`, or
     `blocked` → stop (`BLOCKED_POLICY=stop`) or draft with "BLOCKED: …" first (`draft`). A
     review verdict `fail` kept by `REVIEW_ON_BLOCKED=draft` also makes a draft.
  1. Stage all changes per repo, minus `FACTORY_EXCLUDE` (`.factory/`, copied agent configs,
     AGENTS.md copy, the in-repo factory folder); repos without changes are skipped.
  2. Scan the staged diff of **all** repos before any push: secrets in added lines (`SECRET_RE`,
     realistic token lengths), blocked paths (`.env`, `.factory/`, build output: `__pycache__/`,
     `*.pyc`, `node_modules/`, `dist/`, `build/`, `target/`, `.gradle/`, `*.class`, `*.o`, …)
     and binary files. Any hit → unstage, `record_end deliver failed secret-scan`, hits printed
     through `redact` only. Add the project's own scanner (gitleaks …) here if it has one.
  3. Branch from `BRANCH_FORMAT` (`{type}`, `{ticket}`, `{slug}`), same name in every repo; type
     map feature→feat, bugfix→fix, test, docs, refactor, else chore.
  4. Commit as the bot. Subject from `commit_subject` (`lib/subject.sh`): `type(scope): text`,
     **≤ 60 characters including the prefix**; scope = repo name (multi-repo) or the single
     top-level dir all files share (single repo; none if mixed or generic like `src`); lead verb
     mapped to imperative (Fixed/Fixes → Fix; extend the map); trailing clauses, then words, then
     dangling articles/prepositions dropped; never mid-word, never `…`. Body: summary,
     assumptions, run URL, trailer.
  5. Push with the token through a `GIT_ASKPASS` helper (never in URL/argv); rework pushes with
     `--force-with-lease=refs/heads/<b>:<recorded head>`.
  6. Create or reuse the PR/MR (label, ready/draft, GitLab `remove_source_branch`); description
     rendered by plain code from `result.yaml`, `spec.yaml`, `review.yaml`, stage records.
  7. Rewrite every description with sibling links and merge order. Rework: append a "Rework"
     section and reply once per thread from `review_responses` (GitHub GraphQL
     `addPullRequestReviewThreadReply`; GitLab discussion notes); resolve only if
     `RESOLVE_THREADS=1`.
  8. `.factory/delivery.json` (`{"<repo>": {branch, sha, pr_url}}`) for `report.sh`.
  No merge call exists anywhere; `deliver.sh --self-test` greps both delivery scripts for
  `grep -nE '/merge([^_a-z]|$)|(gh|glab) (pr|mr) merge'` and proves the regex catches the real
  merge calls (`PUT /repos/o/r/pulls/N/merge`, `PUT /projects/:id/merge_requests/N/merge`,
  `gh pr merge`, `glab mr merge`) but not `merge_requests` listings or notes.
- **`<factory>/runner/rework-collect.sh`** ← `templates/runner/rework-collect.sh` (rework mode,
  after prepare; `GIT_READ_TOKEN`). Per repo: the open PR/MR with the label whose branch contains
  the ticket key; author must be the bot; more than one → stop. Keeps unresolved threads whose
  last comment isn't the bot's, from bot reviewers (tagged `source: bot`; GitHub `__typename:
  Bot`, or logins in `BOT_REVIEWERS`) or from people with reviewer rights:
  GitHub comment `authorAssociation` in `OWNER|MEMBER|COLLABORATOR`; GitLab project member
  `access_level ≥ 30` (Developer) from `GET /projects/:id/members/all`. Writes
  `.factory/threads.json` and `.factory/rework-heads.json`; no threads and no launcher notes →
  `.factory/nothing-to-do`, exit 0. Then updates branches locally: rebase if every commit since
  the merge base is the bot's, else merge the default branch. No push.
- `<factory>/templates/pr-description.md`: copy templates/pr-description.md as the reference shape
  of the description; drop deselected sections from `SECTIONS` in `deliver.sh` too.
- If rework trigger includes periodic: add a job entry stub next to the runner pipeline
  (see docs/12-operations.md "Job contract"); do not enable it.

## 6. Verify

- `bash -n` (and `shellcheck` if available) on `deliver.sh`, `rework-collect.sh`, `lib/subject.sh`.
- `bash <factory>/runner/deliver.sh --self-test`: never-merge regex against the four merge calls,
  self-grep of both scripts, secret scan blocks a realistic-length fake token and
  `__pycache__/*.pyc`, `.factory/` never staged, subject tests, eval mode recorded as
  `skipped`, unreachable forge API recorded as `infra: forge API`.
- `bash <factory>/runner/rework-collect.sh --self-test`: fixture threads (member kept, resolved,
  bot-answered and outsider dropped, bot reviewer kept as `source: bot`, GitLab access levels).
- `bash <factory>/runner/lib/subject.sh --self-test`; show the user the subjects for 3 long
  summaries from recent history.
- Dry run: `TICKET=<sample> <factory>/runner/deliver.sh --dry-run` in a scratch
  workspace with `templates/result-file.example.yaml` as `.factory/result.yaml` and a throwaway
  change; check branch, subject length, description; then plant a fake token and expect
  `secret-scan`.

## 7. Update state

Write under `delivery:` in `answers.yaml`: `forge`, `bot_user`, `bot_email`, `token_scope`,
`token_vars` (`GIT_BOT_TOKEN` or the per-repo names), `branch_format`,
`label`, `type_labels`, `pr_state`, `sections`, `trailer`, `rework_trigger`, `rework_update`
(rebase | merge), `resolve_threads`, `generated`. Mark phase 7 done in `progress.md` with the
generated files.

## 8. Next

Tell the user: create the bot account and secret `GIT_BOT_TOKEN` (or `GIT_BOT_TOKEN_<REPO>`
per repo; no merge rights, owner and expiry noted), then do one real dry run on a pilot ticket. Next phase: `factory-observability`.
