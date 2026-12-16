# Templates

Starting points for your own factory. Copy, replace the `<placeholders>`, and delete what you
don't need. Each template is short on purpose; the reasoning is in the linked docs.

| Template | What it is | Read first |
|---|---|---|
| [spec-template.md](spec-template.md) | Ticket spec block with examples per task type | [05](../docs/05-spec-and-intake.md) |
| [agent-instructions/AGENTS.md](agent-instructions/AGENTS.md) | Workspace rules: repos, cross-repo rules, which human-oriented instructions to ignore | [06](../docs/06-agent-instructions.md) |
| [agent-instructions/common.md](agent-instructions/common.md) | Common workflow: steps, lean output, autonomy, limits, result file | [06](../docs/06-agent-instructions.md) |
| [agent-instructions/bugfix.md](agent-instructions/bugfix.md) | Example task-type file | [05](../docs/05-spec-and-intake.md) |
| [agent-instructions/review.md](agent-instructions/review.md) | Read-only reviewer prompt with severity and output | [08](../docs/08-ai-review.md) |
| [agent-instructions/fix.md](agent-instructions/fix.md) | Fix-round prompt after a failed gate | [07](../docs/07-quality-gates.md) |
| [agent-instructions/rework.md](agent-instructions/rework.md) | Rework from PR/MR review threads | [09](../docs/09-delivery-and-rework.md) |
| [result-file.schema.yaml](result-file.schema.yaml), [example](result-file.example.yaml) | The agent's structured report | [06](../docs/06-agent-instructions.md) |
| [decision-record.md](decision-record.md) | One design decision with its options and consequences | [14](../docs/14-build-up.md) |
| [pr-description.md](pr-description.md) | PR/MR description filled by delivery | [09](../docs/09-delivery-and-rework.md) |
| [pipelines/github-actions.yml](pipelines/github-actions.yml) | Stage model as a GitHub Actions workflow (one job, setup + runtime install) | [03](../docs/03-runners.md) |
| [pipelines/gitlab-ci.yml](pipelines/gitlab-ci.yml), [gitlab-ci-stages.yml](pipelines/gitlab-ci-stages.yml) | GitLab CI: one trigger job included into the product CI + a child pipeline with the stages | [03](../docs/03-runners.md) |
| [pipelines/local-loop.sh](pipelines/local-loop.sh) | Stage model as a local/VM script with a lock (same file as `runner/loop.sh`) | [03](../docs/03-runners.md) |
| [runner/](runner/) | Reference stage scripts and helpers, tested by `runner/test.sh` (below) | [02](../docs/02-architecture.md), [03](../docs/03-runners.md) |

## How to adapt

1. **Spec:** keep `factory: v1` as the only required field. Replace the task types with yours;
   add a recipe type only for a change you make often and have a guide for.
2. **Workspace `AGENTS.md`:** describe your repositories and cross-repo rules; point to the
   repos' own guides instead of copying them.
3. **Common workflow:** fill in your check and validator commands, build output directories and
   the checks the pipeline runs after the agent. Keep it around 120 lines.
4. **Task-type files:** one per type, 10–25 lines, using `bugfix.md` as the pattern.
5. **Result file:** extend the `kind` enum; keep the validator in sync with delivery's reader.
6. **Pipeline:** pick one skeleton, copy the reference scripts from `runner/` and fill in the
   project parts (below). Keep stage names, the build-slot lock, "never cancel" and "never merge".
7. **Permissions:** enforce the limits in your agent runtime's config too (deny commit, push,
   questions, network, reading env files); see [13](../docs/13-security.md).

## Stage scripts

