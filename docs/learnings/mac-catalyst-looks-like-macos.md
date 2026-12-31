# Mac Catalyst looks like macOS in a bundle

A run as Mac Catalyst has the same device, platform (`macOS`), SDK
(`macosx27.0`) and mostly architecture as one as macOS on that Mac, in both formats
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
build folder of the project's own and after a merge, and with `test` in Xcode 26.6.
Not checked: UI tests, and bundles of older Xcode versions.

- **There are three answers: macOS, Mac Catalyst and unknown.** Taking unknown for
  macOS gave two Catalyst runs the names of one of each.
- **`XCTestBundlePath` tells whether there is a host app.** It is absolute without
  one, and relative to the app, or to the runner of UI tests, with one. The latter
  was only seen on simulators.
- **A value with a line feed is written as it is.** So one with a line
  `DYLD_FORCE_PLATFORM=6` cannot be told from the variable.
- **One target is enough for its action**, because an action has one destination.
- **The architecture can differ, and proves nothing.** One bundle has `arm64` for
  macOS and `arm64e` for Catalyst, another `arm64e` for both (#729). What decides
  it is not known.
- **The environment of a launch has the ID of its device, but not the
  architecture.** That is a message, `Target Architecture: arm64e`, of the section
  *around* the launch. A Mac tested with two architectures is two devices with one
  ID in the modern format, and only this message tells which of them a launch was
  on. It was there for every launch in bundles written by Xcode 26.6, 27.1 and 27.3,
  read with each of them. We first looked only at the environment, and documented a
  limit that does not exist (#729).
- **Two runs with the same architecture stay one device**, also beside a third run
  with another one. Nothing tells whose results are whose then.
