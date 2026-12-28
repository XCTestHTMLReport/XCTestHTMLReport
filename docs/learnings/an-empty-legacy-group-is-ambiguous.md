# An empty legacy group means one of five things

The legacy format has groups with nothing in them, and the report counts a
childless group as a passed test. Such a group can be:

- **A placeholder.** Xcode writes "All tests" or "Selected tests", with the
  bundle and its classes inside, for the XCTest half of every target, also when
  a filter left no test there or the target has only Swift Testing suites
  (#572).
- **A Swift Testing suite in which no test ran.** It declares none, a filter
  left none, a trait did not run them, or a repetition had none left (#629).
- **A target that could not run.** After a crash, an early exit or a cancelled
  run the same empty groups are there, and the target also has
  `failureSummaries` and usually a `System Failures` group.
- **A class whose `setUp` raised an exception.** XCTest runs none of its tests,
  and Xcode stores no failure: the action succeeds, `failureSummaries` is empty
  and there is no `System Failures` group. The modern format has no trace of it.
- **Something XCResultKit could not decode.** It drops entries of a type it does
  not know, or without a required field, and says nothing. The row in
  `System Failures` is always lost that way.

Only the stored JSON tells the last one from the first, so `LegacyPlaceholders`
works on that, before XCResultKit reads it. **Do not decide that a target ran
nothing from XCResultKit's objects.**

What tells a class that raised from a placeholder is the level around it. In
129 bundles from Xcode 27.1, retries, crashes and two configurations among
them, an empty class under "All tests" had always raised, unless its target had
failed. One whose tests were filtered out was under "Selected tests". So empty
classes are only taken out there. **It is a limit that a class that raised is
lost there too**: with a filter on its target, or when Xcode launched the target
again after a crash, nothing stored tells the two apart.

Swift Testing suites are beside that level, never in it, so an empty group there
is a suite and is taken out. A trait that throws does not leave an empty suite
as the only trace: Xcode 27.1 cannot record an issue for a suite, so the test
process crashes, and the target has a failure. **It is a limit that a trait can
drop tests without one**: if `provideScope` does not call its function, or calls
`Test.cancel()`, the empty suite looks like one that declares nothing. The
modern format has no trace of it.

With parallel testing there is no such level. A class sits right under its
target, raised or filtered out, and an empty suite looks just like it. **There
the action's log tells them apart** (#631). The section of each class has a
`testsPassedString`: "0 tests total, 0 passed" if nothing ran, and "0 tests
total, 0 passed, 1 uncaught exception" if its `setUp` raised. Two traps:

- The printed output in the log is no substitute. It never has the closing
  lines of the last suite of each test process, so "Executed 0 tests, with 0
  failures" is missing for whichever class happened to run last.
- A class whose `setUp` crashed or exited has the bare count too. Only the
  target's `failureSummaries` tell, so look at those first.

Without a readable log both stay in the report.

**Do not take a nested group for a suite.** A class can nest its own tests by
overriding `defaultTestSuite`, and its `setUp` can raise too. What tells them
apart is the identifier: a nested suite's is "Outer/Inner", while an XCTest
suite's is its bare name, whatever it is in.

The action's `testsCount` does not help: it is 0 for the whole run when one
target crashed at launch or the run was cancelled.
