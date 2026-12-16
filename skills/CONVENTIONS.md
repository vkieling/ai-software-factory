# Conventions for the factory skills

These skills turn the blueprint into a guided setup: an agent (OpenCode as reference) walks a
user from an existing project to a working factory, phase by phase, asking questions and then
writing starter files into the user's project.

## Layout

```
skills/
  CONVENTIONS.md            this file
  factory-guide/SKILL.md    entry point; runs the phases in order
  factory-<phase>/SKILL.md  one skill per phase (list below)
  factory-<phase>/…         optional reference files the skill needs (small)
```

Each `SKILL.md` starts with YAML frontmatter:

```yaml
---
name: factory-<phase>          # lowercase kebab-case, must equal the folder name (the skill ID)
description: <what it does and when to use it, with trigger words; under 1024 characters>
---
```

## Phases (order used by factory-guide)

`<factory>` is the factory folder (see Location). Paths in the table are relative to it.
"Stage scripts" names the phase that owns the real content of each script; `factory-runner`
installs placeholders (`templates/runner/stub.sh`) for the others so the pipeline runs end to end.

| # | Skill | Produces | Stage scripts |
|---|---|---|---|
| 1 | `factory-assess` | `setup/assessment.md`: repos, languages, build and test commands and their durations, CI, git hosting, issue tracker, constraints | – |
| 2 | `factory-design` | `setup/design.md` + 3–5 decision records `decisions/NNNN-<slug>.md`: scope, task types, autonomy, where people decide, success measures, runner | – |
| 3 | `factory-runner` | Pipeline file, `config/repos.txt`, stage scripts and placeholders, helpers, slot/lock, workspace, `setup/secrets.md`, `setup/runner-notes.md` | `intake.sh`, `prepare.sh`, `implement.sh`, `loop.sh`, `lib/redact.sh`, `lib/record.sh`, `lib/agent.sh`, `lib/install-agent.sh` |
| 4 | `factory-agent-setup` | Spec template, workspace `AGENTS.md`, `workflows/common.md`, one task-type file, result file schema, agent permission config | – |
| 5 | `factory-gates` | `runner/build.sh`, `runner/verify.sh`, `runner/lib/checks.sh`, `bin/factory-check`, fix-round settings | `build.sh`, `verify.sh`, `lib/checks.sh`, `lib/fixloop.sh`, `bin/factory-check` |
| 6 | `factory-review` | Reviewer instructions with severity scale, reviewer permission config, `runner/review.sh`, review-fix loop limits | `review.sh` |
| 7 | `factory-delivery` | `runner/deliver.sh` (secret scan, branch, push, PR/MR, never merge), `runner/rework-collect.sh`, PR/MR description template | `deliver.sh`, `rework-collect.sh` |
| 8 | `factory-observability` | `run.json` format, `runner/report.sh`, failure categories, storage, minimal dashboard | `report.sh` |
| 9 | `factory-evals` | Eval tasks from history, hidden-test layout, `runner/eval-*.sh`, schedule stub | `eval-*.sh` |
| 10 | `factory-iterate` | Improvement-round playbook: data, analysis prompts, findings table, streams, before/after | – |

## Location

`factory-guide` asks once where the factory lives; `factory-design` only confirms it and records
it as a decision.

