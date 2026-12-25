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
guess, which is why `lint.yml` sets it. It is set to `99` because a real version
ages: a SwiftLint update can add a rule with a higher minimum, and that skip
prints nothing. An empty value is worse than none: it turns off every rule.

Rules that use SourceKit themselves cannot be rescued that way. None is enabled
here (`swiftlint rules` has a "uses sourcekit" column). Enabling one makes
SwiftLint log "Skipping enabled rule" and exit 0, so CI runs it through
`scripts/run_swiftlint.py`. That fails on every warning SwiftLint prints about
its own run except a short list of harmless ones, so it also catches a
misspelled, renamed or removed rule, an analyzer rule under `opt_in_rules` and a
broken custom rule. The job then checks the wrapper against the real
`swiftlint-static`, in case an update changes how it reports a lost rule.

**A clean tree cannot show that a linter runs the same rules in two places.**
Lint files that break the rules: `swiftlint generate-docs` writes triggering
examples for every one, and that is what exposed the two missing here.