All three skeletons call the same scripts, one per stage, named after the stages in
[02](../docs/02-architecture.md#stage-model). Paths are relative to the factory folder
(`$FACTORY_DIR` in the skeletons). The scripts `cd` into the workspace (`$FACTORY_WS`: the repos
side by side plus `.factory/`) and read and write the run artifacts under `.factory/`.

[runner/](runner/) holds generic reference versions: copy them to `<factory>/runner/` and adapt
the marked places (tracker access, repo list, runtime). They need bash (3.2-safe, macOS), git
and python3 with PyYAML, and
`bash templates/runner/test.sh` dry-runs the whole loop against a throwaway git repo.

| Script | Does | Reference | Real content from |
|---|---|---|---|
| `runner/intake.sh` | Request file or tracker ticket → exactly one `factory: v1` block → validate (missing `kind` from `FACTORY_DEFAULT_KIND`) → `.factory/spec.yaml` + `spec.sha256` | [intake.sh](runner/intake.sh) | factory-runner |
| `runner/prepare.sh` | Owner marker, clone/reset repos from `config/repos.txt`, `.factory/base.json`, git-ignore factory paths, agent configs into `.factory/agent/`, agent PATH, run mode `.factory/mode` | [prepare.sh](runner/prepare.sh) | factory-runner |
| `runner/rework-collect.sh` | Rework only: unresolved PR/MR threads (reviewer rights checked) into `.factory/threads.json`, local rebase or merge | [rework-collect.sh](runner/rework-collect.sh) | factory-delivery |
| `runner/implement.sh` | Build `.factory/prompt.md` (workspace `AGENTS.md`, common, task type, spec), run the agent, check `.factory/result.yaml` | [implement.sh](runner/implement.sh) | factory-runner |
| `runner/build.sh` | Fast gates, build, unit tests; fix rounds up to `--max-fix-rounds` | [build.sh](runner/build.sh) | factory-gates |
| `runner/verify.sh` | Integration, device or end-to-end tests; fix rounds up to `--max-fix-rounds` | [verify.sh](runner/verify.sh) | factory-gates |
| `bin/factory-check` | `checks\|build\|test\|result` for the agent and people; on the agent's PATH | [factory-check](runner/bin/factory-check) | factory-gates |
| `runner/review.sh` | Read-only reviewer, answer extracted and validated into `.factory/review.yaml`; review-fix rounds up to `--max-fix-rounds`; `--check-permissions` | [review.sh](runner/review.sh) | factory-review |
| `runner/deliver.sh` | Secret scan, commit, push, open or update PR/MRs; never merge; skip factory paths | [deliver.sh](runner/deliver.sh) | factory-delivery |
| `runner/report.sh` | `.factory/run.json` (run-record/v1), failure category, store and optional upload, remove the owner marker; always runs | [report.sh](runner/report.sh) | factory-observability |
| `runner/eval-prepare.sh`, `runner/eval-score.sh` | Eval clones without later history; hidden tests applied after the agent; scoring | [eval-prepare.sh](runner/eval-prepare.sh), [eval-score.sh](runner/eval-score.sh) | factory-evals |
| `runner/eval-run-all.sh` | Eval tasks one at a time in eval mode in a separate workspace; yields when a real run is queued or the slot is busy; summary in `evals/reports/<date>.json` | [eval-run-all.sh](runner/eval-run-all.sh) | factory-evals |
| `tools/render-report.py` | Static HTML report from run records (stdlib only): weekly success, fix rounds, duration, cost, run list; eval/dry-run not counted | [render-report.py](tools/render-report.py) | factory-observability |
| `runner/loop.sh` | Local/VM loop: lock (flock or mkdir), workspace, stages, report on exit | [loop.sh](runner/loop.sh) | factory-runner |
| `runner/lib/redact.sh` | `redact` filter: mask secret values and token patterns in logs | [redact.sh](runner/lib/redact.sh) | factory-runner |
| `runner/lib/record.sh` | `record_trap <stage>` / `record_start` / `record_end`: `.factory/stages/<stage>.json`; owner check | [record.sh](runner/lib/record.sh) | factory-runner |
| `runner/lib/agent.sh` | `run_agent <agent> <prompt-file> [--session <id>]`: clean env, transcript in `.factory/logs/`, session record (tokens, cost) in `.factory/sessions/` | [agent.sh](runner/lib/agent.sh) | factory-runner |
| `runner/lib/checks.sh` | One function per check (pass/fail/infra), lint filtered to changed lines, hygiene, result-file validator | [checks.sh](runner/lib/checks.sh) | factory-gates |
| `runner/lib/fixloop.sh` | `gate_loop`: bounded fix rounds, infra retry, base check → `.factory/base-check.json` | [fixloop.sh](runner/lib/fixloop.sh) | factory-gates |
| `runner/lib/subject.sh` | Commit type, scope, subject (≤60 incl. prefix), branch slug | [subject.sh](runner/lib/subject.sh) | factory-delivery |

Scripts with `--self-test` test themselves (they need `python3` with PyYAML). `stub.sh` is a
placeholder for stages a later phase fills: it records the stage as `skipped`
and exits 0, so the pipeline runs end to end from phase 3 on. Install with
`sed -e 's/__STAGE__/build/g' -e 's/__OWNER__/factory-gates/g' runner/stub.sh > <factory>/runner/build.sh`.

Secrets, by the same names in all skeletons: `TRACKER_TOKEN` (intake), `GIT_READ_TOKEN`
(prepare, rework-collect), `GIT_BOT_TOKEN` (deliver only: push and PR/MR, no merge),
`MODEL_API_KEY` (implement, build, verify, review; exported only into the agent's environment,
referenced by the runtime config via env such as `{env:MODEL_API_KEY}`, never written to a
file). See [03](../docs/03-runners.md) and [13](../docs/13-security.md).

In-repo factory: `.factory/` and any agent config or `AGENTS.md` copied into a product repo are
git-ignored (prepare adds them to `.git/info/exclude`) and skipped by deliver. Prefer loading
instructions through the runtime's config (`runner/lib/agent.sh`) over copying them.

Agent instructions are runtime-neutral Markdown; they work with OpenCode, Claude Code, Codex and
similar runtimes as the session prompt or a rules file.
