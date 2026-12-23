# `swiftlint-static` assumes Swift 5.0

The `swift` lint job runs on Linux. SwiftLint's Linux archive holds two
binaries, and neither is a drop-in for the macOS one:

- `swiftlint` supports every rule but needs `libxml2.so.2` and a Swift
  toolchain's `libsourcekitdInProc.so` at run time. A stock Ubuntu 26.04
  has only a newer libxml2, so there it exits 127 before linting anything.
- `swiftlint-static` needs nothing, and has no SourceKit.

The second one looks fine: on this tree it printed the same 35 warnings as
macOS. It was still skipping two enabled rules, `unavailable_condition` and
`void_function_in_ternary`. SwiftLint asks SourceKit which Swift it is dealing
with, falls back to 5.0 when there is none, and drops every rule whose minimum
version is higher without a word. `SWIFTLINT_SWIFT_VERSION` overrides the
guess, which is why `lint.yml` sets it.

Rules that use SourceKit themselves cannot be rescued that way. None is enabled
here (`swiftlint rules` has a "uses sourcekit" column). Enabling one logs
"Skipping enabled rule" in CI and passes.

**A clean tree cannot show that a linter runs the same rules in two places.**
Lint files that break the rules: `swiftlint generate-docs` writes triggering
examples for every one, and that is what exposed the two missing here.
