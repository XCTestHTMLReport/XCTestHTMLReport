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

## Nor the description it adds to an issue

The activities also list a `Complete Issue Description.txt` for any issue with a
detailed description, such as an uncaught `NSException`, or with a message of
more than 256 characters, in XCTest and Swift Testing (#633). Most are runtime
warnings, also in tests that pass. Xcode 27.1 makes it up: the database in the
bundle has no such attachment, and it is never exported. No text the report used
to show is lost, since the message is complete in its row.

**A missing `payloadId` does not tell it apart.** A recorded screenshot whose
payload was not stored has none either, and is a fault. But that has a
`timestamp`, and the description has not. The name proves nothing by itself: a
test can attach a file called the same, which is exported.
