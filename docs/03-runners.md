# Runners: where runs execute

A run needs a machine with the toolchain, the repositories, the agent runtime and enough
resources for the build and tests. This document compares three runner variants (GitHub Actions,
GitLab CI, a local machine or VM loop) and covers what they share: sandboxing the agent, handling
secrets, sharing expensive resources, setting resource limits and caching.

## Variant 1: GitHub Actions

**Hosted runners** suit small to medium projects: fresh VM per job, no upkeep, good isolation.
Limits: job time caps, modest CPU/RAM/disk, no persistent cache beyond the cache action, so big
monorepo or OS image builds are impractical.

**Self-hosted runners** suit long builds, special hardware (emulators with KVM, devices) and
large persistent trees. You own patching, isolation and cleanup.

Building blocks:

- `workflow_dispatch` with inputs (ticket key, mode) as the manual launch; `schedule` for periodic
  jobs.
- `concurrency: { group: factory-slot, cancel-in-progress: false }` to queue runs on one shared
  resource.
- **Environments** (`intake`, `deliver`) with environment secrets and optional required reviewers,
  so the delivery token only exists in the deliver job.
- `permissions:` at job level: `contents: read` everywhere, write only where delivery needs it.
  Prefer a GitHub App or fine-grained token for cross-repo pushes over `GITHUB_TOKEN`.
- Pass artifacts between jobs with upload/download artifact; jobs on hosted runners do not share
  disk.

## Variant 2: GitLab CI

**Shell executor** on a dedicated host: simplest for huge persistent trees and emulators; jobs
share the host's disk, so isolation is your job. **Docker executor**: clean per-job containers,
good for unit/integration and web tests; mount caches explicitly.

Building blocks:

- Manual "Run pipeline" with variables, or the API with a trigger, as launch; pipeline schedules
  for periodic jobs.
- `resource_group` to serialise access to a shared resource. A resource group locks one job; to
  hold a lock across several stages, put them in a **child pipeline** started by one trigger job
  with `resource_group` and `strategy: depend`. Intake stays in the parent, outside the lock.
- **Protected and environment-scoped variables**: scope the delivery token to environment
  `deliver`, the tracker token to `intake`; mark them masked and hidden. Unscoped variables are
  visible to every job, including the one running the agent.
- `rules:` and `when: always` for a report job that runs after failures.
- Runner tags to pin factory jobs to the factory host.

## Variant 3: local machine or VM loop

No CI at all: a small loop script picks work from a queue and runs the stages.

- Queue: a folder of request files, a tracker query, or a tiny database. A `flock` around the run
  gives you the single-slot lock.
- Trigger: cron or a systemd timer for periodic checks; a CLI or small web form for launches.
- Process management: a **systemd service** (preferred: restarts, resource limits, journal logs)
  or tmux for early experiments.
- Records: write run records to a folder; serve them with a static page or the dashboard.
- Prerequisites on the machine: git, curl, python3 with PyYAML (the reference `loop.sh` checks
  `python3 -c 'import yaml'` before it starts), plus the agent runtime.

Good for prototypes, single-developer factories, and environments where CI is not allowed to run
agents. Trade-off: you build your own UI, retries, audit trail and secret storage.

## Choosing

| Need | GitHub Actions | GitLab CI | Local / VM loop |
|---|---|---|---|
| Repos on that forge, small builds | hosted runners | docker executor | possible |
| Multi-hour builds, big persistent tree | self-hosted | shell executor | yes |
| Emulator / device tests | self-hosted with KVM/devices | shell executor | yes |
| Audit trail and UI for free | yes | yes | build it |
| Secrets scoped per stage | environments | env-scoped variables | your own files/permissions |
| Fastest start | yes | yes | yes, least governance |

Design rule: start where your product CI already runs. People find runs, logs and permissions
where they expect them, and reuse existing runners. A common shape is CI as orchestrator plus one
dedicated self-hosted runner for the heavy stages.

## Sandboxing the agent

The agent executes commands. Assume it can be steered by text it reads (see
[13-security](13-security.md)) and limit what it can reach.

**Filesystem scope**

- Run as a dedicated OS user with no access to other users' homes.
- Allow edits only under the product repository paths plus the scratch directory `.factory/`;
  deny the rest in the agent's permission config. Read access to the wider tree (for example platform code in a
  monorepo) is fine and helps it understand APIs.
- Exclude huge irrelevant directories from file watchers and indexing; it saves memory and time.
- Containers give the strongest boundary when the build fits in one; on a shared tree, the
  dedicated user plus permission config is the practical boundary.

