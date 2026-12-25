# The pinned schema writes a known issue as a `Failure Message`

`XCTExpectFailure` and `withKnownIssue` leave a node in
`get test-results tests`. From schema 0.2.0 on its type is `Expected Failure`.
Under the pinned `--schema-version 0.1.0` it is a `Failure Message`, the same as
a real failure's (Xcode 27.1, #598). `xcresulttool` without the pin shows a
document this tool never sees, so **pass the pinned version when you inspect a
bundle by hand**.

What still tells them apart under 0.1.0, in a test that also really failed:

- **No `sourceLocation`.** From Xcode 27.1 on an assertion's message has one.
  Its absence proves nothing: a crash and a skip reason have none either.
- **Its own row in the activities**, not flagged as a failure. The row's title
  is the reason and equals the message. Without a reason the title is
  `Expected failure`, while the message is the assertion's own text with its
  file and line in front, so such rows can only be counted. Before Xcode 27.1
  a real failure's message looks the same, and counting proves nothing in a
  merged bundle, where the activities can be another run's. A warning's row
  looks the same but has no message.
- **Its place:** after the real failures of the same run.

`ModernResultReader.markingKnownIssues` needs the row as well as the missing
location, and keeps a message as a failure where they leave a doubt. The legacy
format lists known issues apart, in `expectedFailures`.
