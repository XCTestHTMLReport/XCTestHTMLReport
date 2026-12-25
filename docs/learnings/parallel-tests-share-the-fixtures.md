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
when it needs to choose the place. Both leave out what this tool wrote.

Reading in place is not free of writes either. A test run leaves no
`database.sqlite3`: `xcresulttool` builds it inside the bundle on the first
read, and when several processes read a new bundle at once, the losers exit 64
with `"database.sqlite3" couldn't be moved`. `verify_fixtures.sh` hides that by
reading every fixture first. **Look fixtures up through `Bundle.testBundle`**,
which builds a missing database once, under a lock.

**Never assert on a listing of `NSTemporaryDirectory()`** without narrowing it
to what this test made: by process id, or by following the one path the code
under test was handed. Other tests, and other checkouts on the same Mac, are
writing there too.