**Environment and network**

- Start the agent with a cleaned environment: drop CI, forge, tracker and factory variables by
  prefix, regardless of how they are scoped. Pass only what the build needs.
- Network: allow the model endpoint and package mirrors the build needs; block or avoid the rest
  where your platform allows (egress rules, proxy allow-list).

**Permissions**

- Agent config: allow edit, read and the build/test commands; deny `git push`, forge CLIs, and
  credential helpers. Delivery is a factory step, never an agent action.
- Give the agent read-only helper commands for what it legitimately needs (run a gate, show the
  failing log, query the spec) instead of broad shell rights over factory internals.
- The reviewer gets a read-only config: no edit, no write commands.

## Secrets

The skeletons and skills use four names; keep them so scripts and docs match:

| Name | Grants | Stages |
|---|---|---|
| `TRACKER_TOKEN` | Read tickets | intake |
| `GIT_READ_TOKEN` | Read product repos and PR/MR threads | prepare, rework-collect |
| `GIT_BOT_TOKEN` | Push branches, open and update PR/MRs; no merge | deliver |
| `MODEL_API_KEY` | Model calls (or the provider's own variable name) | implement, build, verify, review |

- Each secret lives in the narrowest scope: the stage that needs it (environment-scoped CI
  variable, file readable only by the factory user).
- Pass tokens to git via `GIT_ASKPASS` or a header, never inside URLs or command-line arguments
  (both leak into logs and process lists). Make sure no `url.*.insteadOf` rule or credential
  helper silently adds another identity.
- The model API key lives in the agent runtime's config for the factory user, not in CI
  variables visible to every job.
- Tokens for read-only uses (dashboard, idle checks) are separate copies or, better, separate
  read-only tokens.
- Expiring tokens need an owner and a reminder; put expiry dates in operations docs.

## Shared expensive resources

Large builds (OS images, big monorepos) and devices cannot be duplicated per run. The rule we
learned: **one slot, one run at a time, explicitly locked.**

- **Lock** with the orchestrator (`concurrency`, `resource_group`, `flock`) for the whole run,
  not per job.
- **Owner marker** in the workspace written by prepare, checked by each stage, removed by report:
  a second guard against misconfiguration.
- **Clean, don't recreate**: reset repositories and remove run files at start and end, but keep
  build output and compiler caches so builds stay incremental.
- **Queueing and priorities**: queued runs wait in order. If you need priorities (rework before
  new work, evals at night), put a small queue in front of the launcher rather than relying on
  CI ordering. Periodic jobs that touch the slot must take the same lock or check the slot is
  idle; priorities and time windows are in [12-operations](12-operations.md).
- **Second slot** when the queue regularly blocks people: duplicating the tree costs disk and
  upkeep, so measure wait time first.

## Resource limits

Memory caps differ by how a process is started; we learned this from a build that passed under
CI and was killed when started manually.

- Interactive sessions (SSH, user slices) often have a per-user memory cap; service-managed CI
  runners have their own, usually larger, limit. A large parallel build can exceed the session
  cap.
- Design rule: run heavy builds only through the runner service (or a dedicated systemd unit with
  explicit `MemoryMax` and `CPUQuota`), never from an interactive shell; size build parallelism
  to the limit of the context that really runs it.
- Set explicit limits on agent and emulator processes too, so one runaway cannot starve the
  build.
- Monitor disk: build trees, caches, emulator images and logs grow; a housekeeping job
  ([12-operations](12-operations.md)) keeps them bounded.

## Caching

- Compiler caches (ccache, sccache, Gradle, Bazel remote cache) and the persistent build output
  directory give the biggest wins.
- Cache dependency downloads (package managers, SDKs) per lockfile hash on ephemeral runners.
- Cache base-check results per set of base commits, so later runs skip them
  ([07-quality-gates](07-quality-gates.md)).
- Keep the agent runtime and its tools installed on the runner image rather than per run.

## Checklist

- [ ] Runner variant chosen; heavy stages pinned to a dedicated runner.
- [ ] Runs on a shared resource hold one lock for the whole run, plus an owner marker.
- [ ] Agent runs as a dedicated user, edits restricted to product paths, environment cleaned.
- [ ] Agent cannot push or reach forge credentials; reviewer is read-only.
- [ ] Each secret scoped to one stage; tokens never in URLs or arguments.
- [ ] Heavy builds run only under the runner service with known memory limits.
- [ ] Caches persist across runs; housekeeping bounds disk use.
