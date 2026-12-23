# Cleanup in `deinit` does not run before the tool exits

The first fix for #547 gave the legacy provider one staging directory and
removed it in `deinit`. In process that works. Run through the CLI, every
report left the directory in `$TMPDIR`, on a clean run and on one that exits 3,
because the provider was still alive when the process ended.

`ModernPayloadStore` removes its export directory in `deinit`, and on
2026-12-23 each modern run, debug or release, left a full copy of the bundle's
attachments behind.

**Remove a temporary file in the scope that made it, with `defer`.** If it has
to outlive a scope, remove it explicitly before `run()` returns or throws. Test
the cleanup through the built `xchtmlreport`, as
`testRunLeavesNoStagingDirectoryWhetherOrNotItSucceeds` does: a unit test that
releases the object proves nothing about the exit.
