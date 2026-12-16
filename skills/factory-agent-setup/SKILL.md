---
name: factory-agent-setup
description: Phase 4 of the factory setup. Creates the spec template for the chosen task types, the workspace AGENTS.md, workflows/common.md with lean-output rules, one task-type instruction file, the result file schema and example, and the agent permission config (edit product repos and .factory/ only, no git commit/push). Use when the user wants to set up agent instructions, the spec/ticket template, task types, result.yaml or agent permissions.
---

# factory-agent-setup

Gives the agent its instructions and limits. Background: `docs/05-spec-and-intake.md` (spec,
task types), `docs/06-agent-instructions.md` (layering, lean output, result file),
`docs/13-security.md` ("Agent permission config"). Templates: `templates/spec-template.md`,
`templates/agent-instructions/`, `templates/result-file.schema.yaml`,
`templates/result-file.example.yaml`.

## 1. Read state

- Read `<factory>/setup/answers.yaml` and `progress.md`. Use `assess:` (`repos`, `languages`,
  `rules_files`), `design:` (`first_task_type`, `later_task_types`, `autonomy`), `runner:`
  (`runtime`, `agent_model`). Skip questions answered under `agent_setup:`.
- If `runner.runtime` is missing, assume OpenCode and say so.

## 2. Inspect the project

- Each repo's `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `README.md`, style guides, lint
  configs, contract/generated directories (AIDL, proto, OpenAPI, schemas) and docs on adding
  common things (guides that could back a recipe task type).
- Human-oriented rules the agent must ignore (e.g. "ask before…", "run the full suite").
- Recent merged PR/MR titles to see which change kinds are frequent.

## 3. Ask (max 4 per round)

1. **Task types to support now** (why: each type needs its own instruction file and evals)
   - a) `design.first_task_type` only (recommended: start with one)
   - b) bugfix + small feature
   - c) add a recipe type (e.g. "add a config property") — only with an existing guide
2. **Required spec fields** beyond `factory: v1`
   - a) `kind`, `goal`, optional `repos`, `acceptance`, `constraints` (recommended; field names
     as in `templates/spec-template.md`: the task type field is `kind`)
   - b) also require `acceptance` (stricter intake, more failed intakes)
   - c) custom list (user names them)
3. **Language and style rules to include**
   - a) point to the repos' own style docs and formatters only (recommended)
   - b) add short project rules (naming, comments, test placement) — propose from inspection
   - c) none
4. **Repo docs agents must read** — propose the list found in step 2 (e.g. each repo's
   `AGENTS.md` + one contributing guide); ask the user to confirm, add or drop, and which
   human-oriented instructions the agent must ignore.

## 4. Confirm

Show the file list below with one line each; ask for a yes.

## 5. Generate (paths under `<factory>/`)

1. **`spec-template.md`** — copy `templates/spec-template.md`; keep the envelope, list only the
   chosen task types and required fields, keep one example per type with project-like content
   (no real ticket keys).
2. **`instructions/AGENTS.md`** (prepare copies `<factory>/instructions/` to `.factory/agent/`;
   `implement.sh` puts it into the session prompt) — from
   `templates/agent-instructions/AGENTS.md`: repos and paths, cross-repo rules (contract first),
   docs to read (Q4), instructions to ignore, build output dirs not to touch.
3. **`instructions/workflows/common.md`** — from `templates/agent-instructions/common.md`:
   steps, lean-output rules (smallest change, no unrequested docs/tests/refactors, no ticket keys
   or history in code/docs, no defensive code, test once at the lowest level), autonomy (finish
   with documented assumptions, never ask), limits, result file. Fill the placeholders:
   check command `factory-check build` (and `factory-check test` if there are slow suites),
   result validator `factory-check result`. `factory-check` is created by `factory-gates`
   (`templates/runner/bin/factory-check`); it validates `.factory/result.yaml` against the schema
   and the common.md rules (summary length, no `.factory/` mentions, `blocked_reason`, one
   `review_responses` entry per rework thread). The agent finds it on PATH: `prepare.sh` writes
   `.factory/agent.env` with `<factory>/bin` first and `lib/agent.sh` uses it. Keep it ≈120 lines.
