# AI software factory blueprint

An AI software factory turns a structured ticket into a pull/merge request that people review
and merge. A coding agent implements the change in a sandbox, deterministic gates and a separate,
read-only AI reviewer check it, and every run leaves a record you can measure. This blueprint
describes how to build one: architecture, runners, git flows, instructions, gates, review,
operations, security, and how to grow and improve it. It is derived from a real factory (see
[case-study/](case-study/README.md)) and written so any team can apply it to its own project.

**Who it's for:** engineering leads deciding whether a factory fits their team, and the
engineers who build and run one. Examples cover GitHub Actions, GitLab CI and a local or VM loop;
unit and integration tests, long builds, emulator or device tests and web UI tests; single- and
multi-repository changes.

## Reading order

- **Quick path for decision makers:** [01 Concept](docs/01-concept.md),
  [14 Building a factory in phases](docs/14-build-up.md), [case study](case-study/README.md).
- **Builders:** all docs in order, then [templates/](templates/README.md).

## Stage model

```mermaid
flowchart LR
  I[intake] --> P[prepare] --> IM[implement] --> B[build] --> V[verify] --> RV[review] --> D[deliver] --> RP[report]
  B -- fix round --> IM
  V -- fix round --> IM
  RV -- review fix --> IM
  D --> PR[PR/MR] --> H{people review and merge}
  H -- review comments --> R[rework run] --> I
```

Every run follows these stages; rework is the same pipeline with a different entry. Details in
[02 Architecture](docs/02-architecture.md).

## Documents

| Doc | Covers |
|---|---|
| [01 Concept](docs/01-concept.md) | What a factory is, why build one, core principles, good and poor fits |
| [02 Architecture](docs/02-architecture.md) | Components, data flow, stage model, run artifacts and records |
| [03 Runners](docs/03-runners.md) | GitHub Actions, GitLab CI, local/VM loop; sandboxing, secrets, shared resources |
| [04 Git flows](docs/04-git-flows.md) | Branches, commits, PR/MR flow, multi-repo changes, safe rebasing |
| [05 Spec and intake](docs/05-spec-and-intake.md) | Spec design, intake validation, snapshots, task types |
| [06 Agent instructions](docs/06-agent-instructions.md) | Instruction layering, lean-output rules, autonomy, result file |
| [07 Quality gates](docs/07-quality-gates.md) | Gate order, base check, fix rounds, helper tools, test setups |
| [08 AI review](docs/08-ai-review.md) | Read-only reviewer, severity scale, review-fix loop, measuring it |
| [09 Delivery and rework](docs/09-delivery-and-rework.md) | Commits, PR/MR text, rework from review threads, keeping PR/MRs fresh |
| [10 Observability](docs/10-observability.md) | Run records, dashboard, metrics, failure categories, logs |
| [11 Evals](docs/11-evals.md) | Practice tasks from history with hidden tests, scoring, trends |
| [12 Operations](docs/12-operations.md) | Periodic jobs, capacity, launching, deploying the factory, upkeep |
| [13 Security](docs/13-security.md) | Threat model, tokens, permissions, launch access, prompt injection |
| [14 Build-up](docs/14-build-up.md) | Building a factory in six phases from zero |
| [15 Improvement loop](docs/15-improvement-loop.md) | Measured improvement rounds with parallel agents |
| [Case study](case-study/README.md) | The anonymised real factory, mapped to each chapter |

## Using the templates

[templates/](templates/README.md) holds starting points: a spec template, agent and reviewer
instructions, the result file schema with an example, a PR/MR description, a decision record, and pipeline
skeletons for GitHub Actions, GitLab CI and a local loop. Copy them, replace the
`<placeholders>`, and write the stage scripts the pipelines call (listed in the templates
README). Each template links to the doc that explains its choices.

## Skills: guided setup

[skills/](skills/CONVENTIONS.md) holds agent skills (OpenCode reference; the `SKILL.md` format also
works in other runtimes that read skills) that walk you from an existing project to a working
factory: an entry skill, `factory-guide`, and ten phase skills from `factory-assess` to
`factory-iterate`. They inspect your project, ask a few questions per round with recommended
defaults, write starter files from the templates, and keep their state in
`<factory>/setup/answers.yaml` and `progress.md` so you can pause and resume.

- **Install:** symlink (keeps `docs/` and `templates/` reachable) or copy `skills/*` into
  `~/.config/opencode/skills/` (all projects) or a project's `.opencode/skills/`. After a copy,
  the guide asks once for the blueprint path.
- **Start:** in your project, ask the agent to load `factory-guide` ("set up an AI software
  factory"). Resume the same way.

Contributing rules and the glossary are in [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
