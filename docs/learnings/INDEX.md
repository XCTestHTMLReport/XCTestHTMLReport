# Learnings

Traps this project has already paid for. One line each; the file has the
detail. Every file in this directory is listed here, and every entry here is a
file: `scripts/check_agent_rules.py` fails CI otherwise.

## CI and runners

- [Runner images drop old Xcode versions](runner-images-drop-xcode-versions.md) — pin the image, not just the Xcode
- [`ubuntu-latest` moves too](ubuntu-latest-moves-too.md) — a red Linux job with no diff is usually the image
- [A "beta" runner image can hold the shipping Xcode](preview-image-ships-a-release.md) — ask the Xcode, not the label
- [One pending run per concurrency group](one-pending-run-per-concurrency-group.md) — a group shared by pushes to `main` drops runs; which ones do so on purpose
- [A skipped job counts as passed](a-skipped-job-counts-as-passed.md) — also when a job it needs failed; a skipped matrix job reports under another name
- [The release job is unreachable by the dry run](release-job-is-unreachable-by-dry-run.md) — it builds and signs; attesting, publishing and the second artifact hand-off wait for a tag
- [A tag's shape reaches the package managers](tag-shape-reaches-package-managers.md) — Mint, Homebrew and version-increment each parse tags their own way
- [The workflow token cannot cut a release](the-workflow-token-cannot-cut-a-release.md) — no CI on its pull requests, no workflows from its tags, no way past the rulesets
- [Source builds skip the version stamp](source-builds-skip-the-version-stamp.md) — the workflow stamps its binary; Homebrew and Mint build the tag as committed
- [Pages deployments are keyed by commit](pages-deploys-are-keyed-by-commit.md) — redeploying an already-deployed SHA reports success and changes nothing

## Reading bundles and testing

- [The legacy run-log shape follows the writing Xcode](legacy-run-log-follows-the-writing-xcode.md) — cross bundle writer and reader before blaming either
- [Test an older Xcode with its own output](older-xcodes-write-other-documents.md) — `xcresulttool` of 26.6 puts the location into a warning's name and has no message for some known issues; its retry runs repeat Swift Testing tests that passed
- [XCResultKit drops what it cannot decode](xcresultkit-drops-what-it-cannot-decode.md) — silently in a release build; how to damage a bundle to see it
- [Repetitions are not always in run order](repetitions-are-not-always-in-order.md) — no simple last attempt in merged bundles; the kind of run decides what a failure means
- [Argument names lose their line feeds](argument-names-lose-their-line-feeds.md) — each becomes a space, all other white space stays; do not collapse it to compare
- [Test identifiers leave out the target](test-identifiers-leave-out-the-target.md) — two targets can share one; the URL tells them apart, from Xcode 16.3 on
- [One test node for all test plan configurations](one-test-node-for-all-configurations.md) — its duration is an average and its result a summary; the legacy format has a test per configuration
- [Mac Catalyst looks like macOS](mac-catalyst-looks-like-macos.md) — same device, platform and SDK; only a launch variable in the log tells, and not with a host app: keep "unknown" apart from macOS
- [The pinned schema writes a known issue as a failure](known-issues-look-like-failures.md) — only 0.2.0 and later tells them apart; do not infer it from 0.1.0
- [An empty legacy group is ambiguous](an-empty-legacy-group-is-ambiguous.md) — nothing ran in a class or suite, the target crashed, a class `setUp` raised, or XCResultKit dropped what it could not decode
- [Expected failures are not exported](expected-failures-are-not-exported.md) — their attachments are missing on purpose, and the description Xcode adds to an issue has another id; a lost payload looks the same in the manifest
- [Nested attachments are listed again on every step around them](nested-attachments-are-listed-again.md) — only the `uuid` says that two are the same one; the innermost row is the one that made it
- [An empty exported file has two meanings](an-empty-export-has-two-meanings.md) — nothing was attached, or the bundle lost the bytes; ask the bundle which
- [Exact pass/fail splits are not assertable](generated-fixture-counts-are-not-exact.md) — assert what the sample sources determine
- [`HTMLTemplates.swift` is hand-maintained](html-templates-is-hand-maintained.md) — reformatting it changes every report
- [SwiftSoup reuses source bytes](swiftsoup-reuses-source-bytes.md) — an edited and an untouched document serialize differently
- [Benchmark against the last release](benchmark-against-the-last-release.md) — 4.0 serialised reads 3.0.0 ran concurrently, and main-vs-main never showed it
- [Parallel tests share the fixtures](parallel-tests-share-the-fixtures.md) — copy a bundle before a run that writes, and never assert on all of the temporary directory
- [`xccov` is slow to say no](xccov-is-slow-to-say-no.md) — ask `xcresulttool` first; it also leaves folders, and writes a target without lines as 0%
- [Everything in a result bundle belongs to Xcode](the-bundle-belongs-to-xcode.md) — delete only files this tool wrote, never what the report merely does not link
- [`deinit` does not run at exit](deinit-does-not-run-at-exit.md) — remove temporary files with `defer`, and test it through the CLI
- [A private `TMPDIR` isolates nothing](tmpdir-does-not-isolate.md) — macOS and `xcresulttool` ignore it; what they follow instead, and the folders `xcresulttool` leaves

## Tooling

- [SwiftLint run unscoped lints `.build`](swiftlint-unscoped-reads-build.md) — thousands of findings means the wrong tree
- [`swiftlint-static` assumes Swift 5.0](swiftlint-static-assumes-swift-5.md) — name the Swift version or enabled rules silently do nothing
- [`read` under `set -e` skips its guard](read-under-set-e-skips-its-guard.md) — empty input kills the script before the error message
- [Signing git commits from the maintainer's Mac](signing-commits-from-the-maintainers-mac.md) — agent key inline, HTTPS push, never unsigned
- [mise needs TLS 1.3 on macOS to verify attestations](mise-needs-tls-1-3-on-macos.md) — the signer-workflow mismatch is a red herring; the trust-root fetch is the cause
- [In a workflow expression, null equals false](null-equals-false.md) — `inputs.flag == false` is true on a run without the input
- [macOS curl exits 0 on a 404 when `--retry` is set](curl-retry-hides-a-404.md) — `curl -f --retry 2 … || fallback` never runs the fallback
