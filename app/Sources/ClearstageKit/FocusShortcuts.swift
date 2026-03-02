import Foundation

/// The user's own shortcuts, which is the only supported way for an app to change Focus.
public enum FocusShortcuts {
    private static let tool = "/usr/bin/shortcuts"

    public static func available() async -> [String] {
        guard let result = await execute(tool, ["list"], timeout: 10), result.status == 0 else { return [] }
        return result.output.split(whereSeparator: \.isNewline).map(String.init)
    }

    public static func run(_ name: String) async -> Bool {
        let arguments = name.hasPrefix("-") ? ["run", "--", name] : ["run", name]
        return await execute(tool, arguments, timeout: 20)?.status == 0
    }

    /// Nil when it could not start or ran past the timeout. Arguments are passed as they are, no shell.
    static func execute(_ path: String, _ arguments: [String],
                        timeout: TimeInterval) async -> (status: Int32, output: String)? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                let exited = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in exited.signal() }
                do { try process.run() } catch { return continuation.resume(returning: nil) }

                // Read while it runs, or a long list fills the pipe and the process never exits.
                var data = Data()
                let drained = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .userInitiated).async {
                    data = pipe.fileHandleForReading.readDataToEndOfFile()
                    drained.signal()
                }
                if exited.wait(timeout: .now() + timeout) == .timedOut {
                    process.terminate()
                    if exited.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL) }
                    return continuation.resume(returning: nil)
                }
                guard drained.wait(timeout: .now() + 2) == .success else { return continuation.resume(returning: nil) }
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
