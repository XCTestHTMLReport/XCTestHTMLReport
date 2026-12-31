# A private `TMPDIR` isolates nothing

On macOS 27 `NSTemporaryDirectory()` and `xcresulttool` ask the system for the
user's temporary directory and ignore `TMPDIR`. Counting folders in a private
`TMPDIR` before and after a run therefore always finds none (#723).

What does move it is `DIRHELPER_USER_DIR_SUFFIX`, the name of a folder inside that
directory. Apple does not document it. It works on macOS 26 and 27. Found by trying:

- The value cannot contain a slash. One that does is ignored, without an error.
- **Make the folder first.** If it is missing, macOS makes it with the `sunlnk`
  flag, and then only root can delete it.
- `getconf DARWIN_USER_TEMP_DIR` does not follow it. `os.confstr(65537)` in Python
  does.

- `xcrun` on macOS 26 keeps its cache in there, so with a new folder for each call
  it takes many times longer. Call the tool directly.

It matters because `xcresulttool` leaves folders of its own. `get test-results` and
`export attachments` build `database.sqlite3` in a folder named with a UUID, move it
into the bundle and leave the folder. In a bundle they cannot write to, or when two
first reads run at once, the database stays in there too. They do that if the bundle
has no database, but also if an older Xcode wrote it or it is damaged, so looking
for the file does not say whether a folder will come.
`TemporaryFolders.makeChildDirectory` gives each call a directory that is deleted
afterwards. **Read a bundle through `XCResultToolClient`**, also in a test.
`scripts/check_temporary_folders.py` fails a test run that leaves anything. It
allows what Apple's tools leave themselves, which differs: `xcrun_db` and the locks
of SwiftPM are there on macOS 26 and not on 27.
