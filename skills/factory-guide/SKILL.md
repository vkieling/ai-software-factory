---
name: factory-guide
description: Entry point for setting up an AI software factory for an existing project. Use when the user says "set up an AI software factory", "create a factory", "factory setup", "resume factory setup" or "where are we with the factory". Creates the setup state, asks where the factory lives, then runs the ten phase skills (factory-assess … factory-iterate) in order with skip, resume and jump-back.
---

# Factory guide

Orchestrator only. It owns the state files, the factory location and the phase order; every
phase's logic lives in its own skill. Follow [CONVENTIONS.md](../CONVENTIONS.md) (location,
state, answers.yaml keys, how to ask).

## The phases in brief (tell the user this, in 3–4 lines)

> We build the factory in ten short phases. First we look at your project and decide the scope
> (assess, design). Then we build the first path from ticket to PR/MR: runner, agent setup,
> gates, AI review, delivery. Last we make it measurable and improvable: observability, evals,
> improvement rounds. You can skip, pause and resume at any phase; the factory never merges.

Phase order (skill names): `factory-assess`, `factory-design`, `factory-runner`,
`factory-agent-setup`, `factory-gates`, `factory-review`, `factory-delivery`,
`factory-observability`, `factory-evals`, `factory-iterate`. Background: docs/14-build-up.md.

## 1. Read state

- Look for an existing `setup/answers.yaml`: check `factory/`, then any folder in the repo
  containing `setup/answers.yaml`, then ask whether a separate factory repository already
  exists (path).
- Found: read `answers.yaml` and `setup/progress.md`, show the progress table, and go to step 4
  with the resume question.
- Not found: new setup, continue with step 2.
- Check the blueprint is reachable: `docs/` next to `skills/`. If not, ask once for the
  blueprint path and store it as `blueprint_root`.

## 2. Inspect (new setup only)

Inspect: is the working directory a git repo, its remotes (GitHub / GitLab), whether there are
sibling repos (multi-repo), whether a `factory/` folder already exists.

## 3. Ask where the factory lives (new setup only)

One round:

1. **Where should the factory live?** It holds pipelines, instructions, scripts and run
   records; where it lives decides who can change it and how it is deployed.
   - Folder in this repository (recommended for a single repo and a first factory)
   - Separate factory repository (recommended for multi-repo projects or when product CODEOWNERS
     should not review factory changes); give its path or let me create the folder
2. **Folder name or repo path?** In-repo: `factory/` (recommended) · other name. Separate repo:
   its path; the factory then lives at that repo's root.
3. **How do you want to go?** Guided, phase by phase with a stop after each (recommended) ·
   Run straight through, stopping only for questions (you can still say "skip <phase>" or
   "pause" at any question)

Layout inside the factory (scripts in `runner/`, helpers in `runner/lib/`, where the pipeline
file goes): CONVENTIONS.md "Location". The run scratch dir stays `.factory/`; the factory folder
must differ from it.

## 4. Confirm and create state

Show: factory location, folder name, the files about to be created. On yes, create:

- `<factory>/setup/answers.yaml`:

  ```yaml
  guide:
    factory_location: in-repo | separate-repo
    factory_path: <repo-relative path, e.g. factory, or absolute path of the factory repo>
    mode: guided | straight
  blueprint_root: <path>   # only when not next to skills/
  ```

- `<factory>/setup/progress.md`: a table `# | phase | skill | status | generated files | notes`
  with all ten phases at `todo` and, as the last row, literally
  `| summary | – | factory-guide | todo | | |`. Paths in "generated files" inside the factory
  are relative to `<factory>`; paths outside it (pipeline file) are relative to the repo root.
  List literal paths, no globs (`runner/build.sh, runner/verify.sh`, not `runner/*.sh`), so
  step 6 can check each one exists.

On resume, ask instead: **Continue where?** Next `todo` phase: <name> (recommended) · Redo a
done phase (pick) · Jump to a later phase (warn which earlier outputs it needs) · Show what
was generated so far.

## 5. Generate: run the phases

For each phase in order, starting at the chosen one:

1. Skip phases marked `done` or `skipped` unless the user picked them.
2. Announce the phase in one line (name, what it produces, doc link).
3. Load the phase skill by name and follow it. Do not inline its logic here.
4. After it returns, check its row in `progress.md` is updated (status and generated files); fix
   it if not.
5. In guided mode ask: **Next?** Continue with <next phase> (recommended) · Pause here ·
   Skip <next phase> (record why in notes) · Go back to <phase> (re-run it; later phases that
   depend on changed answers are marked `todo` again with a note). To save a round trip, ask
   this together with the phase's own confirm step ("Write these files and continue with
   <next phase>?"), as in CONVENTIONS.md "How to ask".
6. In straight mode don't stop between phases, but accept "skip <phase>" (or "pause") at any
   question: mark that phase `skipped` with the user's reason in notes, check the dependencies
   below, and go on. Tell the user once at the start that they can say this.

Dependencies to respect when skipping or jumping: design needs assess; runner, agent-setup and
gates need design; review and delivery need runner; observability needs runner; evals need
gates; iterate needs observability. If a needed phase is `todo`, say so and offer to run it first.

## 6. Verify

When all phases are `done` or `skipped`:

- Every file listed in `progress.md` exists.
- `answers.yaml` and the pipeline YAML parse (python3 + PyYAML, else ruby, else yq; see
  CONVENTIONS.md "Verify helpers").
- Shell scripts pass `bash -n` (and `shellcheck` if installed).
- `answers.yaml` uses only the keys in CONVENTIONS.md "answers.yaml keys".
- No secrets in generated files (grep for token-like strings); only variable names.

Report any failure and offer to re-run the owning phase.

## 7. Update state

Set the `summary` row in `progress.md` to `done` with the date and the next-step choice.

## 8. Summarise and next steps

Show a table of generated files grouped by phase (from `progress.md`), the secrets/variables the
user must set and where (`TRACKER_TOKEN`, `GIT_READ_TOKEN`, `GIT_BOT_TOKEN`, `MODEL_API_KEY`
plus project ones, from `setup/secrets.md`), and the open items from each phase's notes. Then next steps:

1. **Dry run on a first real ticket:** pick a recent ticket of the first task type, write its
   spec from the spec template, launch with delivery disabled (or to a draft PR/MR), and check
   every stage and the run record.
2. **Real run:** same ticket or a new one, full delivery; a person reviews and merges the PR/MR.
3. After ~10 runs: run `factory-iterate` for the first improvement round (docs/15-improvement-loop.md).

The guide can be resumed any time ("resume factory setup"); it reads `progress.md`.
