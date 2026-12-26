# An empty legacy group means one of three things

The legacy format has groups with nothing in them, and the report counts a
childless group as a passed test. Such a group can be:

- **A placeholder.** Xcode writes "All tests" or "Selected tests", with the
  bundle and its classes inside, for the XCTest half of every target, also when
  a filter left no test there or the target has only Swift Testing suites
  (#572).
- **A target that could not run.** After a crash, an early exit or a cancelled
  run the same empty groups are there, and the target also has
  `failureSummaries` and usually a `System Failures` group.
- **Something XCResultKit could not decode.** It drops entries of a type it does
  not know, or without a required field, and says nothing. The row in
  `System Failures` is always lost that way.

Only the stored JSON tells the last one from the first, so `LegacyPlaceholders`
works on that, before XCResultKit reads it. **Do not decide that a target ran
nothing from XCResultKit's objects.**

The action's `testsCount` does not help: it is 0 for the whole run when one
target crashed at launch or the run was cancelled.
