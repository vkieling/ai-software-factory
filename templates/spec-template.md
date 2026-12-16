# Ticket spec template (v1)

Paste the block below into the ticket description as a fenced code block (language YAML). One
spec block per ticket; for independent changes, use sub-tickets with one spec each. Only
`factory: v1` is required. See [docs/05-spec-and-intake.md](../docs/05-spec-and-intake.md).

YAML tip: write text as a block (`goal: >`, text indented on the next lines). A single-line value
containing `: ` is not valid YAML. Text such as `PR !44`, `*` or `&` inside a block is fine.

## Template

```yaml
factory: v1                 # required: marker and schema version
kind: feature               # optional: feature | bugfix | test | docs | <recipe>; default: the first task type
repos: [<repo-a>]           # optional hint: repositories expected to change; omit to let the agent decide
targets: [<main-target>]    # optional: build/test target; default is the project's main target

goal: >
  What should be true when this is done (1-2 sentences).

context: >
  Background, links, logs, related tickets, relevant docs.

acceptance:                 # recommended: observable behaviour, not tests
  - <criterion 1>
  - <criterion 2>

verify: []                  # optional: test modules or manual steps to focus on
constraints: []             # optional: things not to do
out_of_scope: []            # optional: explicit exclusions
details: {}                 # optional: task-type-specific hints (examples below)
```

## Minimal

```yaml
factory: v1
goal: >
  The export dialog remembers the last chosen folder across restarts.
```

`kind` is optional: without it the run uses the factory's first task type
(`FACTORY_DEFAULT_KIND` in `config/factory.env`). The agent infers up to three acceptance
criteria and lists them in the PR/MR.

## feature

```yaml
factory: v1
kind: feature
repos: [api, web]
goal: >
  Users can filter the order list by status.
acceptance:
  - The list endpoint accepts a status filter and returns only matching orders
  - The order page shows a status filter that updates the list
  - Without a filter the list is unchanged
out_of_scope:
  - Saving filters per user
details:
  api_change: true          # public API changes expected; call them out
```

## bugfix

```yaml
factory: v1
kind: bugfix
goal: >
  The settings service returns the configured value right after startup.
context: >
  Seen on every cold start; a second call a few seconds later is correct.
  Log excerpt: <paste>
details:
  observed: >
    getTimeout() returns 0 on the first call after startup.
  expected: >
    Returns the configured value.
  repro: >
    Start the service, call getTimeout() immediately.
```

## test

```yaml
factory: v1
kind: test
goal: >
  The retry policy is covered for the give-up case.
acceptance:
  - A test shows that the client stops after the maximum number of retries
constraints:
  - No production code changes unless a test exposes a real bug
```

## docs

```yaml
factory: v1
kind: docs
goal: >
  The deployment guide matches the current configuration keys.
context: >
  The guide still names the old key for the cache size.
```

## Recipe type (example: add a configuration property)

```yaml
factory: v1
kind: add-property          # follows the project's own guide for this change
goal: >
  Expose the maximum upload size as a typed configuration property.
acceptance:
  - Clients read the configured value
  - Clients read the default when nothing is configured
details:
  property: { name: maxUploadSizeMb, type: int32, default: 10 }
  source: <config-source>
```
