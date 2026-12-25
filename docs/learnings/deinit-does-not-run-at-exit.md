# Cleanup in `deinit` does not run before the tool exits

The first fix for #547 gave the legacy provider one staging directory and
removed it in `deinit`. In process that works. Run through the CLI, every
report left the directory in `$TMPDIR`, on a clean run and on one that exits 3,
because the provider was still alive when the process ended.

`ModernPayloadStore` had the same mistake: until #565 each modern run left a
full copy of the bundle's attachments behind. `Summary` now removes the export
in a `defer`, once the bundle's runs are built.

**Remove a temporary file in the scope that made it, with `defer`.** If it has
to outlive a scope, remove it explicitly before `run()` returns or throws. Test
the cleanup through the built `xchtmlreport`, as
`testRunLeavesNoStagingDirectoryWhetherOrNotItSucceeds` does: a unit test that
releases the object proves nothing about the exit.

A `defer` does not run when a signal ends the tool. The modern export is worth
removing then too, so `ExportDirectories` lists the ones in use and the
command-line tool's signal handler removes them. It stops a running
`xcresulttool export` first: that process outlives a signal sent only to the
tool, and makes its output directory again if it is gone.
