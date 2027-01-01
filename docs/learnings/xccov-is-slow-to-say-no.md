# `xccov` is slow to say no

`xcrun xccov view --report --only-targets --json <bundle>` prints the line coverage of
each target. Measured for #313 with Xcode 26.6, 27.1 and 27.3:

- It takes about 0.75 seconds, also for a bundle without coverage. Then it exits 1,
  as for every other failure, and only the message "No coverage data in result bundle"
  tells. `xcresulttool get --legacy` says the same in 0.03 seconds, in
  `hasCoverageData` of each action, which Xcode 26.6 leaves out if there is none. The
  modern commands do not say it.
- It leaves a folder `IDEResultCache-…` in the temporary directory, so give it one of
  its own with `TemporaryFolders.makeChildDirectory`.
- A target without a line that could run is `"lineCoverage": 0`, which is not 0%. Look
  at `executableLines`. Xcode 27 lists some Swift package products so.
- It adds up the runs of a merged bundle by line, and ignores those without coverage.
