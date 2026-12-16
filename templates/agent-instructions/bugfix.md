# Task type: bugfix

<!-- Example task-type file. Added after common.md when kind is bugfix. Keep it 10-25 lines and
     don't restate common rules. -->

Fix the reported defect and prove it with a regression test.

1. Locate the code path from the symptom (`details.observed`, logs in `context`). Read the code
   and its tests before changing anything.
2. Write one regression test that reproduces the reported behaviour, next to the existing tests
   for that code.
3. Fix the root cause, not the symptom. Keep the change minimal; don't refactor unrelated code.
4. The test must fail without the fix (reason about it if you cannot run it) and pass with it.
   Say which in `verification`.
5. Check callers and similar code paths for the same defect. Fix them if they are clearly the
   same bug; otherwise list them in `followups`.
