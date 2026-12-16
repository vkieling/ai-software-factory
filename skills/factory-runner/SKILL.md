---
name: factory-runner
description: Phase 3 of the factory setup. Generates the factory pipeline (GitHub Actions, GitLab CI child pipeline or a local/VM loop), the workspace and repo list, the real intake, prepare and implement stage scripts and the helpers redact.sh, record.sh and agent.sh (copied from the blueprint's templates/runner/), placeholders for the later stages, the build-slot lock, the list of secrets and runner sizing notes. Use when the user wants to set up the factory runner, pipeline, CI workflow, workspace, concurrency/lock, agent runtime or model provider.
---

# factory-runner

Turns `design.runner` into a pipeline that runs end to end in a dry run. Background:
docs/02-architecture.md (stage model), docs/03-runners.md (variants, locks, secrets, sizing),
docs/13-security.md (tokens). Layout, workspace, shared names and the stage-script owners:
[CONVENTIONS.md](../CONVENTIONS.md). Code comes from `<blueprint_root>/templates/runner/`
(tested reference scripts, see templates/README.md "Stage scripts"): copy and adapt, don't
rewrite.

## 1. Read state

- Read `<factory>/setup/answers.yaml` and `progress.md`. Use `guide.factory_location` and
  `factory_path`, `assess:` (`repos`, `hosting`, `ci`, `languages`, `build`, `tests`,
  `constraints`) and `design:` (`runner`, `dedicated_slot`, `repos_in_scope`, `first_task_type`,
  `spec_source`).
- If `assess` or `design` is missing, offer to run `factory-assess` / `factory-design` first.
  Skip every question already answered under `runner:`.

## 2. Inspect the project

- Existing CI: `.github/workflows/`, `.gitlab-ci.yml` (its `stages:`, `workflow:`), runner
  labels/tags, executor type (shell or docker), caches and toolchain setup steps used there.
- Build duration and size from the assessment: over ~15 min, devices, emulators or a big
  checkout suggest self-hosted and one shared build slot (`design.dedicated_slot`).
- Agent runtime and model already present: `opencode.json(c)`, `.opencode/`, `.claude/`,
  `CLAUDE.md`, Codex config, provider env names in CI variables (names only).
- Local tools for the loop: `flock` (missing on macOS: loop.sh falls back to a `mkdir` lock),
  `git`, bash version (scripts are bash 3.2-safe).

## 3. Ask (one round of at most 4, propose from findings)

1. **Runner hosting** (why: long builds and devices need persistent machines)
   - hosted CI runners (recommended when build + tests < ~20 min, no devices)
   - self-hosted CI runner labelled `factory` (recommended for long builds, emulators, big trees)
   - local machine or VM loop with a lock (recommended for a pilot without CI admin rights)
2. **Workspace** (`runner.workspace`: repos side by side plus `.factory/`; why: it holds the
   checkouts and build output between stages and runs)
   - hosted CI: the CI checkout directory (recommended; nothing to choose)
   - local/self-hosted: `~/factory-ws` (recommended) · another path on a disk with room for
     all repos and build output
3. **Agent runtime and caches:** OpenCode (reference, recommended) · Claude Code · Codex ·
   other headless CLI; caches: persistent build output + compiler cache on the runner
   (recommended for self-hosted/local) or CI cache keyed by the lockfile (hosted; with no
   lockfile, the package manager's cache dir)
4. **Model provider and agent model:** the one the org already licenses (propose from what you
   found; if nothing, ask for `<provider>/<model>`). The reviewer model is chosen in
   `factory-review`.

Concurrency comes from `design.dedicated_slot`: yes → one slot locked for the whole run; no →
one run per ticket. Ask only if it is missing.

## 4. Confirm

Show: pipeline file(s) and path, runner label/host, workspace, lock (`concurrency` group,
GitLab `resource_group` on the trigger job, or `flock`/`mkdir` lock), scripts copied vs.
placeholders, secrets list. In guided mode combine this with the guide's "Next?" (CONVENTIONS.md
"How to ask"). Get a yes.

## 5. Generate

`T` = `<blueprint_root>/templates`. Paths inside the factory are relative to `<factory>`, the
pipeline file relative to the repo root.

1. **Runner scripts** — copy, keep the header comments, `chmod +x`:
   - `T/runner/lib/{redact,record,agent,install-agent}.sh` → `runner/lib/` (`install-agent.sh`:
     agent snapshot, `agent.env`, git excludes, default kind; shared by prepare, intake and
     eval-prepare); in `agent.sh` set the default
     `FACTORY_RUNTIME` to `runner.runtime` (OpenCode reference; Claude Code/Codex branches are
     sketches: check your runtime's docs).
   - `T/runner/{intake,prepare,implement}.sh` → `runner/`. Adapt only the marked places:
     intake's tracker access goes into a new `runner/lib/tracker.sh` with `fetch_ticket <key>`
     (examples for GitHub, GitLab, Jira in intake.sh's header; request files under `requests/`
     stay the fallback); prepare reads `config/repos.txt`.
   - `T/runner/loop.sh` → `runner/loop.sh`, for every runner type: it is the local/VM pipeline
     and, for CI runners, the way to dry-run and debug locally.
   - Placeholders for stages other phases own, from `T/runner/stub.sh` with `__STAGE__` /
     `__OWNER__` replaced: `build`, `verify` → factory-gates; `review` → factory-review;
     `deliver`, `rework-collect` → factory-delivery; `report` → factory-observability. Don't
     overwrite a script that already exists and is not a stub.
2. **`config/repos.txt`** — one line per `design.repos_in_scope`: `<name>|<https clone URL
   without credentials>|<default branch>`. In-repo factory on CI: `.|-|<branch>` (the CI
   checkout is the repo). Separate factory repo: one clone line per product repo.
3. **Runtime config** — the model part only, in `instructions/<runtime>/` (prepare snapshots
   `instructions/` into `.factory/agent/`; agent.sh loads it, e.g. `OPENCODE_CONFIG_DIR`, and
   refuses a real session, exit 75 = infra, when that config dir is missing), so
   nothing is copied into product repos. OpenCode (V2 config shape, see
   https://opencode.ai/docs/providers/ and /docs/config/ "Env vars")
   `instructions/opencode/opencode.json`:

   ```json
   {
     "$schema": "https://opencode.ai/config.json",
     "model": "<provider-id>/<agent_model>",
     "providers": { "<provider-id>": { "settings": { "apiKey": "{env:MODEL_API_KEY}" } } },
     "instructions": ["../AGENTS.md"]
   }
   ```

   `instructions` (paths relative to this config file) is optional: `implement.sh` already puts
   `.factory/agent/AGENTS.md` at the top of the prompt; use one of the two, not both. Agents,
   permissions and task-type files are added by `factory-agent-setup`. Never write the key
   itself anywhere. Also add `FACTORY_AGENT_MODEL=<provider-id>/<agent_model>` in
   `config/factory.env` (recorded in session records when the runtime doesn't report it).
4. **Pipeline** — copy one skeleton and fill the placeholders listed in its header:
   - GitHub Actions: `T/pipelines/github-actions.yml` → `.github/workflows/factory-run.yml`.
     `runs-on` from `runner.hosting` (hosted → `ubuntu-latest`, self-hosted →
     `[self-hosted, factory]`); setup steps for `assess.languages` (copy the toolchain steps of
     the product CI) and the runtime install; `FACTORY_DIR`; timeout = (build + tests) × 2 +
     fix rounds, 60 min when unknown; uncomment the build-slot `concurrency` only with a
     dedicated slot. Separate factory repo: checkout with `path: factory`.
   - GitLab CI: `T/pipelines/gitlab-ci.yml` → `<factory>/ci/factory-run.yml` (one trigger job;
     set its `trigger: include:` path and a `stage:` that exists in the product pipeline) and
     `T/pipelines/gitlab-ci-stages.yml` → `<factory>/ci/factory-stages.yml` (child pipeline).
     Add `include: - local: <factory>/ci/factory-run.yml` to the project's `.gitlab-ci.yml`
     (separate repo: its own). It adds no `workflow:`/`stages:`/`default:`, so product CI is
     unchanged. State between jobs: shell executor with a fixed `FACTORY_WS` (setup A,
     recommended) or one `loop.sh` job on docker runners (setup B); record which in
     runner-notes.md. Without a dedicated slot drop the `resource_group`.
   - Local/VM loop: `runner/loop.sh` from step 1 is the pipeline; nothing else to install.

   Keep stage names, the `rework-collect` entry (rework mode only), never cancel, report always
   runs, never merge, `--max-fix-rounds "${REVIEW_MAX_FIX_ROUNDS:-2}"` for review, the per-stage
   secret scoping.
5. **In-repo factory hygiene** — add `.factory/` to the product repo's `.gitignore` (prepare
   also writes it to `.git/info/exclude` in every workspace repo). If the runtime can only read
   rules from the repo (copied `AGENTS.md`, `.opencode/`), set `FACTORY_EXCLUDES` for prepare
   and tell `factory-delivery` to skip those paths.
6. **A sample request** `requests/EXAMPLE-1.yaml` (`factory: v1`, `kind: <first_task_type>`,
   `goal: …`) for dry runs; factory-agent-setup refines the spec format.
7. **`setup/secrets.md`** — names and where to create them, never values:

   | Name | Scope | Stages |
   |---|---|---|
   | `TRACKER_TOKEN` | read tickets | intake |
   | `GIT_READ_TOKEN` | read product repos and PR/MR threads | prepare, rework-collect |
   | `GIT_BOT_TOKEN` | push branches, open/update PR/MR, no merge | deliver |
   | `MODEL_API_KEY` | model calls; exported only into the agent's environment, referenced as `{env:MODEL_API_KEY}` | implement, build, verify, review |

   Where: CI secret / masked protected variable, or for the local loop an env file readable only
   by the runner user, loaded before `loop.sh`. Dry runs need none. GitLab: also set the
   non-secret variable `FACTORY_GIT_USER=oauth2` (prepare's git user for `GIT_READ_TOKEN`;
   GitHub's default is `x-access-token`). Add project ones (package
   registry, device farm; add their names to `REDACT_VARS`) and optional launch access
   (docs/13-security.md).
8. **`setup/runner-notes.md`** — required tools on the runner: bash, git, python3 with PyYAML
   (the GitHub template installs it; GitLab/local: install once); workspace and lock; run mode
   (`.factory/mode`, from `FACTORY_DRY_RUN`/`MODE`); sizing: heavy builds only via the runner
   service (or a systemd unit with `MemoryMax`/`CPUQuota`), never an interactive SSH shell;
   build parallelism sized to that limit; agent and emulator process limits; cache locations;
   disk housekeeping; GitLab setup A/B. Cite docs/03-runners.md "Resource limits" and "Caching".

## 6. Verify

- `bash -n` on `runner/*.sh runner/lib/*.sh` (+ `shellcheck` if installed); scripts executable.
- Pipeline YAML parses (CONVENTIONS.md "Verify helpers"; `actionlint` / GitLab CI lint if
  available).
- Redaction with a realistic token: `t=ghp_$(printf 'a1B2c3D4e5%.0s' 1 2 3 4)` (40 characters
  after the prefix); `bash -c '. runner/lib/redact.sh; echo "x $1 y" | redact' _ "$t"` prints
  `x [redacted] y`.
- **Dry run, every runner type** (no secrets, no model call, no push), in a throwaway workspace:

  ```sh
  ws=$(mktemp -d); printf '<name>|<local path or URL of the repo>|<branch>\n' >"$ws/repos.txt"
  FACTORY_WS="$ws/ws" FACTORY_REPOS_FILE="$ws/repos.txt" FACTORY_LOCK="$ws/lock" \
    TICKET=EXAMPLE-1 FACTORY_DRY_RUN=1 <factory>/runner/loop.sh
  ```

  Expect every stage `passed`, `.factory/stages/*.json` for all stages (placeholders
  `skipped`), `.factory/base.json`, `spec.yaml`, `prompt.md` (starting with the workspace
  rules), `result.yaml`, `mode` = `dry-run`, `sessions/factory-1.json`, no `owner` left; with
  the real `report.sh` installed, `run.json` whose outcome is not `failed` (a dry run is never
  counted as a failure).
  On failure read `.factory/logs/<stage>.log`. For CI, then tell the user how to trigger
  `workflow_dispatch` with `dry_run` / "Run pipeline" with `TICKET` and `FACTORY_DRY_RUN=1`.
- If the blueprint scripts were changed, `bash <blueprint_root>/templates/runner/test.sh`.

## 7. Update state

Under `runner:` write `hosting`, `workspace`, `repos_file`, `pipeline_file`, `labels`,
`concurrency`, `lock`, `cache`, `runtime`, `model_provider`, `agent_model`, `stages` (script
→ real | stub), `secrets` (names only), `generated`. Mark phase 3 `done` in `progress.md` with
the files; dry-run result in notes.

## 8. Next

Tell the user which secrets to create where, then continue with `factory-agent-setup` (it adds
the agents, permissions and instructions that `implement.sh` loads).
