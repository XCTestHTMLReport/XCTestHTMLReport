# Test identifiers leave out the target

A `nodeIdentifier` is `Suite/test()`. It does not name the target, so the same
test in two targets has the same one, and `xcresulttool` refuses it:

    Found multiple entries for test identifier: S/t(). Please use identifier URL to disambiguate.

The `nodeIdentifierURL` beside it (`test://com.apple.xcode/Project/Target/S/t()`)
does name the target, and `--test-id` takes it, for the same time per call. But
only from Xcode 16.3 on, according to its release notes. So the modern reader asks
by URL only where an identifier is shared (#591).

When you key anything by test, key it by target as well.
