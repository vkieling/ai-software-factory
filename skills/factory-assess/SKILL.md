---
name: factory-assess
description: Phase 1 of the AI software factory setup. Inspects the project (single or multi repo, languages, build and test commands and durations, CI, git hosting, issue tracker, linters, contribution rules, constraints such as secrets, network, devices, emulators, long builds) and writes <factory>/setup/assessment.md. Use for "assess the project for a factory", "factory assessment", or when factory-guide reaches phase 1.
---

# Factory assess

Produces `<factory>/setup/assessment.md`: the facts every later phase builds on. Propose, don't
interrogate: find answers in the project first and ask the user only to confirm or correct.
Background: docs/01-concept.md (good and poor fits), docs/03-runners.md (runner constraints),
docs/07-quality-gates.md (test setups, long builds).

## 1. Read state

Read `<factory>/setup/answers.yaml`. Use `guide.factory_path` and the repo list if present.
Skip every question whose answer is already under `assess:`.

## 2. Inspect the project

Read-only. Do not build or run tests in this step.

| Topic | Where to look |
|---|---|
| Repos | `git remote -v`, sibling repos, submodules, manifest files (`repo` manifests, workspace files) |
| Languages | file extensions count, `package.json`, `pyproject.toml`, `go.mod`, `Cargo.toml`, `pom.xml`, `build.gradle*`, `CMakeLists.txt`, `Android.bp` |
| Build system and commands | the files above, `Makefile`, `justfile`, scripts dirs, README "build" sections, CI job scripts |
| Test suites | test folders, test configs (`jest`, `pytest`, `go test`, JUnit, `TEST_MAPPING`, Playwright/Cypress), CI test jobs and their timeouts |
| CI system | `.github/workflows/`, `.gitlab-ci.yml`, `Jenkinsfile`, other CI configs; runner labels (self-hosted?) |
| Git hosting | remote URLs (GitHub / GitLab / other); default branch; protected-branch hints |
| Issue tracker | ticket keys in recent commit messages and branch names, links in README/CONTRIBUTING, PR/MR templates |
| Linters/formatters | `.editorconfig`, `.clang-format`, `.eslintrc*`, `ruff`/`black`, `ktlint`, pre-commit config |
| Contribution rules | `AGENTS.md`, `CONTRIBUTING.md`, `CODEOWNERS`, commit message conventions (look at `git log --oneline -30`) |
| Constraints | secrets needed for build (registries, signing), network access, hardware, emulators/devices, multi-hour builds, disk size of the tree |

Never print credentials found in remote URLs or config files; note only "credentials embedded
in remote URL" as a finding.

## 3. Ask (rounds of at most 4, only for gaps and confirmations)

Round A: confirm findings.

1. **Repositories in scope:** "I found <list>. Which can the factory change?" All found
   (recommended) · Only <main repo> · Add more (paths)
2. **Build command:** "<found command>" Correct (recommended) · Different: … · No build step
   (interpreted language; dependency install `<found install command>` is recorded as the
   build, and gates start with lint/tests) · No local build possible (CI only)
3. **Test suites:** list each found suite with command. Confirm · Edit · Add missing
4. **Issue tracker:** <found> (recommended) · GitHub Issues · GitLab Issues · Jira · Other ·
   None (specs as files)

Round B: durations and constraints (why: durations decide runner, timeouts and which tests
run in gates, see docs/07-quality-gates.md).

1. **How long do build and each test suite take?** Give rough minutes per suite; or let me run
   the quick ones now (only suites you expect to finish in under ~5 minutes, with your consent) ·
   I don't know (I'll mark them `unknown`; measure in factory-gates)
2. **Special constraints?** (multi-select) Emulator or device tests · Builds over 30 minutes ·
   No outbound network on build machines · Build needs secrets (registry, signing) · Shared
   hardware, one build at a time · None
3. **Is main usually green?** Yes (recommended assumption) · Often broken · Don't know. Why: a
   red main turns into "product" failures; docs/07-quality-gates.md (base check).

If the user agrees to timing runs: run each chosen command once with a timeout, record wall
time and pass/fail; stop and report if anything asks for credentials. If a tool is missing on
this machine (e.g. `pytest`, `node`), don't install it: record `minutes: unknown` with the note
"tool missing locally; measure in factory-gates" and continue.

## 4. Confirm

Show the assessment as a short table (topic → finding → source: found / user / measured) and
the poor-fit warnings, if any, from docs/01-concept.md (e.g. no tests at all, every change
needs hardware nobody can automate). Get a yes or corrections.

## 5. Generate

Write `<factory>/setup/assessment.md`:

```markdown
# Assessment: <project>
Date: <date>

## Repositories
| repo | path | hosting | default branch | in scope |
## Languages and build
| repo | languages | build system | build command | duration |
## Tests
| suite | command | kind (unit/integration/e2e/device) | duration | notes |
## CI and hosting
## Issue tracker
## Linters, formatters, contribution rules
## Constraints
## Fit and risks
<good-fit signals, poor-fit warnings, open questions>
```

Repo `path` values are absolute or relative to the workspace root (CONVENTIONS.md "Location").
Write answers to `answers.yaml` under `assess:` with the fields in CONVENTIONS.md
"answers.yaml keys" (`repos`, `languages`, `build`, `tests`, `ci`, `hosting`, `tracker`,
`linters`, `rules_files`, `constraints`, `main_green`, `generated`); unknown durations as
`minutes: unknown`; an interpreted repo without build step as `build: {command: none, note: "no
build step (interpreted)"}` (or the install command).

## 6. Verify

- `answers.yaml` parses (CONVENTIONS.md "Verify helpers"); every in-scope repo has a build command or an explicit "none".
- Every test suite has a duration or `unknown`.
- No secrets or credentialed URLs in either file.

## 7. Update state

Set phase 1 to `done` in `progress.md` with `setup/assessment.md`; put unknowns into notes.

## 8. Next

Tell the user the top 3 findings that shape the design (e.g. "long build → dedicated runner,
one slot") and hand back to `factory-guide` (next: `factory-design`).
