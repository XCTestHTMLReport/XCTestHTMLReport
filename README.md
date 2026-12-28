[![GitHub Workflow Status](https://img.shields.io/github/actions/workflow/status/XCTestHTMLReport/XCTestHTMLReport/ci.yml?style=flat&logo=github)](https://github.com/XCTestHTMLReport/XCTestHTMLReport/actions/workflows/ci.yml)
[![Codecov](https://img.shields.io/codecov/c/github/XCTestHTMLReport/XCTestHTMLReport?style=flat&logo=codecov)](https://codecov.io/github/XCTestHTMLReport/XCTestHTMLReport)


[![](https://img.shields.io/endpoint?color=blue&style=flat&url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FXCTestHTMLReport%2FXCTestHTMLReport%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/XCTestHTMLReport/XCTestHTMLReport)
[![](https://img.shields.io/endpoint?color=blue&style=flat&url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FXCTestHTMLReport%2FXCTestHTMLReport%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/XCTestHTMLReport/XCTestHTMLReport)

![XCTestHTMLReport](docs/images/logo.png)

## What is it?

**Read Xcode test results in any browser, without Xcode.**

Xcode saves a test run as an `.xcresult` bundle, which you need Xcode to open.
`xchtmlreport` is a command-line tool that turns that bundle into a web page with
the tests, failures, screenshots, recordings and logs. It can also write JUnit
and JSON files for your CI. You need a Mac with Xcode to make the report, and
only a browser to read it.

Your test results stay on your machine: the tool uploads nothing and needs no
account.

**[▶ Open a live report](https://xctesthtmlreport.github.io/XCTestHTMLReport/report/)** — made from this repository's own sample tests with the newest code on `main`. Version 3.0.0, which [Homebrew may still install](#installation), looks older.

[![A short tour of a report: open a failure, play its screen recording, show only the failed tests, dark mode](https://xctesthtmlreport.github.io/XCTestHTMLReport/media/demo.gif)](https://xctesthtmlreport.github.io/XCTestHTMLReport/)

## Try it

Install it with [Homebrew](https://brew.sh/):

```bash
brew install xctesthtmlreport
```

This may still install 3.0.0; [here is how to get 4.0.1](#installation). The steps
below work with both.

Run your tests and keep the result. Use your own project (or `-workspace`),
scheme and simulator:

```bash
xcodebuild test -project MyApp.xcodeproj -scheme MyApp \
  -destination 'platform=iOS Simulator,name=<a simulator you have>' \
  -resultBundlePath TestResults.xcresult
```

`xcodebuild` stops if `TestResults.xcresult` already exists, so delete the old one
before the next run.

Make the report and open it:

```bash
xchtmlreport -i TestResults.xcresult
open index.html
```

`-i` puts everything, pictures and recordings included, into one `index.html`
that you can send to anyone.

Already ran your tests in Xcode? Their bundles are in
`~/Library/Developer/Xcode/DerivedData/<your project>/Logs/Test/`. Add `-o .` to
get the report in the current folder instead of next to the bundle.

## Features

-   One HTML file with everything inside (`-i`), or a page that links to the
    files in the bundle
-   Shows screenshots, screen recordings and text attachments: .png, .jpeg, .heic,
    .gif, .mp4, .txt and .log ([about .heic](docs/options.md#heic-images))
-   Shows the steps of each test, the logs and the device it ran on
-   Filters passed, failed, skipped and mixed-result tests
-   Moves through the tests with the arrow keys
-   Combines several result bundles into one report, and supports parallel testing
-   Writes JUnit (`-j`) and JSON (`--json`) files
-   Makes images smaller (`-z`)
-   Says so when part of a bundle could not be read, with its own
    [exit code](#exit-codes)

## Requirements

-   macOS 10.15 is the declared deployment target; nothing that old is tested.
-   Xcode, because result bundles are read through `xcrun xcresulttool`.
    Building from source, which is what Mint and Homebrew's `--HEAD` do, needs
    Xcode 16 or later: SwiftSoup and swift-argument-parser require Swift tools 6.0.
-   Every change is built with Xcode 16 and with the latest stable Xcode, and
    tested against result bundles produced by the latest stable Xcode, plus a
    newer released Xcode when GitHub's runners offer one ahead of the stable
    image. Bundles from older Xcode versions are not tested.

## Installation

The latest release is **4.0.1**. Homebrew may install 3.0.0 until
[its 4.0.1 update](https://github.com/Homebrew/homebrew-core/pull/331702)
merges. Anything marked **since 4.0** is not in 3.0.0. For 4.0.1 now, use Mint or
the release binary.

### Homebrew (recommended)

Install via [Homebrew](https://brew.sh/)

Install latest stable version

```bash
brew install xctesthtmlreport
```

Install latest from `main` branch

```
brew install xctesthtmlreport --HEAD
```

### Mint

Install via [Mint](https://github.com/yonaskolb/Mint)

Install the newest release

```bash
mint install XCTestHTMLReport/XCTestHTMLReport
```

Mint counts release candidates (`v4.0.0-rc.2`) as releases, so whenever one
is the newest tag this installs it. Pin a tag to choose:
`mint install XCTestHTMLReport/XCTestHTMLReport@v4.0.1`, or `@3.0.0` for 3.x.

Install latest from `main` branch

```
mint install XCTestHTMLReport/XCTestHTMLReport@main
```

### Release binary

Each [release](https://github.com/XCTestHTMLReport/XCTestHTMLReport/releases)
has `xchtmlreport-<version>.zip` attached: a universal (arm64 and x86_64)
binary, signed with a Developer ID and notarized by Apple.

```bash
VERSION=4.0.1
curl -fLO "https://github.com/XCTestHTMLReport/XCTestHTMLReport/releases/download/v${VERSION}/xchtmlreport-${VERSION}.zip" &&
  unzip "xchtmlreport-${VERSION}.zip" &&
  codesign --verify --strict --verbose \
    -R='anchor apple generic and certificate leaf[subject.OU] = "352UZEKYPP"' \
    release/xchtmlreport &&
  sudo mv release/xchtmlreport /usr/local/bin/ &&
  xchtmlreport --version
```

Release tags carry a `v` (`v4.0.1`) and the file name does not. Tags up to
`4.0.0rc1` have no `v`, so for 3.0.0 the download path is
`releases/download/${VERSION}/`.

The zip extracts to `release/xchtmlreport`; move it anywhere on your `PATH`.
The `-R` requirement checks that the binary was signed by this project's
Developer ID (team `352UZEKYPP`), not just by some valid identity, and each
step runs only if the one before it succeeded.

## Usage

```bash
xchtmlreport TestResults.xcresult
```

This writes `index.html` next to the result bundle. It links to files inside the
bundle, so keep the two together, or pass `-i` for one file that stands alone.
That file is larger.

Pass `-o <directory>` to write the report somewhere else. With 3.0.0, also pass
`-i`, or the report cannot find its pictures and files. `xchtmlreport --help` lists
every option, and [docs/options.md](docs/options.md) explains the ones that need
more than a line.

Do not use `-d`. It is deprecated, and in 3.0.0 it makes the result bundle
unreadable. [More about `-d`](docs/options.md#deleting-leftover-files--d-deprecated)

### Multiple Result Bundle Path

```bash
xchtmlreport TestResults1.xcresult TestResults2.xcresult
```

This creates one HTML report covering both bundles, next to the first bundle or in the directory given with `-o`.
Pass the bundles as arguments: the older `-r` option still works but is deprecated.

### Progress

**Since 4.0**, a run in a terminal shows what it is doing and how long each step
took. Scripts and CI logs do not get these lines. `--progress` forces them on and
`--quiet` turns them off. [More about progress](docs/options.md#progress)

### Generate Junit Reports

```bash
xchtmlreport -j TestResults.xcresult
```

This also writes `report.junit`, which many CI systems can read.
[More about JUnit reports](docs/options.md#junit-reports--j)

### Generate JSON Reports

```bash
xchtmlreport --json TestResults.xcresult
```

This also writes `report.json`. **Since 4.0** it has a
[documented, versioned format](docs/json-schema.md); 3.0.0 writes a different one.
[More about JSON reports](docs/options.md#json-reports---json)

### Choosing the result reader

**Since 4.0** the tool can read bundles in two ways, because Apple will remove the
old one from Xcode. It picks one for you; `--result-reader` overrides that.
[How the two differ](docs/options.md#choosing-the-result-reader)

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | No faults detected |
| 1 | The report could not be written |
| 3 | Report was generated but is **degraded** — some of the result bundle could not be fully processed |
| 64 | Invalid arguments |

Failed tests do not change the exit code; `xcodebuild` reports those. Pass
`--lenient` to exit 0 instead of 3. Exit 0 is not a guarantee that nothing is
missing: [what each version detects](docs/options.md#exit-codes)

## GitHub Actions

Copy [this workflow](.github/workflows/example.yml) and change the project, scheme
and simulator. It runs your tests, makes the report also when tests fail, and
uploads it as one HTML file. [How it works, and who can open the
report](docs/github-actions.md)

## Fastlane Support

There is a third-party plugin, https://github.com/TitouanVanBelle/fastlane-plugin-xchtmlreport,
but it is **unmaintained**: it was last updated in June 2021, and people have reported in
[#64](https://github.com/XCTestHTMLReport/XCTestHTMLReport/issues/64) that it does not work for them.
Calling `xchtmlreport` from a lane with fastlane's `sh` action needs no plugin.

## Contribution

Please create an issue whenever you find an issue or think a feature could be a good addition to XCTestHTMLReport. Always make sure to follow the [Contributing Guidelines](CONTRIBUTING.md). Feel free to take a shot at these issues.

## Special Thanks

Thank you to the original author of this tool, [TitouanVanBelle](https://github.com/TitouanVanBelle)! 🥳🎉

## License

XCTestHTMLReport is [available under the MIT license](https://github.com/XCTestHTMLReport/XCTestHTMLReport/blob/main/LICENSE).
