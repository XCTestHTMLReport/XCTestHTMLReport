# Mac Catalyst looks like macOS in a bundle

A run as Mac Catalyst has the same device, platform (`macOS`), SDK
(`macosx27.0`) and usually architecture as one as macOS on that Mac, in both formats
and the database (Xcode 27.1 and 27.3, #682). The legacy format has an
action for each. The modern one folds them into `Repetition` nodes of one device,
just like two runs of the same kind in a merged bundle.

What differs is in the logs:

| Trace | Is it proof? |
| --- | --- |
| `DYLD_FORCE_PLATFORM=6` in the environment of the launch, in the action log | Yes, without a host app. Xcode sets it to run `xctest`, a macOS program, as Catalyst, and 6 is `PLATFORM_MACCATALYST` in `mach-o/loader.h`. |
| The same variable is missing | Without a host app, yes: the tests ran as macOS. |
| The variable of a target with a host app | No, there or not. The app is built for Catalyst, so Xcode does not set it, and it does nothing if a user does. |
| The build folder `Debug-maccatalyst` | No. A project can change it. |
| `-target arm64-apple-ios17.0-macabi` in the build log | Of what was compiled, but it is missing if nothing was: after `test-without-building`, or a second `test`. |

The variable was there with `test`, `test-without-building`, parallel testing, a
build folder of the project's own and after a merge. Not checked: UI tests, and
bundles of older Xcode versions.

- **There are three answers: macOS, Mac Catalyst and unknown.** Taking unknown for
  macOS gave two Catalyst runs the names of one of each.
- **`XCTestBundlePath` tells whether there is a host app.** It is absolute without
  one, and relative to the app, or to the runner of UI tests, with one. The latter
  was only seen on simulators.
- **A value with a line feed is written as it is.** So one with a line
  `DYLD_FORCE_PLATFORM=6` cannot be told from the variable.
- **One target is enough for its action**, because an action has one destination.
- **The architecture can differ**, as in `arm64` for macOS and `arm64e` for Catalyst
  (#729). The modern format then has two devices with the same ID. The environment of
  a launch does not say which of them it was on, but the action log does: the section
  around the launch has the message `Target Architecture: arm64e` (bundles of Xcode
  26.6, 27.1 and 27.3). The tool does not use it, as the case is rare. Pull request
  #730, closed without merging, has a finished change that does.
