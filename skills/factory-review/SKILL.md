---
name: factory-review
description: Phase 6 of the factory setup. Creates the read-only AI reviewer — instructions from the blueprint review template with the severity scale, reviewer permission config, <factory>/runner/review.sh wiring, and review-fix loop limits (max rounds, stop when blocking findings don't decrease, doc-only fixes skip rebuild). Use when the user wants to set up AI code review, the reviewer agent, severity/blocking rules, review.yaml or the review-fix loop.
---

# factory-review

Background: `docs/08-ai-review.md` (inputs, checklist, severity, review-fix loop),
`docs/13-security.md` ("Read-only reviewer"). Template:
`templates/agent-instructions/review.md`.

## 1. Read state

- Read `<factory>/setup/answers.yaml` and `progress.md`. Use `runner:` (`runtime`,
  `model_provider`, `agent_model`), `agent_setup:` (`docs_to_read`, `style_rules`), `gates:`
  (`gates`: what they already prove).
  Skip answered `review:` questions.

## 2. Inspect the project

- Documented repo rules that a reviewer can check (AGENTS.md, CONTRIBUTING, style guides,
  architecture rules, contract/versioning rules, test placement). Each becomes a candidate
  checklist item.
- Typical diff size of merged PR/MRs (to set the diff-size limit).

## 3. Ask (max 4 per round)

1. **Reviewer model** (why: a different model or fresh session catches what the agent missed)
   - a) same provider, strongest available model, fresh session (recommended)
   - b) a different provider/model family than the agent
   - c) same model as the agent (cheapest)
2. **Which severities block**
   - a) `critical` + `high` block; `medium`/`low` reported in the PR/MR (recommended)
   - b) only `critical` blocks
   - c) `critical`, `high`, `medium` block (expect more rounds)
3. **Max review-fix rounds**
   - a) 2 (recommended) b) 3 c) 0 — review only, deliver findings as draft
4. **Project-specific checklist items** — show the candidates from step 2 (e.g. "contract
   changes also update the frozen API", "no new public API without docs"); user confirms,
   edits or adds. Documented rules are findings, not taste.

## 4. Confirm

Show: reviewer model, blocking severities, rounds, checklist items, files, and the proposed
**diff-size limit**: above N changed lines (default 1500, or ~3× the typical PR/MR) the reviewer
gets the file list plus per-file diffs it can open, not the whole diff inline.

## 5. Generate

1. **`<factory>/instructions/workflows/review.md`** — copy `templates/agent-instructions/review.md`; adapt
   the severity table's "Blocks?" column to Q2, add the checklist items from Q4 under "Check",
   point to the docs from `agent_setup.docs_to_read`. Keep the output format unchanged: the
   reviewer answers with YAML only.
2. **Reviewer permission config** — fully read-only; it writes no file, not even
   `review.yaml`. OpenCode (V2 syntax, same rules as in `factory-agent-setup`: last match wins,
   deny-all first): `instructions/opencode/agents/factory-review.md`, copied to the workspace's
   `.factory/agent/opencode/agents/` at prepare (`run_agent factory-review` uses it):

   ```markdown
   ---
   description: Factory reviewer, read-only, headless
   mode: primary
   model: <review.model>
   permissions:
     - { action: "*", resource: "*", effect: deny }    # edit, question, webfetch, subagent stay denied
     - { action: read, resource: "*", effect: allow }
     - { action: glob, resource: "*", effect: allow }
     - { action: grep, resource: "*", effect: allow }
     - { action: shell, resource: "git diff *", effect: allow }   # also log, show, blame, status
     - { action: shell, resource: "rg *", effect: allow }
     - { action: shell, resource: "ls *", effect: allow }
     - { action: read, resource: "*.env", effect: deny }
     - { action: read, resource: "*.env.*", effect: deny }
   ---
   Factory reviewer, read-only. Your instructions are in the session prompt.
   ```

   Body: that one line. `review.sh` sends the reviewer instructions from item 1 in the prompt;
   don't duplicate them in the agent file. Claude Code / Codex: read-only equivalents
   (`permissions.deny` for Edit/Write; `--sandbox read-only`); check your runtime's docs.
3. **`<factory>/runner/review.sh`** ← copy `templates/runner/review.sh`; set `REVIEW_BLOCKING`
   (Q2) and `REVIEW_DIFF_LIMIT` defaults. What it does:
   - prompt: `instructions/workflows/review.md` + spec + `acceptance_inferred` + diff of every repo (or the
     file list above the limit) + previous findings and the implementer's assumptions on re-review
   - runs `run_agent factory-review <prompt>` (fresh session) and reads the answer from the
     transcript `lib/agent.sh` writes (`.factory/logs/agent-factory-review-<n>.log`). The
     `extract` function takes the last ```` ```yaml ```` block, or the text from the last
     `summary:` line, and understands JSON event streams (`opencode run --format json`,
     `claude -p --output-format stream-json`). Check the runtime's output format once with a
     real run and adapt `extract` if it differs.
   - validates (YAML, verdict pass/fail, every finding has severity + file, verdict consistent
     with blocking findings); anything else is a review error (stage `failed`), never "no findings"
   - blocking findings → fix prompt → `run_agent factory` → files touched by the fix only docs
     and hygiene passes → skip rebuild; else `build.sh` + `verify.sh` → re-review
   - stops when rounds are exhausted or the blocking count did not drop: exit 1, or exit 0 with
     verdict `fail` kept when `REVIEW_ON_BLOCKED=draft` (deliver.sh then opens a draft)
   - writes `.factory/evidence/review-rounds.json` and `record_end review` with fix rounds
   - **Rounds:** the pipeline calls `review.sh --max-fix-rounds "${REVIEW_MAX_FIX_ROUNDS:-2}"`.
     Set `REVIEW_MAX_FIX_ROUNDS` = Q3 in the pipeline env (GitHub `env:`, GitLab `variables:`,
     local loop config); don't edit the call.
4. **`<factory>/setup/review.md`** — settings summary and how findings reach the PR/MR (body
   section; inline comments later in `factory-delivery`).

## 6. Verify

- `bash -n <factory>/runner/review.sh`; `bash <factory>/runner/review.sh --self-test`
  (answer extraction from plain, fenced and JSON-stream output; bad answers = review error).
- Offline permission check: `bash <factory>/runner/review.sh --check-permissions
  <factory>/instructions/opencode/agents/factory-review.md` — deny-all first, only read/glob/grep
  and read-only shell commands allowed.
- Dry run the reviewer on a recent merged PR/MR diff with a sample spec; check `review.yaml`
  parses, findings name file and line, verdict matches blocking severities.
- Confirm the reviewer cannot edit: with a model available, ask it to write a file in the dry
  run and expect a denial. Without model access (CI secrets not set yet), the offline check
  above is enough for now; do the live check on the first pilot run.

## 7. Update state

Under `review:` write `model`, `blocking`, `max_rounds`, `checklist`, `diff_size_limit`,
`permission_config`, `generated`. Mark phase 6 `done` in `progress.md`.

## 8. Next

Continue with `factory-delivery`. Suggest tracking reviewer precision later
(`docs/08-ai-review.md` "Measuring the reviewer").
