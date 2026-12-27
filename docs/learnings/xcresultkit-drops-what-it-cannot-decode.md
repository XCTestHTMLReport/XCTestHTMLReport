# XCResultKit drops what it cannot decode

An array entry that lacks a field XCResultKit requires, or has a type it does
not expect, is left out of the array. An optional field it cannot decode is
`nil`. The message about it is inside `#if DEBUG`, so a release build says
nothing, and a report without a test, or without a whole run, exited 0 (#569).
A number is worse: any text becomes one, so a damaged duration reads as 0. A
repetition mode it does not know is `nil`, and it does not look at the type of a
single object, such as a skip notice.

`LegacyLosses.swift` compares the stored JSON with what XCResultKit keeps, for
the data the report uses. **When the legacy reader starts to use another field,
add it there.** Do not flag every failure: healthy bundles have some.
`TestTag.anchors` and `TestValue.children` never decode, and the row of a crash
is an `ActionTestSummary` inside its group, which XCResultKit does not read.

**To damage one field of a real bundle:** the files in `Data` are
zstd-compressed text with length-prefixed names, such as `K5:title`. Decompress
one, change a letter of the name without changing its length, and compress it
again under the same file name. `xcresulttool` does not check the hash in it,
and passes the unknown name through.