4. **`instructions/workflows/<type>.md`** — one per chosen type, 10–25 lines, patterned on
   `templates/agent-instructions/bugfix.md`; start with the first type.
   Also copy **`instructions/workflows/fix.md`** (fix-round prompt, used by `lib/fixloop.sh` and
   `review.sh`) and **`instructions/workflows/rework.md`** (rework mode) from
   `templates/agent-instructions/`; fill their placeholders (default branch, resources the agent
   doesn't have). `factory-review` adds `instructions/workflows/review.md`.
   Then set **`<factory>/config/factory.env`** `FACTORY_DEFAULT_KIND=<agent_setup.task_types[0]>`
   (add or update the line): intake fills a missing spec `kind` from it, so `kind` stays optional.
5. **`schema/result-file.schema.yaml`** + **`schema/result-file.example.yaml`** — copy; set the
   `kind` enum to the chosen task types; keep fields in sync with what `deliver.sh` will read.
6. **Permission config** — OpenCode (reference; syntax per opencode.ai/docs/permissions and
   /docs/agents, V2): an agent file `<factory>/instructions/opencode/agents/factory.md`. prepare
   copies `instructions/` to `.factory/agent/`; `lib/agent.sh` runs
   `run_agent factory <prompt>` with `OPENCODE_CONFIG_DIR=.factory/agent/opencode`, so nothing is
   copied into the product repos. Rules are an ordered list and the **last
   match wins**; unmatched checks become `ask`, which a headless run can't answer, so start with
   a deny-all rule and put the hard denies last:

   ```markdown
   ---
   description: Factory implementer, headless
   mode: primary
   model: <provider>/<runner.agent_model>
   permissions:
     - { action: "*", resource: "*", effect: deny }        # also denies question, webfetch, subagent
     - { action: read, resource: "*", effect: allow }
     - { action: glob, resource: "*", effect: allow }
     - { action: grep, resource: "*", effect: allow }
     - { action: edit, resource: "<repo>/*", effect: allow }     # one per product repo
     - { action: edit, resource: ".factory/*", effect: allow }
     - { action: shell, resource: "<build or test command> *", effect: allow }
     - { action: shell, resource: "factory-check *", effect: allow }
     - { action: shell, resource: "git diff *", effect: allow }  # also status, log, show
     - { action: read, resource: "*.env", effect: deny }
     - { action: read, resource: "*.env.*", effect: deny }
     - { action: edit, resource: "*/.git/*", effect: deny }      # git internals, every repo
     - { action: edit, resource: ".git/*", effect: deny }
     - { action: edit, resource: ".opencode/*", effect: deny }
     - { action: edit, resource: ".factory/agent/*", effect: deny }  # installed instructions
     - { action: edit, resource: "<factory-folder>/*", effect: deny } # in-repo factory only
     - { action: edit, resource: "AGENTS.md", effect: deny }     # the workspace-root copy
     - { action: shell, resource: "git commit *", effect: deny }
     - { action: shell, resource: "git push *", effect: deny }
     - { action: shell, resource: "gh *", effect: deny }
     - { action: shell, resource: "glab *", effect: deny }
   ---
   Factory implementer. Your instructions are in the session prompt.
   ```

   Keep the body to that one line: `implement.sh` sends AGENTS.md, common.md and the task-type
   file in the prompt, so the agent file only carries model and permissions.
   **Single repo at the workspace root** (in-repo factory, or one repo checked out as the
   workspace): there is no `<repo>/` prefix; use `{ action: edit, resource: "*", effect: allow }`
   and rely on the deny rules after it (`.git/*`, the factory folder, `.factory/agent/*`,
   `AGENTS.md`).

   Keep the shell allowlist narrow; shell patterns match the raw command text. OpenCode V1 used
   `permission:` with `bash`/`edit` maps instead; check `opencode --version` and the docs.
   Other runtimes, briefly (check your runtime's docs): Claude Code `.claude/settings.json`
   `permissions.allow`/`deny` rules, run with `-p`; Codex `--sandbox workspace-write` with
   approvals `never`.
   In-repo factory: the factory folder is tracked in the product repo, so the `edit` allow on
   `<repo>/*` would cover it; the deny rule after it keeps it read-only. `.factory/`, copied
   agent configs and the copied AGENTS.md are git-ignored, and `deliver.sh` excludes them.
   Environment cleaning is done once in `lib/agent.sh` (`env -i`, only `MODEL_API_KEY` passes;
   from `factory-runner`); every session — implement, fix rounds, review — goes through
   `run_agent <agent-name> <prompt-file> [--session <id>]`. Don't add a second agent call.

## 6. Verify

- YAML/JSON parse of schema, example and permission config (`python3 -c 'import yaml,json…'`).
- Validate the example: copy it to a scratch workspace's `.factory/result.yaml` and run
  `<factory>/bin/factory-check result` once `factory-gates` has created it (or
  `bash templates/runner/lib/checks.sh --self-test`, which validates the example and rejects a
  bad file). Needs python3 + PyYAML; `jsonschema` is used when installed.
- Size check: `wc -l` of `AGENTS.md` + `common.md` + type file; warn above ~250 lines total
  (docs/06-agent-instructions.md "Measure instruction size per session type").
- Grep generated files for ticket keys, hostnames, tokens.

## 7. Update state

Under `agent_setup:` write `task_types`, `required_fields`, `style_rules`, `docs_to_read`,
`ignore_rules`, `result_schema` (path), `permission_config` (path), `default_kind`, `generated`. Mark phase 4 `done` in `progress.md`.

## 8. Next

Check that `<factory>/runner/implement.sh` calls `run_agent factory …` (from `factory-runner`)
and continue with `factory-gates`, which creates `factory-check` named in common.md.
