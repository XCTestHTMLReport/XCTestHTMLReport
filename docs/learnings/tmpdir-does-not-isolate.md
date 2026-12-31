# A private `TMPDIR` isolates nothing

On current macOS `NSTemporaryDirectory()` and `xcresulttool` ask the system for the
user's temporary directory and ignore `TMPDIR`. Counting folders in a private
`TMPDIR` before and after a run therefore always finds none (#723).

What does move it is `DIRHELPER_USER_DIR_SUFFIX`, the name of a folder inside that
directory. Apple does not document it. Found by trying, on macOS 27:

- The value cannot contain a slash. One that does is ignored, without an error.
- **Make the folder first.** If it is missing, macOS makes it with the `sunlnk`
  flag, and then only root can delete it.
- `getconf DARWIN_USER_TEMP_DIR` does not follow it. `os.confstr(65537)` in Python
  does.

It matters because `xcresulttool` leaves folders of its own. The first
`get test-results` over a bundle builds `database.sqlite3` in a folder named with a
UUID, moves it into the bundle and leaves the folder. In a bundle it cannot write
to, or when two first reads run at once, the database stays in there too.
`TemporaryFolders.makeChildDirectory` gives each call a directory that is deleted
afterwards. **Read a bundle through `XCResultToolClient`**, also in a test.
`scripts/check_temporary_folders.py` fails a test run that leaves anything.
