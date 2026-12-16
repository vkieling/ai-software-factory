---
name: factory-observability
description: Phase 8 of the factory setup. Generates <factory>/runner/report.sh that always writes .factory/run.json (run-record/v1), classifies failures automatically (input, infra, product via base check, agent), tracks cost per model, stores records centrally and plans a minimal dashboard. Use for "run record", "report stage", "metrics", "dashboard", "failure categories", "cost tracking", "why did the run fail".
---

# factory-observability

Every run leaves a record that answers "what happened, why, what did it cost". Background:
docs/10-observability.md (fields, categories, metrics), docs/12-operations.md (jobs, alerts),
docs/02-architecture.md "State and artifacts".

## 1. Read state

- Read `<factory>/setup/answers.yaml`; use `design.runner`, `design.measures`,
  `design.first_task_type`, `runner.stages`, `runner.runtime`, `gates.base_check`, `delivery.*`.
- Skip questions already answered under `observability:`.
- Requires `<factory>/runner/lib/record.sh` from phase 3; if `gates.base_check` is missing,
  note that the **product** category can't be detected (failures land in `agent` with reason
  "no base check") until phase 5 adds it.

## 2. Inspect

- Runner artifact support: GitHub Actions `actions/upload-artifact` + `$GITHUB_STEP_SUMMARY`,
  GitLab `artifacts:` + job reports, local loop → a folder.
- Where the agent runtime reports tokens/cost (e.g. OpenCode session export, JSON logs).
- Existing infra the team runs: object storage, a Postgres/SQLite, Pages hosting, Grafana.
- `.gitignore` of the factory repo (for a local records folder).

## 3. Ask

1. **Where records live** — why: the dashboard and every improvement round read from here.
   Propose by runner type: a persistent runner or local loop → git-ignored `<factory>/records/`
   on that machine + CI artifacts (recommended there). **Hosted/ephemeral runners** lose local
   files after the job → CI artifacts for details plus an object-store bucket or a small
   collector endpoint for the durable copy (recommended there; `RECORDS_UPLOAD_CMD`) ·
   artifact/object store bucket (`records/<yyyy-mm>/<run-id>/`) · small database (SQLite file,
   Postgres) with JSON column · combination: artifacts for details, DB for the index.
2. **Retention** — run records 1 year, full logs and transcripts 30 days (recommended) ·
   records forever, logs 90 days · custom. Transcripts feed docs/15 rounds, so keep ≥ the round cadence.
3. **Metrics first** — pick up to 4: raw + adjusted success rate (recommended) · fix rounds per
   stage (recommended) · time per stage, median/p90 (recommended) · cost per run and per model
   (recommended) · PR/MR size · review rounds and convergence · queue time · human review comments per PR/MR.
4. **Dashboard** — static HTML report generated from records (recommended) · CI job summary
   only · small web app later (record as a follow-up, not now).

Second round (only if relevant):

5. **Cost source** — runtime-reported (recommended when available) · estimated from tokens ×
   price table in `<factory>/config/prices.yaml` (marked `estimated`). Where runtimes report it
   (verify with the installed version): OpenCode `opencode run --format json` events and
   `opencode export <session>` (tokens/cost per message), `opencode stats`; Claude Code
   `claude -p --output-format json` (`total_cost_usd`, `usage`); Codex `codex exec --json`
   (token usage events). If unsure: "check your runtime docs", start with `estimated`.
   `lib/agent.sh` writes one file per session, `.factory/sessions/<agent>-<n>.json`:
   `{"agent", "model", "started", "ended", "tokens": {"input", "output", "cache_read"},
   "cost_usd": number|null}`. `report.sh` sums them into `run.json` `cost: {usd, source}`
   (`runtime`, `estimated`, `mixed` or `unknown`); a session with `cost_usd: null` is priced from
   `<factory>/config/prices.yaml`, USD per million tokens per model as the runtime names it:

   ```yaml
   anthropic/claude-sonnet-4-5: {input: 3.00, output: 15.00, cache_read: 0.30}
   ```

   Take the numbers from the provider's price page and note the date in a comment.
