# Xcode does not export the attachments of an expected failure

`xcresulttool export attachments` leaves out what was attached to an `XCTIssue`
that `XCTExpectFailure` expected, with Xcode 27.1 and any of its options. The
activities still list it, with an id and a name (#614). A UI test hits this
without attaching anything itself: XCTest adds a hierarchy and a snapshot to a
failed query.

It exports everything else: an attachment a test adds itself, also inside
`XCTExpectFailure`, that of a failure the expectation did not match, and all
Swift Testing attachments, also inside `withKnownIssue`.

**The export is as silent about a payload that is missing from the bundle**: it
exits 0 and the manifest does not have it. So an attachment that is not in the
manifest is only excused if its row is that of an expected failure, which
`ModernResultReader.removingLeftOutAttachments` decides. Otherwise it is a fault
and the tool exits 3.

The legacy reader shows neither the expected failure nor its attachments.
