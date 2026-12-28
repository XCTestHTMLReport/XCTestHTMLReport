# Mac Catalyst looks like macOS in a bundle

A run as Mac Catalyst has the same device, platform (`macOS`), SDK
(`macosx27.0`) and architecture as one as macOS on that Mac, in both formats and
the database (Xcode 27.1 and 27.3, #682). The legacy format has an
action for each. The modern one folds them into `Repetition` nodes of one device,
just like two runs of the same kind in a merged bundle.

What differs is in the logs:

| Trace | Is it proof? |
| --- | --- |
| `DYLD_FORCE_PLATFORM=6` in the environment of the launch, in the action log | Yes. Xcode sets it to run `xctest`, a macOS program, as Catalyst, and 6 is `PLATFORM_MACCATALYST` in `mach-o/loader.h`. |
| The same variable is missing | No. A host app is built for Catalyst, so its tests do not need it. |
| The build folder `Debug-maccatalyst` | No. A project can change it. |
| `-target arm64-apple-ios17.0-macabi` in the build log | Of what was compiled, but it is missing if nothing was: after `test-without-building`, or a second `test`. |

The variable was there with `test`, `test-without-building`, parallel testing, a
build folder of the project's own and after a merge. Not checked: UI tests, and
bundles of older Xcode versions.

- **Compare only the same target.** Of two runs, the one without the variable is
  macOS for certain only if the other one of that target has it.
- **One target is enough for its action**, because an action has one destination.
- A launch states the ID of its device, but not the architecture. So with a Mac
  that was also tested as x86_64, the modern format does not say which device a
  launch belongs to.
