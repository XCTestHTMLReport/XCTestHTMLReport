# Options in detail

The [README](../README.md) shows the common uses, and `xchtmlreport --help`
lists every option. This page holds the longer notes.

It describes the `main` branch. **Since 4.0** marks what 3.0.0 does not have, and
**since 4.1.0** what 4.0.1 does not have. What is **not released yet** is in neither.
`xchtmlreport --version` says which version you have.

- [Smaller images: `-z`](#smaller-images--z)
- [HEIC images](#heic-images)
- [Deleting leftover files: `-d` (deprecated)](#deleting-leftover-files--d-deprecated)
- [Code coverage](#code-coverage)
- [Progress](#progress)
- [JUnit reports: `-j`](#junit-reports--j)
- [JSON reports: `--json`](#json-reports---json)
- [Choosing the result reader](#choosing-the-result-reader)
- [macOS and Mac Catalyst on one Mac](#macos-and-mac-catalyst-on-one-mac)
- [Exit codes](#exit-codes)

## Smaller images: `-z`

`-z` downsizes image attachments. `--downsize-scale-factor` sets the scale, a
number between 0 and 1; the default is 0.25.

Without `-i`, the report links smaller `.jpeg` copies in the bundle.

**Since 4.1.0:** full-size originals that were exported there before the
run are kept, so an earlier report's images still load. A `.jpeg` already there,
either an original or one converted from .heic, is replaced by the smaller copy,
and an earlier report then shows that one. Adding `-d` deletes the kept
originals, so that report loses its images.

## HEIC images

Most browsers cannot display .heic images.

**Since 4.1.0:** they are converted to full-size JPEG. An image that cannot
be converted is kept as a download, and the run exits 3.

Up to 4.0.1 they are converted only when downsizing with `-z`, and otherwise
left as .heic
([#322](https://github.com/XCTestHTMLReport/XCTestHTMLReport/issues/322)).

## Deleting leftover files: `-d` (deprecated)

`-d` is deprecated and will be removed in a later release.

**Do not use it with 3.0.0.** There it shrinks the bundle by deleting files Xcode
needs, which leaves the `.xcresult` unreadable
([#220](https://github.com/XCTestHTMLReport/XCTestHTMLReport/issues/220)).

**Since 4.0** it deletes only files this tool exported that the report does not
need, so the bundle stays about its original size.

**Since 4.1.0:** the original of a converted .heic image is kept, because
`report.json` names it. With `-z`, originals are deleted even though
`report.json` names them.

## Code coverage

**Not released yet.** If a bundle has code coverage, the summary at the top of the
HTML report has one number for each target: the share of its lines that the tests ran.
Xcode records it when the scheme or the test plan asks for it, or with
`xcodebuild test -enableCodeCoverage YES`. Without it the report does not mention it.

- Test targets come last and are marked. The code of a test runs because it is the
  test, so a high number there says nothing about your app.
- There is no total. The one of Xcode counts the test targets too.
- A target without a line that could run has no number. Xcode 27 lists some Swift
  package products this way.
- Several bundles in one report each have a list of their own, under the name of the
  bundle. To get one number for all of them, merge them first with
  `xcrun xcresulttool merge`, which knows the lines that each of them ran.

The numbers come from Xcode's `xccov`. If it fails, or takes longer than a minute, the
report is written without them and the run [exits 3](#exit-codes). They are not in the
JUnit and JSON files.

## Progress

**Since 4.0.** A large result bundle takes a while, and a silent run is hard to tell from a
hung one. When standard error is a terminal, each phase is reported as it
finishes, with the time it took:

``` bash
$ xchtmlreport TestResults.xcresult
    Exporting 2531 attachments          4.8s
  Reading TestResults.xcresult         18.2s
  Rendering 1284 tests                 12.4s
  Writing report                        0.9s
Wrote /path/to/index.html (412 MB)     36.3s

Report successfully created at /path/to/index.html
```

Those timings also answer "which part is slow?" on your own bundle rather than
in the abstract. Indented lines are nested inside the line below them —
attachment export happens during the read.

The rules are `git`'s. Progress goes to **standard error**, so what the
tool writes to standard output stays the same. It is off when standard error is not a terminal, so scripts and CI
logs are unchanged. `--progress` forces it on anyway, and `--quiet` turns it
off.

## JUnit reports: `-j`

`-j` also writes `report.junit`, next to `index.html`.

**Since 4.1.0:** the report has one `<testsuite>` per test target in each
run, named `<target> - <device> - <OS version>`, or just `<target>` with `-e`.

**Since 4.1.0:** if one device was tested as both arm64 and x86_64, its name
includes the architecture, as in `<target> - My Mac (arm64) - 27.3`. This is so
in the HTML and JSON reports too. Other devices keep their plain name.

**Since 4.1.0:** if one Mac was tested as both macOS and Mac Catalyst, the
name of the second is `My Mac (Mac Catalyst)`, but only if both ran with the same
architecture and it is certain what each run on that Mac with that architecture was.
See [macOS and Mac Catalyst on one Mac](#macos-and-mac-catalyst-on-one-mac).

**Since 4.1.0:** the `<skipped>` of a test that was skipped or cancelled has the
reason as its `message`, in the words of the HTML report:

``` xml
<skipped message='Test skipped - The server is not reachable'/>
```

- Without a reason it is `<skipped/>`, as before.
- If the arguments, attempts or test plan configurations of a test have different
  reasons, `message` has all of them, one per line, each one once. Those without a
  reason are left out. The order is that of the HTML report.
- Each device has a `<testcase>` of its own, with the reasons given there. With the
  legacy reader, so has each configuration and each run in a merged bundle.
- Only a test that counts as skipped has a `<skipped>`. In a test that failed, the
  reason of a cancelled argument is still one of the `<failure>` elements, and if only
  some attempts were skipped, theirs is still in `<system-err>`.
- A character that XML does not allow is replaced by `U+FFFD`.
- With the modern reader and Xcode 26.6, only the first line of a reason is written.

## JSON reports: `--json`

`--json` also writes `report.json`, next to `index.html`.

``` bash
$ xchtmlreport --json TestResults.xcresult

Report successfully created at /path/to/index.html

JSON report successfully created at /path/to/report.json
```

**Since 4.0**, `report.json` is our own documented, versioned schema —
[json-schema.md](json-schema.md) is the contract. The *schema* is
identical whichever result reader produced it: the same keys at every level and
the same `schemaVersion`. The legacy reader's output can be deeper, because it
has the extra wrapper groups described below. A few *values* legitimately differ between readers — the
three differences listed under "Choosing the result reader" below,
`testCase.arguments`, which only the modern reader can populate, and
differences in measured durations, also described there — and the contract
documents each one.
Earlier versions, 3.0.0 included, write
`xcresulttool`'s legacy invocation record as XCResultKit decodes it: an array
with one entry per bundle, `null` for a bundle it could not read, otherwise an
object with the keys `actions` (an array), `issues`, `metrics` and
`metadataRef`, in no fixed order. Only `metadataRef.referencedObject.json`
still holds `xcresulttool`'s own `_type`/`_value` JSON, base64-encoded. That
record is Apple's internal shape and disappears together with the legacy
commands, so 4.0 replaces it once, deliberately. The change is visible at a
glance — 3.0.0:

``` json
[{"metadataRef":{"referencedObject":{"json":"eyJzY2hlbWVJZGVudGlmaWVy..."},"targetType":{"name":"ActionsInvocationMetadata"},"id":"0~..."},"metrics":{...},"issues":{...},"actions":[...]}]
```

since 4.0:

``` json
{
  "runs" : [ ... ],
  "schemaVersion" : "2.0.0"
}
```

4.0.0 and 4.0.1 write `"schemaVersion" : "1.0.0"`. **Since 4.1.0** it is 2.0.0; see
[what changed](json-schema.md#changes-since-100).

Consumers should read `schemaVersion` first and follow the version policy in
the contract document.

## Choosing the result reader

**Since 4.0.** `xcresulttool`'s legacy API — the way every version before 4.0 read result
bundles — is deprecated and will be removed from Xcode. `xchtmlreport` now
has two readers and picks one per run:

``` bash
$ xchtmlreport --result-reader auto TestResults.xcresult    # the default
```

- `auto` prefers `legacy` while the toolchain still offers the legacy
  commands, and falls back to `modern` once they are gone (or when the probe
  cannot tell).
- `modern` forces the new-format reader on any toolchain.
- `legacy` forces the legacy reader; if the toolchain no longer provides the
  legacy commands this is an error, never a silent substitution.

The `XCHR_RESULT_READER` environment variable sets the default when the flag
is absent — useful for forcing a whole CI job onto one reader.

Reports from the two readers are held byte-identical by a differential test
suite, up to a short declared list of differences the new format cannot
avoid:

- **Attachment display names.** The new format does not expose the
  user-supplied `XCTAttachment` name, so the modern reader labels
  attachments by their type (`Screenshot`, `Video`, `File`).
- **Failure title prefixes.** Legacy renders
  `Assertion Failure at File.swift:12:message`; modern renders
  `File.swift:12: message` — the new format pre-joins the string and drops
  the issue type. A failure recorded without a file, such as a crash, has no
  location on either: `Assertion Failure: message` and `message`.
- **Wrapper groups.** Legacy nests two extra levels
  (`All tests` / `Selected tests`, then `<target>.xctest`) that the new
  format does not have. The HTML report draws neither, on either reader; they
  appear in `--json` output only.

**Since 4.1.0** these are fixed, but 4.0.0 and 4.0.1 have them:

- With several devices in a bundle, the modern reader lists the same tests under
  every device, also those that ran only on another one, and exits 0.
- For a test with arguments, the modern reader shows the average duration of its
  runs, not the total.
- For a test with arguments, the modern reader takes the result `xcresulttool`
  gives the test. With Xcode 27.1 a test that a retry rescued is shown as failed.
  With Xcode 27.3 a test can be shown as passed although an argument failed every
  attempt.
- The modern reader shows `(0.00s)` as the duration of every suite.
- The legacy reader can name the folder the report was made in as the location of
  a failure without a file.
- The HTML report still draws the wrapper groups.

One difference is not cosmetic. In a bundle merged from runs of different test
plans, `xcresulttool` lists the tests of only one plan, so the modern reader
cannot show the others. The run then exits 3 and says how many tests are missing
(**since 4.1.0**; 4.0.1 exits 0). The legacy reader shows them all.

With several test plan configurations, the modern reader shows each test once,
with what it did in all of them, and the legacy reader once for each
configuration. So the number of tests differs, but not the number of executions
(**since 4.1.0**; 4.0.1 leaves out steps and attachments of runs that
passed, and does not count or list all runs).

Measured durations can differ too: usually by no more than about a millisecond
per run of a test, but by more for some runs, such as one that crashed, which the
legacy reader times much shorter or as 0, or for one Mac tested as both arm64 and
x86_64, where the modern reader reports an average
([#567](https://github.com/XCTestHTMLReport/XCTestHTMLReport/issues/567)). In
4.0.1 it also does so for several test plan configurations. The duration of a suite
can differ by more: the modern reader adds up its tests, and the legacy reader shows
the value Xcode stored, which is not always that sum.

`--json` output additionally carries `testCase.arguments` (Swift Testing
`@Test(arguments:)` values), which only the modern reader can populate — the
legacy format has no counterpart, so it is always `[]` there. See the
[schema contract](json-schema.md) for how consumers should compare
reports across readers.

## macOS and Mac Catalyst on one Mac

Xcode has no field that tells a run as Mac Catalyst from one as macOS on the same
Mac. Only the log says so, and only for a test target without a host app (Xcode
27.1 and 27.3). A run with only targets that have a host app, or only UI tests, is
never told apart. Nor is one whose log does not have the launch of its tests.

**Since 4.1.0:** what the report shows if the same tests ran as both:

| | One bundle | A bundle for each run, all passed to one `xchtmlreport` |
| --- | --- | --- |
| Target without a host app, `legacy` reader | Two devices, one named `My Mac (Mac Catalyst)` | The same |
| Target without a host app, `modern` reader | One device. The results look like attempts of the same tests, so the run exits 3 and says so | Two devices, one named `My Mac (Mac Catalyst)` |
| Target with a host app, `legacy` reader | Two devices with the same name | The same |
| Target with a host app, `modern` reader | **One device, exit 0. The results look like attempts of the same tests** | Two devices with the same name |

A run with targets of both kinds is named by the ones without a host app.

The table is for two runs with the same architecture. If they differ, as in `arm64`
for macOS and `arm64e` for Mac Catalyst, the report shows `My Mac (arm64)` and
`My Mac (arm64e)`, and does not say which was Mac Catalyst. That is so with both
readers, and the `modern` one then exits 0 for one bundle too.

If it is not certain of every run on the Mac with that architecture what it was, no
name says "Mac Catalyst", because a plain `My Mac` beside it would look like macOS. So
`My Mac` twice can be macOS, Mac Catalyst or one of each.

The modern reader also exits 0 on a bundle in which the same Mac was tested as
x86_64 too, although two of the results are under one device.

So with a host app, or to be sure, write each run to a bundle of its own, with a
`-resultBundlePath` that says which it is, and make a report of each, with its own
`-o` directory. Up to 4.0.1 no name says "Mac Catalyst", and the modern reader
exits 0 in all of these cases.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | No faults detected |
| 1 | The report could not be written |
| 3 | Report was generated but is **degraded** — some of the result bundle could not be fully processed |
| 64 | Invalid arguments |

Starting in 3.0, `xchtmlreport` exits non-zero when it detects that part of a
result bundle could not be turned into a report. Earlier versions exited 0 and
printed a success message even when parts of the report were missing, so pipelines
had no way to detect an incomplete report.

What counts as detected has grown. 3.0.0 reports a bundle it cannot read at all,
an attachment with nothing behind it, and a failed attachment or log export.
**Since 4.0** more counts, including a run that stopped early: a host app that
crashes at launch gives a bundle that 3.0.0 renders and exits 0 on, and that
4.0.0 and later exit 3 on. **Since 4.1.0** a test status the tool does not know also
gives exit 3: the report shows such a test, but does not count it as a failure.
**Not released yet:** [code coverage](#code-coverage) that could not be read does so too.

Exit 0 means no faults were *detected*. Versions up to 4.0.1 can also exit 0 when
data in a bundle could not be decoded and is missing from the report, such as a run, a
test, a failure or an attachment, or when an attachment lost its bytes. 4.1.0 exits 3
then. Only the legacy reader notices an attachment that lost a part of its bytes. Data
the bundle does not hold at all cannot always be told from data that never existed, so
exit 0 is not a guarantee.

Exit 1 covers failures to write the output. In 3.0.0 that includes `-o` pointing
at a directory that does not exist. **Since 4.0** a missing `-o` directory is not one
of them: it is created for you, intermediate components included, before any parsing
or rendering starts. A directory that cannot be created — no write permission on
the parent, or a file in the way — is an argument error (64), reported up front and
naming the path.

The report is still written when faults occur. To restore the pre-3.0 behaviour and
always exit 0 on faults, pass `--lenient`. `--lenient` does not affect exit 1 or 64.
