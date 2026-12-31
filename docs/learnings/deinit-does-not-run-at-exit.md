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

A `defer` does not run when a signal or a crash ends the tool. #624 tried signal
handlers for that and took them out: started with the signal blocked, as a parent
on a dispatch thread does, the tool hung until `SIGKILL`. Since #723 a small shell
does it. It holds the read end of a pipe, and deletes this run's folders when the
pipe closes, so also after `SIGKILL`. `xcresulttool` gets the other end as its
standard input, because an export can outlive the tool and would make its folder
again. **Make every temporary folder through `TemporaryFolders`**, which starts
that shell and gives the folder a name it knows.
