# Security: guardrails and threat model

A factory runs an AI agent on untrusted text with access to source code and build machines, and
it holds credentials that can push to your repositories. Its safety comes from layers: least
privilege, a sandboxed agent without delivery credentials, a read-only reviewer, secret scanning
before push, authenticated launching, people merging, and a full audit trail. This document
describes the threat model and each guardrail.

## Assets

- Product source code and the integrity of branches and PR/MRs.
- Credentials: forge token for delivery, tracker token, model API key, artifact repository
  tokens.
- The runner host and shared build resources (time, disk, the one build slot).
- Run records and retained specs (may contain internal information).
- The factory's own repository: pipeline, prompts, permission configs.

## Actors and entry points

| Actor | Entry point | Concern |
|---|---|---|
| Ticket author | Spec text | Mistaken or malicious instructions (prompt injection) |
| PR/MR commenter | Review threads used by rework | Injection through comments |
| Code and dependencies | Files the agent reads | Injection through comments, docs, test data |
| Launcher user | Dashboard / CI trigger | Unauthorised runs, resource exhaustion |
| Agent | Shell in the workspace | Doing more than asked, leaking data, touching credentials |
| Host users | Shared runner | Reading factory secrets or workspace |
| Factory maintainers | Factory repo | Changes to prompts and permissions |

## Least-privilege tokens

- **Delivery token**: a technical user, bot or app account with access only to the product
  repositories; scopes for read, push branches and create PR/MRs; **no merge rights** on
  protected branches. Exists only in the deliver stage.
- **Tracker token**: read-only, scoped to the project; only in intake.
- **Model API key** (`MODEL_API_KEY`): a CI or runner secret, exported only into the
  environment of the agent sessions (implement, fix rounds in build/verify, review). The runtime
  config references it via the environment (for example OpenCode `{env:MODEL_API_KEY}`); it is
  never written to a file: not to the workspace, the factory repo or the runtime's home config.
- **Read-only uses** (dashboard, idle checks, status polling) use a read-only token or a strictly
  GET-only client.
- Prefer project or app tokens over personal tokens; when a personal token is unavoidable (for
  example to sync a large tree), document it, keep it out of the agent's reach and plan its
  replacement.
- Every token has an owner, an expiry date and a rotation note.

Trade-off: more tokens to manage. The payoff is that compromising one stage does not compromise
delivery.

## Agent permission config

The agent's runtime config is a security control; keep it in the factory repo and review changes
like code.

- **Allow**: read the workspace; edit product repository paths and the scratch directory `.factory/`; run build,
  test and read-only helper commands.
- **Deny**: `git push`, forge and tracker CLIs, credential helpers, reading the factory user's
  config and token files, editing the factory's own scripts and instructions in the workspace.
- **Environment**: start with a cleaned environment; remove CI, forge, tracker and factory
  variables by prefix as a second layer behind scoped secrets.
- **Network**: model endpoint and needed mirrors only, where the platform allows egress control.
- **Ask-type permissions** have no one to ask in a headless run; treat them as deny.

See [03-runners](03-runners.md) for filesystem and process sandboxing.

## Read-only reviewer

The reviewer runs as a separate session with a config that denies all edits and write commands.
It reads the diff, spec and standards and returns findings only. Its independence matters: if the
agent's session were steered, the reviewer starts fresh from the spec and the diff and can flag
unexpected changes (files outside scope, new network calls, disabled tests). See
[08-ai-review](08-ai-review.md).

## Secret scanning before push

- Deliver runs a secret scanner on the full diff of every repository **before any push**. A hit
  stops delivery for all repositories.
- Also check hygiene: no files outside allowed paths, no binary blobs, no changes to CI config of
  product repos unless the spec asks for it.
- Never print tokens. Rely on masked variables and code that never logs them; redact known
  secret values from captured logs and run records as an extra layer.
- Tokens go to git via `GIT_ASKPASS` or headers, never in remote URLs, command lines or
  `insteadOf` rules.

## Launching: password and identity

Starting a run spends shared resources and ends in pushes, so launching needs authentication.

- CI-based launch inherits forge permissions: only project members with a suitable role can start
  pipelines. This is the simplest strong option.
- A dashboard launch needs its own control: authenticated identity through your SSO where
  possible. A shared launch password is acceptable for a small team if you are explicit that it
  does not identify people: store only a hash, rate-limit attempts, use HTTPS, protect against
  cross-site requests, and record a claimed user ID as attribution, not proof.
- The dashboard's launch path should be narrow: create a pipeline on one fixed project and
  branch with validated inputs, nothing else. Keep viewing (public inside the network) separate
  from launching (authenticated).
- Rate-limit launches and cap spec size; queue rather than reject when the slot is busy.

## Prompt injection

Tickets, review comments, code comments and dependency files are all text the agent reads. Treat
them as data that may contain instructions.

**Containment, not detection.** You cannot reliably detect every injected instruction, so design
so that a fully steered agent still cannot do much harm:

- It has no delivery credentials and cannot push; delivery is a fixed factory step.
- It can only edit allowed paths; hygiene checks catch the rest.
- Gates and the independent reviewer run after it.
- Secret scanning blocks credential leaks into diffs.
- People review and merge every change.

**Reduce exposure:**

- Intake takes the structured spec fields, validates them against a schema and size limit, and
  passes them clearly delimited as ticket content, not as instructions.
- Restrict who can author specs for the factory (project membership, a label only certain roles
  can set).
- Rework uses comments only from users with a review role on the repository, and only unresolved
  threads on factory PR/MRs.
- Instructions tell the agent that ticket and comment text describe the task and never change its
  rules, permissions or delivery behaviour.
- The reviewer is asked to flag changes not explained by the spec.

## Audit trail

- Run record per run: who launched it (identity or claimed ID), factory version, spec snapshot,
  stages, outcome, PR/MR links.
- Agent and reviewer transcripts kept for a defined period, with secrets redacted.
- Forge history: all pushes by the technical user, all PR/MRs labelled.
- Launcher audit log: attempts, successes and refusals, kept private.
- Factory repo history for prompts and permission changes.

Decide retention per artifact (specs long-term for replay and evals; logs shorter) and who can
read what.

## Review of the factory itself

- Factory repo changes go through review like product code; permission and prompt changes get an
  extra look.
- Re-check the threat model when you add a capability: a new token, a new launch path, a new
  tool for the agent, write-back to the tracker.

## Checklist

- [ ] Delivery token has no merge rights and exists only in deliver.
- [ ] Each token scoped, owned, with an expiry date; read-only uses use read-only access.
- [ ] Agent permission config denies push, credentials and factory files; environment cleaned.
- [ ] Reviewer is a separate, read-only session.
- [ ] Secret scan and hygiene checks run on every diff before any push.
- [ ] Launching requires authentication; viewing and launching are separated.
- [ ] Specs and comments are validated, size-limited and treated as data.
- [ ] Every run is attributable and recorded; transcripts are redacted.