- **Folder in the product repo** (default `factory/`), or **a separate factory repository**
  (then `<factory>` is that repo's root).
- Stage scripts: `<factory>/runner/<stage>.sh`; shared helpers: `<factory>/runner/lib/`.
  Blueprint docs and templates write `runner/<stage>.sh`, meaning the same path relative to the
  factory folder (`$FACTORY_DIR` in the pipeline skeletons).
- The pipeline file goes where the CI expects it: `.github/workflows/factory-run.yml`;
  for GitLab `<factory>/ci/factory-run.yml` (one trigger job, included from the project's
  `.gitlab-ci.yml` or the factory repo's own) plus the child pipeline
  `<factory>/ci/factory-stages.yml`; for a local/VM loop `<factory>/runner/loop.sh`.
- **Workspace** (`runner.workspace`, env `FACTORY_WS`): the directory where the product repos sit
  side by side plus `.factory/`, the run scratch dir. Default `~/factory-ws` for local and
  self-hosted runners, the CI checkout directory (`$GITHUB_WORKSPACE`, a fixed dir on a GitLab
  shell executor) for hosted ones. The factory folder must differ from `.factory/`.
- **Paths:** paths inside the factory are relative to `<factory>`; paths outside it (pipeline
  file, product files) are relative to the repo root. Repo paths in `answers.yaml` are absolute
  or relative to the workspace root.
- **In-repo factory hygiene:** `.factory/`, copied agent configs and any copied `AGENTS.md` are
  git-ignored (prepare adds them to each repo's `.git/info/exclude`) and deliver skips them.
  Prefer loading instructions through the runtime's config (instructions/agents settings, e.g.
  `OPENCODE_CONFIG_DIR`) over copying files into the product repo.

## State

All state lives in `<factory>/setup/`.

- `answers.yaml`: every answer, under the keys listed below. Each skill reads it first, asks only
  what is missing, and writes only its own top-level key. Never ask a question already answered.
- `progress.md`: a table `# | phase | skill | status | generated files | notes` with ten phase
  rows (status only `todo` / `done` / `skipped`; qualifiers such as "playbook only" go in notes)
  and, last, exactly this row:
  `| summary | – | factory-guide | todo | | |`. `factory-guide` creates it and fills the
  `summary` row (status `done`, date and next step in notes); each phase skill updates its own row.

### answers.yaml keys

Every phase also writes `generated: [<files>]`. Values in `<>` are free text; `a | b` are choices.

| Key | Written by | Fields |
|---|---|---|
| `blueprint_root` | guide | path to the blueprint, only when `docs/` is not next to `skills/` |
| `guide` | factory-guide | `factory_location` (in-repo \| separate-repo), `factory_path`, `mode` (guided \| straight) |
| `assess` | factory-assess | `repos` (list: `name`, `path`, `hosting`, `default_branch`, `in_scope`), `languages`, `build` (per repo: `command`, `minutes`), `tests` (list: `name`, `command`, `kind`, `minutes`), `ci`, `hosting` (github \| gitlab \| mixed), `tracker`, `linters`, `rules_files`, `constraints`, `main_green` |
| `design` | factory-design | `first_task_type`, `later_task_types`, `repos_in_scope`, `autonomy`, `human_decisions`, `measures` (list: `name`, `target`), `spec_source`, `spec_fallback`, `launch`, `runner` (github-actions \| gitlab-ci \| local-loop), `dedicated_slot`, `eval_tickets`, `decisions` |
| `runner` | factory-runner | `hosting` (hosted \| self-hosted \| local), `workspace`, `repos_file`, `pipeline_file`, `labels`, `concurrency`, `lock`, `cache`, `runtime` (opencode \| claude-code \| codex \| other), `model_provider`, `agent_model`, `stages`, `secrets` (names only) |
| `agent_setup` | factory-agent-setup | `task_types`, `required_fields`, `style_rules`, `docs_to_read`, `ignore_rules`, `result_schema`, `permission_config`, `default_kind` (written to `config/factory.env` as `FACTORY_DEFAULT_KIND`) |
| `gates` | factory-gates | `gates` (list: `name`, `command`, `stage`, `advisory`), `advisory`, `base_check`, `max_fix_rounds`, `test_setup`, `helper` |
| `review` | factory-review | `model`, `blocking`, `max_rounds`, `checklist`, `diff_size_limit`, `permission_config` |
| `delivery` | factory-delivery | `forge`, `bot_user`, `bot_email`, `token_scope`, `label`, `type_labels`, `pr_state`, `sections`, `trailer`, `rework_trigger`, `rework_update` (rebase \| merge), `resolve_threads`, `token_vars`, `branch_format` |
| `observability` | factory-observability | `store`, `retention_records`, `retention_logs`, `metrics`, `dashboard`, `cost_source`, `alerts` |
| `evals` | factory-evals | `tasks` (ids), `hidden_location`, `base_mode`, `schedule`, `mutation`, `local_mode`, `too_small` |
| `iterate` | factory-iterate | `rounds` (list: `id`, `date`, `runs_analysed`, `items_done`, `deferred`, `baseline`, `after`), `playbook` |

### Shared names

- Secrets (never values, only names): `TRACKER_TOKEN` (intake), `GIT_READ_TOKEN` (prepare,
  rework-collect), `GIT_BOT_TOKEN` (deliver only: push and PR/MR, no merge), `MODEL_API_KEY`
  (implement, build, verify, review). See docs/03-runners.md "Secrets".
- **Run mode:** `.factory/mode` holds one of `real | dry-run | eval | rework`. prepare writes it
  (from `FACTORY_MODE` if set, else `FACTORY_DRY_RUN=1` → `dry-run`, `MODE=rework` → `rework`,
  else `real`); loop.sh and the pipelines export `FACTORY_MODE`; eval-prepare writes `eval`.
  deliver and report read it (a dry run is never a failure and never pushes).
- **Default task type:** only `factory: v1` is required in a spec. intake fills a missing `kind`
  from `FACTORY_DEFAULT_KIND` and adds `kind_source: default` to `.factory/spec.yaml`.
  factory-agent-setup writes `FACTORY_DEFAULT_KIND=<agent_setup.task_types[0]>` into
  `<factory>/config/factory.env` (shell `KEY=value` lines, no secrets), which stage scripts source.
- **Session cost:** `lib/agent.sh` writes `.factory/sessions/<agent>-<n>.json` =
  `{"agent", "model", "started", "ended", "tokens": {"input", "output", "cache_read"},
  "cost_usd": number|null}`, parsed from the runtime's JSON output when available (OpenCode
  `opencode run --format json` events), else nulls. report.sh reads these and optional
  `<factory>/config/prices.yaml`.
- **Tools on runners:** bash, git and python3 with PyYAML (report, factory-check, result
  validation). Pipelines install PyYAML; for local loops install it once on the machine.
- **Model key rule:** `MODEL_API_KEY` is a CI/runner secret exported only into the agent's
  environment (by `lib/agent.sh`); the runtime config references it via env (e.g. OpenCode
  `{env:MODEL_API_KEY}`). Never write it to a file (docs/13-security.md).
- Reference implementations: `templates/runner/` in the blueprint. Skills copy and adapt them
  instead of describing code; `templates/runner/test.sh` dry-runs them.
- Helpers in `<factory>/runner/lib/`: `redact.sh` (mask tokens and credentialed URLs; every
  script that copies logs uses it), `record.sh` (`record_trap <stage>`, or `record_start
  <stage>` / `record_end <stage> <status> [reason]`, writing `.factory/stages/<stage>.json`,
  merged into `run.json` by report; also checks the owner marker), `agent.sh`
  (`run_agent <agent-name> <prompt-file> [--session <id>]`: wraps the runtime CLI with a clean
  environment, transcript to `.factory/logs/`; used by implement, fix rounds and review),
  `checks.sh` and `fixloop.sh` (gate checks and fix rounds, from factory-gates).
- `<factory>/bin/factory-check` (factory-gates) with subcommands `checks | build | test | result`;
  prepare puts `<factory>/bin` on the agent's PATH (`.factory/agent.env`).
- Runtime config and instructions: `<factory>/instructions/` (OpenCode: `instructions/opencode/`
  with `opencode.json` and `agents/*.md`). Prepare snapshots it into `.factory/agent/`;
  `lib/agent.sh` loads it from there (OpenCode `OPENCODE_CONFIG_DIR`). factory-runner writes the
  model part, factory-agent-setup the agents, permissions and instruction files. Instruction
  files: `instructions/AGENTS.md` (workspace rules, put first in every prompt) and
  `instructions/workflows/{common,<kind>,fix,rework,review}.md`.
- Repo list: `<factory>/config/repos.txt`, lines `<name>|<clone-url or ->|<branch>` (name is the
  directory under the workspace; `-` = already checked out, e.g. the CI checkout as `.`).
- Fix-round limits: pipelines call `build.sh`/`verify.sh --max-fix-rounds <n>` and
  `review.sh --max-fix-rounds "${REVIEW_MAX_FIX_ROUNDS:-2}"`; factory-review sets
  `REVIEW_MAX_FIX_ROUNDS` in the pipeline from `review.max_rounds`.
- Artifacts: `.factory/spec.yaml` (+ `spec.sha256`), `owner`, `base.json` (base SHA per repo,
  from prepare), `base-check.json` (from gates:
  `{"base": "<sha>", "checks": {"<check-or-test-name>": {"fails_on_base": true|false}}}`),
  `mode`, `prompt.md`, `agent/` (instruction snapshot), `sessions/`, `result.yaml`, `review.yaml` (saved by the review stage from
  the read-only reviewer's answer), `threads.json`, `evidence/`, `logs/`, `stages/`, `run.json`.

## How to ask

- Use the agent's question tool when available (otherwise ask in chat). At most 4 questions per
  round, each with concrete options and a recommended default marked "(recommended)".
- Inspect the project first and propose answers from what you find (build files, CI config,
  test folders, git remotes); ask the user to confirm or correct instead of asking open
  questions.
- Explain in one sentence why a question matters when it isn't obvious.
- Before writing files, show a short summary of what will be created and get a yes. In guided
  mode, ask the confirmation together with the guide's "Next?" in one prompt (e.g. "Write these
  files and continue with <next phase>? · Write and pause · Change …") to save a round trip.
- Never ask for secrets in chat. Name the environment variables or CI secrets the user must
  set, and where.

## Blueprint references

- The blueprint root is the parent folder of `skills/` (this repository; resolve symlinks
  first). If the skill is installed elsewhere and `docs/` is not next to it, ask the user once for the blueprint path
  and store it in `answers.yaml` as `blueprint_root`.
- Link to the blueprint chapter that explains each step ("see docs/07-quality-gates.md") and
  copy from `templates/`, adapting placeholders with the answers. Don't restate whole chapters
  inside the skill.

## Verify helpers

- YAML: `python3 -c 'import yaml,sys; yaml.safe_load(open(sys.argv[1]))' <file>` when PyYAML is
  installed; else `ruby -ryaml -e 'YAML.load_file(ARGV[0])' <file>`; else `yq . <file>`. Say
  which one ran; if none is available, say the YAML is unchecked.
- Shell: `bash -n` on every script, `shellcheck` when installed.

## Style

- SKILL.md: lean, imperative, eight numbered steps: 1 read state → 2 inspect project → 3 ask →
  4 confirm → 5 generate files → 6 verify (syntax checks, dry run where possible) → 7 update
  state and progress → 8 tell the user what's next.
- Generated files follow the blueprint's artifact names (above).
- Generic and tool-neutral; runners: GitHub Actions, GitLab CI, local/VM loop. Git hosting:
  GitHub, GitLab. Multi-repo supported. Agent runtime: OpenCode as reference; give Claude Code
  and Codex equivalents briefly, marked "check your runtime's docs".
- No internal names of the case-study project.
- Shell scripts are bash 3.2-safe (macOS default): no associative arrays, `mapfile`, `${x,,}`,
  `&>>` or `|&`; guard empty arrays under `set -u` with `${a[@]+"${a[@]}"}`; no GNU-only flags
  (`sed -i` without suffix, `readlink -f`, `date -d`); `flock` may be missing (fall back to a
  `mkdir` lock as in `templates/runner/loop.sh`).
