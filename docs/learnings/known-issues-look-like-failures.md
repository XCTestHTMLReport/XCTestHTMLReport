# The pinned schema writes a known issue as a `Failure Message`

`XCTExpectFailure` and `withKnownIssue` leave a node in
`get test-results tests`. From schema 0.2.0 on its type is `Expected Failure`.
Under the pinned `--schema-version 0.1.0` it is a `Failure Message`, the same as
a real failure's (#598). `xcresulttool` without the pin shows a document the
reader does not parse, so **pass the pinned version when you inspect a bundle by
hand**.

**Do not work it out from the 0.1.0 documents.** A known issue's message has no
location, but neither has that of a crash, a skip or an `XCTIssue` recorded
without one. Its row in the activities can be missing, can have the text of a
real failure, or can be another run's. Rules built on these left known issues as
failures in real bundles and hid a real failure in a crafted one.

`ModernResultReader.markingKnownIssues(in:)` asks for the tests document once
more, under 0.2.0, and takes only the type of these messages. In 24 bundles from
Xcode 27.1 the two documents differed in nothing else.

| Xcode | `xcresulttool version` says | Has 0.2.0 |
| --- | --- | --- |
| 26.6 | schema version 0.1.0 | no |
| 27.1 | schema version 0.4.0 | yes |

A tool without it answers `Unknown schema version provided` within 20 ms, and
every message then stays a failure in `--json` and JUnit. The legacy format lists known issues apart,
in `expectedFailures`.

## Read the reason from the row, not from the message

The reason is the title of the issue's row in the activities and the text of its
message (#695). The tool of Xcode 26.6 **cuts the message off at the first line
feed**, and has no message at all for an issue without a reason, also for
bundles that Xcode 27.1 wrote. The row is whole with both.

Without a reason the row is called `Expected failure`, and the message, if there is
one, is the issue's own text after its location. That is no reason. **Nor is a
message without a location always one**: XCTest records issues that have none, and
a `SourceLocation` can name a file without an extension. Only a row with the text
says that it is a reason.

So with 26.6 a message that has no row is of a real failure, never of a known
issue. A crafted document in which it is not tests something no tool writes.

**The title proves nothing**: a step can have the same one (#574), and a warning
has the same kind of row. What tells the row of an issue from a step is its
untimed child, the frame. `ModernResultReader.knownIssueRows` decides.

## A skip and an empty text look like failures too

The reason of an `XCTSkip` or `Test.cancel` after a failure is a `Failure Message` as
well (#718). Schema 0.2.0 calls it `Skip Message`, and legacy has it in
`skipNoticeSummary`. With 26.6 only its text tells it from a crash: neither has a row
in the activities.

A failure recorded with an empty text has a blank row. Its message is only the place,
in `sourceLocation` with 27.1 and as the text `F.swift:7: ` with 26.6, and is missing
without a place. A real text such as `localhost:8080:` has a row of its own, so go by
the row and not by the look of the text.
