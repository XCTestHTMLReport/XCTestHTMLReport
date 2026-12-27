# An empty exported file has two meanings

A test may attach nothing, such as an empty log. With Xcode 27.1 such an
attachment has a payload reference like any other (#638), and `xcresulttool`
exports it as an empty file and exits 0. It does **exactly the same** for a
payload whose file in `Data` was cut to no bytes. Only a missing file makes the
legacy export fail, and the modern one leaves it out of the manifest.

So ask the bundle, never the exported file:

- Both formats give the payload's id: `0~` and the base64url BLAKE2b-512 of its
  bytes **as stored**, which may be zstd-compressed. All empty payloads share one,
  `ParsedAttachment.emptyPayloadID`, and nothing else has it. Checked with Xcode
  27.1 only. (The id of an object that refers to others is not that hash.)
- The legacy format also states a `payloadSize`. Do not trust it alone: a wrong 0
  excuses lost bytes, and XCResultKit reads a damaged size as 0, which is why
  `LegacyLosses` checks it. `ResultFile.noteSize` wants both to say empty.

The modern reader uses that id only to leave an empty image unconverted. It still
links the empty file of a payload that lost its bytes, and exits 0.
