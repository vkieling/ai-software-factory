# <Project> factory workspace

<!-- Workspace rules file. Placed at the workspace root by the runner. Describes the repos and
     cross-repo rules once; the session prompt carries the factory workflow. -->

This directory is a factory workspace. It contains the <project> repositories; the task message
lists where each one is.

| Repo | Owns |
|---|---|
| `<repo-a>/` | <e.g. public interfaces and schemas (contracts)> |
| `<repo-b>/` | <e.g. backend implementation> |
| `<repo-c>/` | <e.g. service and client SDK> |

Flow: <client> → <SDK> → <service> → <backend>.

Each repo has its own README and docs and may have an `AGENTS.md`. Read the repo's `AGENTS.md`
before changing the repo: it holds the coding standards. It is written for people working with
an assistant: in a factory run, ignore its instructions to ask questions, to run <device/app>
yourself, or to commit.

## Cross-repo rules

- Contract changes start in `<repo-a>/`, then the consumers are updated in the same change set.
- Frozen/published files (`<frozen paths>`) are never edited by hand. Prefer an additive change;
  otherwise record it as a contract change in the result file.
- <Recurring change>: follow `<path to the project's guide>`.
- <Known test-environment limits, e.g. "the emulator uses the mock backend">.

## Factory rules

The task message gives the limits (no commits, edit scope, credentials). Never print or write
tokens or credentials.
