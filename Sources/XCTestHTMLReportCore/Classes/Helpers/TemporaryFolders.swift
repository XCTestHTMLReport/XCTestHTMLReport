//
//  TemporaryFolders.swift
//  XCTestHTMLReportCore
//

import Foundation

/// Makes and removes the temporary folders of this process. The name of each
/// starts with the process id and a UUID, which no other run shares.
///
/// Whoever makes a folder removes it again in the same scope. So a run that ends
/// by itself leaves nothing, whether it succeeds, exits 3 or throws.
///
/// A run that a signal or a crash ends does not get to do that. For it there is
/// a caretaker: a shell that waits until this process is gone, and then deletes
/// the folders with this run's name. It notices because a pipe closes, however
/// the process ended. Signal handlers would not see `SIGKILL`, and made the tool
/// hang when it was started with the signal blocked (#624).
final class TemporaryFolders {
    // MARK: Internal

    static let shared = TemporaryFolders()

    /// What a child process that writes into one of the folders should hold open,
    /// as its standard input: the caretaker waits until that is closed too. An
    /// `xcresulttool` that outlives the tool would otherwise make its folder
    /// again after it was deleted. `nil` if there is no caretaker.
    var lifeline: FileHandle? {
        lock.lock()
        defer { lock.unlock() }
        return caretaker?.lifeline
    }

    /// Makes a folder that the caller hands to `remove(_:)` when done.
    func make(_ purpose: String) throws -> URL {
        try makeFolder(
            at: URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(newName(purpose))
        )
    }

    /// Makes a folder for a child process to use as its temporary directory, and
    /// says which environment has it do so. `nil` if that is not possible.
    ///
    /// `xcresulttool` needs this. If a bundle has no usable `database.sqlite3`, it
    /// builds one in a folder named with a UUID, moves it into the bundle and
    /// leaves the folder. If it cannot move it, the database stays in there as
    /// well (#723). It asks the system for the temporary directory and
    /// ignores `TMPDIR`.
    ///
    /// The system adds the value of `DIRHELPER_USER_DIR_SUFFIX` to its answer.
    /// Apple does not document that. A macOS that stopped doing it would only
    /// bring the UUID folders back. The value cannot contain a slash, so the
    /// folder is directly in the user's temporary directory. It must be there
    /// before the child asks: one that the system makes cannot be deleted.
    func makeChildDirectory(
        _ purpose: String
    ) -> (folder: URL, environment: [String: String])? {
        guard let children = Self.children else {
            return nil
        }
        let name = children.prefix + newName(purpose)
        guard let folder = try? makeFolder(at: children.directory.appendingPathComponent(name))
        else {
            return nil
        }
        var environment = ProcessInfo.processInfo.environment
        environment[Self.suffixVariable] = name
        return (folder, environment)
    }

    func remove(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Private

    private static let suffixVariable = "DIRHELPER_USER_DIR_SUFFIX"

    /// The user's temporary directory according to the system, and what the names
    /// of folders for children start with.
    ///
    /// This process may have been started with a suffix itself, as the tests are.
    /// Suffixes cannot be nested, so the folders are then made beside its own, with
    /// its name in front: whoever set it can find them. One that the system does
    /// not accept is not in the path and does not count.
    private static let children: (directory: URL, prefix: String)? = {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard (1 ... buffer.count).contains(length) else {
            return nil
        }
        let url = URL(fileURLWithPath: String(cString: buffer))
        let name = url.lastPathComponent
        return name == ProcessInfo.processInfo.environment[suffixVariable]
            ? (url.deletingLastPathComponent(), name + ".") : (url, "")
    }()

    private let runName =
        "xchtmlreport-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
    private let lock = NSLock()
    private var caretaker: Caretaker?
    private var count = 0

    private func newName(_ purpose: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return "\(runName)-\(purpose)-\(count)"
    }

    private func makeFolder(at folder: URL) throws -> URL {
        startCaretaker()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func startCaretaker() {
        lock.lock()
        defer { lock.unlock() }
        guard caretaker == nil else {
            return
        }
        let own = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(runName)
        let ofChildren = Self.children
            .map { $0.directory.appendingPathComponent($0.prefix + runName) }
        caretaker = Caretaker(
            ofPathsStartingWith: [own, ofChildren].compactMap { $0?.path }
        )
    }
}

// MARK: - Caretaker

/// Deletes folders once this process, and every process that was given the
/// lifeline, has ended.
private final class Caretaker {
    // MARK: Lifecycle

    /// Not through `Process`: with one of those running for the whole time, the
    /// legacy reader took 0.1 seconds longer.
    init?(ofPathsStartingWith prefixes: [String]) {
        let pipe = Pipe()
        lifeline = pipe.fileHandleForWriting

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(
            &actions, pipe.fileHandleForReading.fileDescriptor, STDIN_FILENO
        )
        // Whoever reads the tool's output waits until all its writers are gone.
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        // Not the folder the tool was started in, which may be on a volume that
        // the user wants to eject.
        posix_spawn_file_actions_addchdir_np(&actions, "/")

        // In a process group of its own, because Ctrl-C and whatever stops a CI
        // job signal the whole group of the tool. It gets no other open file,
        // above all not the lifeline.
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        )

        var arguments = (["/bin/sh", "-c", Self.script, "sh"] + prefixes).map { strdup($0) }
        defer { arguments.forEach { free($0) } }
        arguments.append(nil)
        // Nothing in the environment of the tool, such as `PATH` or a function that
        // bash exported, may change what the script does.
        let environment: [UnsafeMutablePointer<CChar>?] = [nil]
        var processID = pid_t()
        guard
            posix_spawn(&processID, "/bin/sh", &actions, &attributes, arguments, environment) == 0
        else {
            return nil
        }
    }

    // MARK: Internal

    /// Nothing is ever written to it. The system closes it when the process ends.
    let lifeline: FileHandle

    // MARK: Private

    /// `read` fails at the end of the file. The second round is for an export
    /// that does not hold the lifeline and added a file while `rm` was at work.
    private static let script = """
    trap '' HUP INT QUIT TERM
    while read -r _; do :; done
    for wait in 1 0; do
        for prefix; do /bin/rm -rf "$prefix"-*; done
        /bin/sleep "$wait"
    done
    """
}
