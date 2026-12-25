# Test identifiers leave out the target

A `nodeIdentifier` is `Suite/test()`. It does not name the target, so the same
test in two targets has the same one, and `xcresulttool` refuses it:

    Found multiple entries for test identifier: S/t(). Please use identifier URL to disambiguate.

The `nodeIdentifierURL` beside it (`test://com.apple.xcode/Project/Target/S/t()`)
does name the target, and `--test-id` takes it, for the same time per call. But
only from Xcode 16.3 on, according to its release notes. So the modern reader asks
by URL only where an identifier is shared (#591), or where the tool has refused
the identifier.

It can be refused though the tests document has only one such test. In a bundle
merged from runs of different test plans, that document lists the first plan
only, while identifiers are looked up in all of them (#609). `get test-results
summary` counts the tests of every plan, which is how the reader notices.

When you key anything by test, key it by target as well.
