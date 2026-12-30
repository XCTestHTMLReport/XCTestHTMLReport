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

The legacy reader shows only the reason of an expected failure, not its
attachments.

## The description it adds to an issue is, under another id

The activities also list a `Complete Issue Description.txt` for any issue with a
detailed description, such as an uncaught `NSException`, or with a message of
more than 256 characters, in XCTest and Swift Testing (#633). Most are runtime
warnings, also in tests that pass. Xcode 27.1 makes it up: the database in the
bundle has no such attachment.

It is exported, but both the listed id and that of the exported file are new in
each call, so **the listed id is never in the manifest** and nothing names the
issue a file is of. An entry that says `isAssociatedWithFailure` may be a warning.

**The order only tells the run** (#656). The runs are as the activities list them,
and there is no text for an expected failure. Inside a run the texts are in the
order in which the failures were *recorded*, but the activities are in that of
their times. If threads or tasks record at once, the two differ, by 1 ms where we
saw it, and pairing them by order put texts under the wrong failures. So
`ModernResultReader.addingIssueDescriptions` only shows a text that is
certain without the order: see `pairing` there. The legacy format has the text in the
failure itself, as `detailedDescription`, so it can check the modern reader.

**A missing `payloadId` does not tell it apart.** A recorded screenshot whose
payload was not stored has none either, and is a fault. But that has a
`timestamp`, and the description has not. The name proves nothing by itself: a
test can attach a file called the same, which is exported.
