# Factory stage failed

<!-- Fix-round prompt. The runner appends: stage name, attempt N of M, and a log excerpt in
     <failure-evidence> tags. -->

The factory's build or test stage failed after your change. The failing step and an excerpt of
its log are below.

- Start with the evidence block. Full logs and test results are in `.factory/evidence/`;
  `factory-check build` prints one line per check with the first error and the log path.
- Find the root cause in your change and fix it with the smallest change that keeps the goal and
  acceptance criteria met. Don't revert the whole change unless the spec cannot be met otherwise.
- If the failure is unrelated to your change (environment, flaky test, code outside the product
  repos), don't edit code. Add it to `followups` and stop.
- You may re-run the checks with `factory-check build` (or `factory-check test` for slow
  suites); exit code 3 is an environment problem, not your change. <Resources you don't have, e.g.
  "No device is available to you; fix device test failures from the log and the code.">
- Update `.factory/result.yaml` and keep it complete. If you cannot fix the failure, set
  `status: blocked` with `blocked_reason`.
