import Foundation
import BackstampCore

/// User-visible reporting for backend failures. Fire-and-forget call sites route
/// errors here; the app registers a handler that surfaces the message in the
/// error dialog. Messages also go to the dev log so DEBUG builds capture them.
enum ErrorReporter {
    nonisolated(unsafe) static var handler: (@MainActor (String) -> Void)?

    /// Genuine Foundation errors (NSError subclasses) carry their user-facing
    /// text in `localizedDescription`; Swift-native errors are described
    /// directly, so types like `ExifToolError` print their `description`.
    static func formatErrorMessage(_ err: Error) -> String {
        if type(of: err) is NSError.Type { return err.localizedDescription }
        return String(describing: err)
    }

    /// `context` describes the consequence in user terms (e.g. "Failed to save
    /// date/time edits"); the raw error is appended below it.
    static func report(_ context: String, _ err: Error) {
        let detail = formatErrorMessage(err)
        FileHandle.standardError.write(Data("\(context): \(detail)\n".utf8))
        DevLog.shared.add(.error, "\(context): \(detail)")
        Task { @MainActor in
            handler?("\(context)\n\n\(detail)")
        }
    }
}

struct DevLogEntry: Identifiable, Hashable {
    enum Level: String { case warn, error }
    let id = UUID()
    var level: Level
    var message: String
    var timestamp: Date
}

/// Development-only ring of warnings and errors, surfaced in the Dev Log dialog.
final class DevLog: @unchecked Sendable {
    static let shared = DevLog()
    private let lock = NSLock()
    private var entries: [DevLogEntry] = []
    nonisolated(unsafe) var onChange: (@MainActor ([DevLogEntry]) -> Void)?

    var isEnabled: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    func add(_ level: DevLogEntry.Level, _ message: String) {
        guard isEnabled else { return }
        lock.lock()
        entries.append(DevLogEntry(level: level, message: message, timestamp: Date()))
        let snapshot = entries
        lock.unlock()
        Task { @MainActor in onChange?(snapshot) }
    }

    func clear() {
        lock.lock(); entries.removeAll(); lock.unlock()
        Task { @MainActor in onChange?([]) }
    }

    var all: [DevLogEntry] { lock.lock(); defer { lock.unlock() }; return entries }
}
