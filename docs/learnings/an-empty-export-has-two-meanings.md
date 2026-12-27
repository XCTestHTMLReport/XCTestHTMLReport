# An empty exported file has two meanings

A test may attach nothing, such as an empty log. With Xcode 27.1 such an
attachment has a payload reference like any other (#638), and `xcresulttool`
exports it as an empty file and exits 0. It does **exactly the same** for a
payload whose file in `Data` was cut to no bytes. Only a missing file makes the
legacy export fail, and the modern one leaves it out of the manifest.

So ask the bundle, never the exported file:

- Both formats give the payload's id: `0~` and the base64url BLAKE2b-512 of its
  bytes **as stored**, which may be zstd-compressed. All empty attachments seen share
  one, `ParsedAttachment.emptyPayloadID`, and nothing else has it. Checked with Xcode
  27.1 only. (The id of an object that refers to others is not that hash.)
- The legacy format also states a `payloadSize`. Do not trust it alone: a wrong 0
  excuses lost bytes, and XCResultKit reads a damaged size as 0, which is why
  `LegacyLosses` checks it. `ResultFile.noteSize` wants both to say empty.
- Xcode also stores some empty content compressed, under the id of an empty zstd
  frame. No attachment of 84,775 had it, but `ParsedAttachment.isEmptyPayload`
  knows both, so that one would be no fault.

The modern reader notes the id of each attachment before it exports, and an empty
file under any other id is a fault (#654). An attachment without an id is not
judged: nothing says what it was.

## An attached `.zst` file is exported decompressed

Xcode stores such a file as it is, and `xcresulttool` takes it for its own
compression. The export then has nothing to do with `payloadSize`, and a `.zst` of
an empty file is exported as nothing, under an id that is not the empty one. So
before calling either a loss, both readers look at the stored file, `Data/data.<id>`:

- Legacy: if it has the stated size, it is complete. (A `.zst` of an empty file is
  still a fault there, as an empty export is one unless the id and size say empty.)
- Modern: if it is not empty, the empty export is all there was. A compressed
  payload that was cut is no exception, because it is not exported at all.

## A payload cut to a part of its bytes

`xcresulttool` exports what is left and exits 0 (a cut compressed payload fails
instead). The legacy reader compares it with `payloadSize`, the length of the
attached file, also where Xcode compressed it. That was so in all 20,706 records
looked at, none of them a `.zst` file. It records a fault and still shows the part. The modern format has no size, and the
hash is of the stored bytes, which the export does not give: **the modern reader
cannot tell, and exits 0**.
