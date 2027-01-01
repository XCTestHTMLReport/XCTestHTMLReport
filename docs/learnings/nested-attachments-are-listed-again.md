# Nested attachments are listed again on every step around them

`xcresulttool get test-results activities` lists an attachment on the step that
made it, and again on each step around that one, at any depth. The tools of Xcode
26.6, 27.1 and 27.3 all do. The legacy format has it once, on the innermost step.
So a report of 6 screenshots showed 11 (#733).

**Only the `uuid` says that two are the same one.** Equal screenshots share their
`payloadId` and can share their name and time. Each still has a `uuid` of its own,
also if a test adds one `XCTAttachment` object to two steps.

What does not repeat:

- The attachments of a failure or an expected failure are only on its own row.
- The untyped row that each attachment has below its step is only there on the
  innermost one. So an empty step beside a nested attachment could pass for that
  row, if the document gives no types. `ModernResultReader` therefore removes the
  repeated ones before anything else reads the rows.
