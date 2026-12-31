#!/usr/bin/env python3
"""Run a command and fail if it leaves anything in the temporary directory.

CI runs the test suite through this (#723):

    scripts/check_temporary_folders.py swift test -v

`TMPDIR` does not do for this. On macOS 27 `NSTemporaryDirectory()` and
`xcresulttool` ignore it, so a private one stays empty whatever is left behind.
What they follow is DIRHELPER_USER_DIR_SUFFIX, which macOS adds to the temporary
directory it gives a process. So the command gets a folder of its own in there,
and nothing that runs beside it can be mistaken for a leftover.

Apple does not document that variable, so this first asks a child process where
its temporary directory is, and fails if the answer is not the private folder.

Exits with the command's own code if that is not 0, 1 if something was left, and
2 if it could not check. It deletes what it made, and nothing else.

Usage: check_temporary_folders.py <command> [<argument> ...]
"""

import os
import re
import shutil
import subprocess
import sys
import time
import uuid

SUFFIX = "DIRHELPER_USER_DIR_SUFFIX"

# _CS_DARWIN_USER_TEMP_DIR and _CS_DARWIN_USER_CACHE_DIR in <unistd.h>. Python
# has no names for them.
TEMPORARY = 65537
CACHES = 65538

# `xchtmlreport` and the test process have a helper that deletes their folders
# after they were killed, so what is there at first may still go.
PATIENCE = 10


def is_of_the_toolchain(path):
    """Whether Apple's tools leave this themselves, whatever the tests do.

    Which of them depends on the macOS and the Xcode. A folder has to hold just
    what they put in it, so nothing of ours can hide in one.
    """
    name = os.path.basename(path)
    if not os.path.isdir(path):
        # The cache of `xcrun`, and the locks of SwiftPM, named after a path.
        return name.startswith("xcrun_db") or bool(re.fullmatch(r"_.+\.lock", name))
    if re.fullmatch(r"TemporaryDirectory\.\w{6}", name):
        # SwiftPM's, from `swift build`.
        return os.listdir(path) == [".keep-directory"]
    # Foundation's, for a file that `swift test` was about to move into place.
    return name.startswith("NSIRD_swift-") and not os.listdir(path)


def leftovers(parent, name):
    """What is in the folder `name`, and beside it under a name made from it.

    The tool gives each `xcresulttool` a temporary directory of its own. That
    cannot be inside `name`, because the variable takes no slash, so it is called
    `name` and a dot and something else.
    """
    found = [entry for entry in os.listdir(parent) if entry.startswith(name + ".")]
    folder = os.path.join(parent, name)
    entries = os.listdir(folder)
    if "TemporaryItems" in entries:
        # Foundation keeps this folder itself. What is in it counts.
        entries.remove("TemporaryItems")
        inside = os.listdir(os.path.join(folder, "TemporaryItems"))
        entries += [f"TemporaryItems/{item}" for item in inside]
    found += [entry for entry in entries if not is_of_the_toolchain(os.path.join(folder, entry))]
    return sorted(found)


def describe(parent, name, entry):
    beside = entry.startswith(name + ".")
    path = os.path.join(parent, entry) if beside else os.path.join(parent, name, entry)
    if not os.path.isdir(path):
        return entry
    inside = sorted(os.listdir(path))
    return f"{entry}/ holds {', '.join(inside[:5]) if inside else 'nothing'}"


def wait_for_leftovers(parent, name):
    end = time.monotonic() + PATIENCE
    while True:
        found = leftovers(parent, name)
        if not found or time.monotonic() > end:
            return found
        time.sleep(0.2)


def user_directory(which, environment):
    """Where a child process with this environment is told to put its files."""
    code = f"import os; print(os.confstr({which}) or '')"
    answer = subprocess.run(
        [sys.executable, "-c", code], env=environment, capture_output=True, text=True, check=False
    )
    return answer.stdout.strip().rstrip("/")


def main(command):
    if not command:
        print(__doc__, file=sys.stderr)
        return 2
    plain = {key: value for key, value in os.environ.items() if key != SUFFIX}
    parent = user_directory(TEMPORARY, plain)
    if not os.path.isdir(parent):
        print("::error::macOS did not say where the temporary directory is", file=sys.stderr)
        return 2

    name = f"check-temporary-folders-{uuid.uuid4()}"
    private = os.path.join(parent, name)
    environment = {**plain, SUFFIX: name}
    # Before anything asks for it: a folder that macOS makes for the variable is
    # protected, and could not be deleted again.
    os.mkdir(private, 0o700)
    try:
        if user_directory(TEMPORARY, environment) != private:
            print(f"::error::This macOS ignores {SUFFIX}, so nothing was checked", file=sys.stderr)
            return 2
        status = subprocess.run(command, env=environment, check=False).returncode
        found = wait_for_leftovers(parent, name)
        for entry in found:
            print(
                f"::error::Left in the temporary directory: {describe(parent, name, entry)}",
                file=sys.stderr,
            )
        if not found:
            print("Nothing was left in the temporary directory.")
        # A command that a signal ended has a negative status.
        return status if status > 0 else 128 - status if status < 0 else int(bool(found))
    finally:
        caches = user_directory(CACHES, plain)
        for entry in os.listdir(parent):
            if entry == name or entry.startswith(name + "."):
                shutil.rmtree(os.path.join(parent, entry), ignore_errors=True)
        if caches:
            shutil.rmtree(os.path.join(caches, name), ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
