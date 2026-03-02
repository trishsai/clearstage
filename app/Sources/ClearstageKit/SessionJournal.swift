import Foundation

public final class SessionJournal: Sendable {
    public static var defaultDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["CLEARSTAGE_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clearstage", isDirectory: true)
    }

    let directory: URL
    var sessionURL: URL { directory.appendingPathComponent("session.json") }
    var archiveURL: URL { directory.appendingPathComponent("last-session.json") }

    public init(directory: URL = SessionJournal.defaultDirectory) {
        self.directory = directory
    }

    public func write(_ s: StageSession) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(s).write(to: sessionURL, options: .atomic)
    }

    /// The session on disk, whoever owns it. A file that cannot be read is moved aside.
    func storedSession() -> StageSession? {
        guard let data = try? Data(contentsOf: sessionURL) else { return nil }
        do {
            return try JSONDecoder().decode(StageSession.self, from: data)
        } catch {
            moveAside(sessionURL, prefix: "session-corrupt")
            return nil
        }
    }

    public func interruptedSession() -> StageSession? {
        let written = (try? FileManager.default.attributesOfItem(atPath: sessionURL.path))?[.modificationDate] as? Date
        guard let session = storedSession() else { return nil }
        guard Host.isSameBoot(session.bootTime, Host.bootTime),
              let started = Host.processStart(session.ownerPID) else { return session }
        // A process that started after the file was last written cannot have written it: the pid was reused.
        return started.timeIntervalSince(written ?? session.startedAt) > 2 ? session : nil
    }

    public func clear() {
        guard FileManager.default.fileExists(atPath: sessionURL.path) else { return }
        try? FileManager.default.removeItem(at: archiveURL)
        do {
            try FileManager.default.moveItem(at: sessionURL, to: archiveURL)
        } catch {
            try? FileManager.default.removeItem(at: sessionURL)
        }
    }
}

/// Keeps an unreadable file for inspection instead of overwriting it or failing on it forever.
func moveAside(_ url: URL, prefix: String) {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd-HHmmss"
    let stamp = formatter.string(from: Date())
    let folder = url.deletingLastPathComponent()
    var target = folder.appendingPathComponent("\(prefix)-\(stamp).json")
    if FileManager.default.fileExists(atPath: target.path) {
        target = folder.appendingPathComponent("\(prefix)-\(stamp)-\(UUID().uuidString.prefix(8)).json")
    }
    if (try? FileManager.default.moveItem(at: url, to: target)) == nil {
        try? FileManager.default.removeItem(at: url)
    }
}
