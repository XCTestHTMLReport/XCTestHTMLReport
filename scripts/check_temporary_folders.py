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
2 if it could not check. It deletes what it made, and nothing else, also when it is
stopped with Ctrl-C or SIGTERM. It then ends the command first: macOS would make the
folder again for a process that still asks for it, and only root can delete that one.

Usage: check_temporary_folders.py <command> [<argument> ...]
"""

import os
import re
import shutil
import signal
import stat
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
# after they were killed, so what is there at first may still go. Also how long a
# process gets to end by itself.
PATIENCE = 10

STOPPING = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)


def is_of_the_toolchain(path):
    """Whether Apple's tools leave this themselves, whatever the tests do.

    Which of them depends on the macOS and the Xcode. A folder has to hold just
    what they put in it, so nothing of ours can hide in one.
    """
    name = os.path.basename(path)
    try:
        content = os.listdir(path)
    except NotADirectoryError:
        # The cache of `xcrun`, and the locks of SwiftPM, named after a path.
        return name.startswith("xcrun_db") or bool(re.fullmatch(r"_.+\.lock", name))
    except OSError:
        # One that cannot be read, or that has just gone.
        return False
    if re.fullmatch(r"TemporaryDirectory\.\w{6}", name):
        # SwiftPM's, from `swift build`.
        return content == [".keep-directory"]
    # Foundation's, for a file that `swift test` was about to move into place.
    return name.startswith("NSIRD_swift-") and not content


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
    try:
        inside = sorted(os.listdir(path))
    except OSError as error:
        return f"{entry}/ cannot be read: {error.strerror}"
    return f"{entry}/ holds {', '.join(inside[:5]) if inside else 'nothing'}"


def wait_until(condition, stopped=()):
    """Waits for something to be true, not longer than PATIENCE or until stopped."""
    end = time.monotonic() + PATIENCE
    while not condition():
        if stopped or time.monotonic() > end:
            return False
        time.sleep(0.1)
    return True


def user_directory(which, environment):
    """Where a child process with this environment is told to put its files."""
    code = f"import os; print(os.confstr({which}) or '')"
    answer = subprocess.run(
        [sys.executable, "-c", code], env=environment, capture_output=True, text=True, check=False
    )
    return answer.stdout.strip().rstrip("/")


class Family:
    """The processes of the command: itself, and all that came from it.

    macOS does not say what came from a process that has ended. So this looks again
    while they run, and counts who has a member as its parent or is in the process
    group of one. It misses only a process that left its group, if its parent then
    ended before the next look.
    """

    def __init__(self, process_id):
        self.members = {}
        self.alive = {process_id}
        self.is_certain = False
        # The command is started as the leader of a group.
        self.groups = {process_id}

    def look(self):
        """Adds new members, and returns those that still run.

        If that cannot be found out, nobody has ended. Ctrl-C must not reach `ps`,
        so it does not run in the process group of this script.
        """
        query = subprocess.run(
            ["/bin/ps", "-axo", "pid=,ppid=,pgid=,stat=,lstart="],
            capture_output=True, text=True, check=False, start_new_session=True,
        )
        self.is_certain = query.returncode == 0 and bool(query.stdout)
        if not self.is_certain:
            return self.alive
        # A process ID can be used again, but not with the same start.
        running, links = {}, {}
        for line in query.stdout.splitlines():
            process_id, parent, group, state, start = line.split(None, 4)
            if not state.startswith("Z"):
                running[int(process_id)] = start
                links[int(process_id)] = (int(parent), int(group))
        while True:
            alive = {pid for pid, start in self.members.items() if running.get(pid) == start}
            self.groups.update(links[pid][1] for pid in alive)
            # The number of a group is free again once nobody is in it.
            self.groups &= {group for _, group in links.values()}
            new = [
                pid
                for pid, (parent, group) in links.items()
                if pid not in alive and (parent in alive or group in self.groups)
            ]
            if not new:
                self.alive = alive
                return alive
            self.members.update((pid, running[pid]) for pid in new)

    def signal(self, number):
        alive = self.look()
        if not self.is_certain:
            # One of the numbers may belong to somebody else by now.
            return
        for process_id in alive:
            try:
                os.kill(process_id, number)
            except OSError:
                pass

    def end(self):
        """Ends all of them, and returns whether that worked."""
        self.signal(signal.SIGTERM)
        if wait_until(lambda: not self.look()):
            return True
        self.signal(signal.SIGKILL)
        end = time.monotonic() + 5
        while self.look():
            if time.monotonic() > end:
                return False
            time.sleep(0.1)
        return True


def open_folders(path):
    """Lets us list and empty a folder and all in it, without following links."""
    if not stat.S_ISDIR(os.lstat(path).st_mode):
        return
    os.chmod(path, 0o700)
    for entry in os.listdir(path):
        open_folders(os.path.join(path, entry))


def remove(path):
    if not os.path.lexists(path):
        return
    try:
        open_folders(path)
        shutil.rmtree(path)
    except OSError as error:
        complain(f"{path} is still there: {error.strerror}")


def complain(message):
    print(f"::error::{message}", file=sys.stderr)


def status(process):
    """Its exit code, or what a shell makes of the signal that ended it."""
    return process.returncode if process.returncode >= 0 else 128 - process.returncode


def check(command, parent, name, environment, stopped):
    """Runs the command and returns the exit code, and whether its processes are gone."""
    try:
        process = subprocess.Popen(command, env=environment, start_new_session=True)
    except OSError as error:
        complain(f"Cannot run {command[0]}: {error.strerror}")
        return 127, True
    family = Family(process.pid)
    while process.poll() is None and not stopped:
        family.look()
        try:
            process.wait(timeout=1)
        except subprocess.TimeoutExpired:
            pass
    # First the processes, because until then there can be another leftover.
    is_gone = stopped or wait_until(lambda: not family.look(), stopped)
    if is_gone and not stopped:
        try:
            wait_until(lambda: not leftovers(parent, name), stopped)
            found = leftovers(parent, name)
        except OSError as error:
            complain(f"Nothing was checked, the temporary directory is gone: {error.strerror}")
            return status(process) or 2, True
    if stopped:
        is_gone = family.end()
        # Clears away the command, which else stays in the list.
        process.poll()
        return 128 + stopped[0], is_gone
    if not is_gone:
        return status(process) or 2, False

    for entry in found:
        complain(f"Left in the temporary directory: {describe(parent, name, entry)}")
    if not found:
        print("Nothing was left in the temporary directory.")
    return status(process) or int(bool(found)), True


def main(command):
    if not command:
        print(__doc__, file=sys.stderr)
        return 2
    plain = {key: value for key, value in os.environ.items() if key != SUFFIX}
    parent = user_directory(TEMPORARY, plain)
    caches = user_directory(CACHES, plain)
    if not os.path.isdir(parent):
        complain("macOS did not say where the temporary directory is")
        return 2

    # Only noted, so that a signal cannot end this halfway through the cleaning up.
    stopped = []
    for number in STOPPING:
        signal.signal(number, lambda received, _: stopped.append(received))

    name = f"check-temporary-folders-{uuid.uuid4()}"
    private = os.path.join(parent, name)
    environment = {**plain, SUFFIX: name}
    # Before anything asks for it: a folder that macOS makes for the variable is
    # protected, and could not be deleted again.
    os.mkdir(private, 0o700)
    is_gone = True
    try:
        if user_directory(TEMPORARY, environment) != private:
            complain(f"This macOS ignores {SUFFIX}, so nothing was checked")
            return 2
        code, is_gone = check(command, parent, name, environment, stopped)
        return code
    finally:
        if is_gone:
            for entry in os.listdir(parent):
                if entry == name or entry.startswith(name + "."):
                    remove(os.path.join(parent, entry))
            if caches:
                remove(os.path.join(caches, name))
        else:
            complain(f"The command left a process that still runs, so {private} stays")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