6. **Alerts** — none yet (recommended for phase 1) · chat webhook for: job failed twice, cost
   over daily cap, slot held past timeout. Name the secret (`FACTORY_ALERT_WEBHOOK`), never ask the value.

## 4. Confirm

Show: files, storage location, retention, chosen metrics, dashboard form, classification order.
Get a yes.

## 5. Generate

- `<factory>/runner/report.sh` ← copy `templates/runner/report.sh`; runs **always**
  (`if: always()` / `when: always` / `trap` in the local loop). It merges
  `.factory/stages/*.json` (`lib/record.sh`), `.factory/mode`, `delivery.json`, `review.yaml` +
  `evidence/review-rounds.json`, `sessions/*.json`, `eval-score.json` and the spec hash into
  `.factory/run.json` (`schema: run-record/v1`, fields per docs/10-observability.md; a missing
  stage is omitted, never a placeholder). Classifier, in order, with evidence:
  1. intake failed, or `result.yaml` `status: blocked` → `input`
  2. stage reason `infra…` or a pattern from `<factory>/config/infra-patterns.txt` in the logs
     (connection refused, no space left, runner lost, `factory: missing tool`, command not
     found) → `infra`
  3. `.factory/base-check.json` (`{"base", "checks": {"<check>": {"fails_on_base"}}}`, written
     by the gates) says the failing check fails on base → `product`
  4. else → `agent` (evidence "no base check" when the file is missing)
  Mode `dry-run` and `eval` runs get outcome `dry-run` / `eval`; a failure there is recorded for
  diagnosis with `counted: false` and never counts as an agent failure. The log excerpt comes
  from the failing stage (the failing check's evidence log, else that stage's logs). Log
  excerpts and stored logs go through `redact`. At the end it removes `.factory/owner` (frees
  the workspace for the next run). Store: `FACTORY_RECORDS`
  (`<records>/<yyyy-mm>/<run-id>/`), then `RECORDS_UPLOAD_CMD` for hosted runners (e.g.
  `aws s3 cp --recursive {dir} s3://<bucket>/records/{month}/{id}/`); the pipeline also uploads
  `.factory/run.json` and logs as artifacts. Appends one line to `$GITHUB_STEP_SUMMARY` when set.

- Check every `<factory>/runner/<stage>.sh` still calls `record_start`/`record_end` (phase 3
  stubs); list missing calls for the owning phase instead of editing its files.
- `<factory>/config/prices.yaml` (if estimated cost) and `<factory>/config/infra-patterns.txt`.
- Dashboard per answer:
  - static: copy `templates/tools/render-report.py` to `<factory>/tools/` (Python 3 stdlib only):
    `render-report.py <records-dir> -o report.html` → weekly counted runs, raw and adjusted
    success, fix rounds, median/p90 duration, cost; run list with the failure reason per row
    (eval and dry-run listed, not counted). Publish via Pages or as an artifact.
  - CI summary: append a Markdown table to `$GITHUB_STEP_SUMMARY` / GitLab job log.
- Retention: artifact `expire_in`/`retention-days` in the pipeline snippet, or a cleanup line for
  the local folder; add `<factory>/records/` to `.gitignore` if local.
- Short `<factory>/setup/observability.md`: storage, retention, metrics, how to override a category.

## 6. Verify

- `bash -n` / `shellcheck` on scripts.
- `bash <factory>/runner/report.sh --self-test`: fixture runs (delivered, gate failing on base,
  intake failure, eval) → categories `null`/`product`/`input`, outcome `eval`; cost summed from a
  runtime-priced and a `prices.yaml`-priced session; owner marker removed; excerpt from the
  failing check; a fake token in a log is redacted in the stored copy.
- `python3 <factory>/tools/render-report.py --self-test`; then render from the real store and
  show the user the output path.

## 7. Update state

Under `observability:` write `store`, `retention_records`, `retention_logs`, `metrics`,
`dashboard`, `cost_source`, `alerts`, `generated`. Mark phase 8 done in `progress.md`.

## 8. Next

Remind: run one smoke run and open the report.
Next phase: `factory-evals`.
