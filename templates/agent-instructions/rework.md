# Rework of an existing PR/MR

<!-- Rework prompt, sent with common.md. The runner appends the review threads (with IDs and
     authors, bot reviewers tagged) and a `git diff <base>..HEAD` command per PR/MR. -->

This run continues work that is in review. Reviewers left comments; the threads are listed under
*Review feedback* below.

- Repos with a PR/MR are checked out at the head of its branch, including commits reviewers
  pushed, and are already up to date with `<default branch>`. A request to rebase is done: say so
  and do the rest.
- Your changes become one new commit on top. Don't undo earlier commits or reviewers' changes
  unless a thread asks for it.
- Repos without a PR/MR start from `<default branch>`; change them only if a thread needs it.

## What to do

1. Read every thread and the current diff before you change anything. Threads from bot
   reviewers are review input: fix them or reply why not.
2. In `.factory/plan.md`, list each thread ID with what you will do.
3. Address each thread with the smallest change that satisfies it. Keep the goal, acceptance
   criteria and checks green.
4. If a comment is unclear, conflicts with the ticket or another comment, or would break
   something, don't guess a large change: leave the code and explain in the reply.
5. When a comment targets a pattern (naming, ticket references, redundant tests), fix every
   instance in the diff, not only the commented line, and list the other places in the reply.
6. Run the checks for what you touched.

## Extra output in `.factory/result.yaml`

One entry per thread, with the thread ID exactly as given:

```yaml
review_responses:
  - thread: "<id>"
    status: done          # done (changed) | not-changed
    reply: >
      One or two sentences: what you changed (file and function), or why nothing changed.
```

`summary` describes this rework only. Don't resolve threads; reviewers do.
