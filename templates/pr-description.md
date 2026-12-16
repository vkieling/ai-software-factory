<!-- PR/MR description template. Delivery fills it from the result file, the spec snapshot and
     the run record; nothing here is written by hand. Omit "Inferred acceptance criteria" when
     empty; put "BLOCKED: <reason>" first for a blocked result. See docs/09-delivery-and-rework.md
     Rendered by render_description in runner/deliver.sh; section keys in its SECTIONS setting:
     summary changes inferred verification review assumptions howto contact adr followups details.
     Empty optional sections are left out. -->

## Summary

<result.summary>

## Changes in this repo

- `<path/to/file>`
- `<path/to/other>`

Part of a change set: <repo-a> <link>, <repo-b> <link>. Merge order: <repo-a> first.

## Inferred acceptance criteria

The ticket had no (or incomplete) acceptance criteria; please check this reading of the ticket:

- <result.acceptance_inferred[]>

## Verification

Factory pipeline:
- build: passed (<duration>)
- unit tests: passed
- <device/e2e tests>: passed

Agent:
- `<command>`: passed <note>

## AI review

AI review: <n> blocking, <n> medium, <n> low, after <n> fix rounds. Criteria: <n> met.
- medium: <finding> (`<file>:<line>`)

## Assumptions

- <result.assumptions[]>

## How to test

- <spec.verify[] or task-type default manual steps>

## Contact person

<who launched the run / ticket owner>

## ADR

- <links to decision records the change relies on, or "n/a">

## Follow-ups

- <result.followups[]>

<details><summary>Run details</summary>

Run: <run URL> · Spec hash: <sha256 prefix> · Kind: <kind> (<from spec | chosen by the agent>)
Duration: <min> · Model cost: <estimate> · Contract files: <list or none>

</details>
