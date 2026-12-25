# Parallel tests share the fixtures and the temporary directory

`swift test --parallel` runs every test in a process of its own, over the one
copy of the `.xcresult` fixtures in the built test bundle. Without `-o` the
tool writes `index.html` beside the bundle, and `-z` replaces the exported
images inside it. So `CliTests.testAttachmentsExist` parsed another test's
report, or looked for a screenshot another test had just deleted (#580). It
only ever failed in parallel.

Copying the fixture is not enough by itself. Tests that render a fixture in
place rewrite the log inside it, and `copyItem` over a bundle fails when a file
vanishes under it: 170 of 2,761 copies in a 20-second loop against a constant
rewriter.

**A test whose run writes takes `scratchFixture(_:)`**, or `copyFixture(at:to:)`
when it needs to choose the place. Both copy only what Xcode wrote.

**Never assert on a listing of `NSTemporaryDirectory()`** without narrowing it
to what this test made: by process id, or by following the one path the code
under test was handed. Other tests, and other checkouts on the same Mac, are
writing there too.
