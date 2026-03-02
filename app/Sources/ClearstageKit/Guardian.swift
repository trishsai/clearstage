import Darwin
import Foundation

/// A tiny second copy of the app that only waits. If Clearstage dies with a stage still set,
/// it opens Clearstage again so the workspace can be put back.
public enum Guardian {
    static let flag = "--clearstage-guardian"
    private static let lock = NSLock()
    private static var watched: Set<pid_t> = []

    /// `appURL` is the .app bundle, or a bare executable when running unbundled.
    public static func start(watching pid: pid_t, appURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard !watched.contains(pid), let executable = Bundle.main.executableURL else { return }
        if spawnDetached(executable.path, [flag, String(pid), appURL.path]) != nil { watched.insert(pid) }
    }

    /// Call first thing at launch. Does not return when this process is the guardian.
    public static func runIfRequested(_ args: [String]) {
        guard let i = args.firstIndex(of: flag) else { return }
        guard args.count > i + 2, let pid = pid_t(args[i + 1]), pid > 1 else { exit(2) }
        waitForExit(of: pid)
        reopenIfInterrupted(pid: pid, appPath: args[i + 2], journal: SessionJournal())
        exit(0)
    }

    static func waitForExit(of pid: pid_t) {
        let queue = kqueue()
        guard queue >= 0 else { return }
        defer { close(queue) }
        var watch = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD),
                           fflags: NOTE_EXIT, data: 0, udata: nil)
        // Fails when the process has already gone, which is the same answer.
        guard kevent(queue, &watch, 1, nil, 0, nil) == 0 else { return }
        var event = kevent()
        while kevent(queue, nil, 0, &event, 1, nil) < 0 && errno == EINTR {}
    }

    /// At most once per session, so a Clearstage that keeps crashing is not reopened forever.
    static func shouldReopen(after pid: pid_t, journal: SessionJournal) -> Bool {
        guard let session = journal.storedSession(), session.ownerPID == pid else { return false }
        let marker = journal.directory.appendingPathComponent("reopened.txt")
        if (try? String(contentsOf: marker, encoding: .utf8)) == session.id.uuidString { return false }
        try? session.id.uuidString.write(to: marker, atomically: true, encoding: .utf8)
        return true
    }

    private static func reopenIfInterrupted(pid: pid_t, appPath: String, journal: SessionJournal) {
        guard shouldReopen(after: pid, journal: journal) else { return }
        guard appPath.hasSuffix(".app") else {
            _ = spawnDetached(appPath, ["--recover"])
            return
        }
        var arguments = ["-n"]
        let environment = ProcessInfo.processInfo.environment
        for key in ["CLEARSTAGE_DATA_DIR", "CLEARSTAGE_ONLY_BUNDLE_PREFIX"] {
            if let value = environment[key] { arguments += ["--env", "\(key)=\(value)"] }
        }
        arguments += [appPath, "--args", "--recover"]
        if let child = spawnDetached("/usr/bin/open", arguments) {
            var status: Int32 = 0
            waitpid(child, &status, 0)
        }
    }

    /// Its own session and no shared file descriptors, so it outlives whatever started it.
    private static func spawnDetached(_ path: String, _ arguments: [String]) -> pid_t? {
        var attributes: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&actions)
        defer {
            posix_spawnattr_destroy(&attributes)
            posix_spawn_file_actions_destroy(&actions)
        }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var child: pid_t = 0
        return posix_spawn(&child, path, &actions, &attributes, argv, environ) == 0 ? child : nil
    }
}
