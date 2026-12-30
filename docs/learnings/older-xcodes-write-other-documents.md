# Test an older Xcode with its own output

Changing the output of a newer Xcode to look older did not show what the
`xcresulttool` of 26.6 (17F113) writes, and failure lines were in the wrong run
(#644). Found with 97 bundles that 26.6 made and read.

**The Xcode that reads the bundle decides what the modern documents look like**, not
the one that made it. 26.6 reads a bundle of 27.1 in the same way, and 27.1 reads
one of 26.6 like its own. In the legacy format, some things follow the Xcode that
[wrote the bundle](legacy-run-log-follows-the-writing-xcode.md). With 26.6:

- **The name of a warning opens with its location**, `F.swift:12: Issue
  recorded: soft`. Its row in the activities does not. Compared as they are, no
  run with a warning fits its result.
- **A Swift Testing known issue without a reason has a row, `Expected failure`,
  but no message.** So a run can have more such rows than known issues.
- **There is less to go by**: no schema 0.2.0, so no `sourceLocation`, and no
  `nodeIdentifierURL` on `Arguments` and `Repetition` nodes.

**The Xcode that ran the tests decides what is repeated.** With 26.6:

- **`-retry-tests-on-failure` repeats all Swift Testing tests of a target** as
  soon as one of them fails or warns, those that passed too. An XCTest is
  repeated only for its own failure. So a repeated pass of a Swift Testing test is
  no sign of a relaunch, but only the action log can say so: see
  [repetitions](repetitions-are-not-always-in-order.md).
- **With `-test-repetition-relaunch-enabled YES`, only the first attempt of each
  launch is in the bundle.**

`Tests/XCTestHTMLReportTests/Resources/xcode-26.6-documents.json` has some of
these documents.
