import Foundation

public struct ExifToolError: Error, CustomStringConvertible, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

/// A long-lived ExifTool process in `-stay_open` mode. Commands are serialized
/// with a lock; each call writes its arguments and reads output up to `{ready}`.
///
/// On macOS the script is passed as an argument to the system perl rather than
/// exec'd directly: exiftool is an unsigned perl script, and exec'ing it from a
/// freshly downloaded (quarantined) app bundle fails Gatekeeper's exec-time
/// check. /usr/bin/perl is an Apple platform binary, and a script it merely
/// reads is not subject to that check.
public final class ExifToolProcess: @unchecked Sendable {
    private let process: Process
    private let stdin: FileHandle
    private let stdout: FileHandle
    private var pending = Data()
    private let lock = NSLock()
    private let stderrBuffer = StderrBuffer()
    public let binary: URL
    public let config: URL?

    private final class StderrBuffer: @unchecked Sendable {
        private var text = ""
        private let lock = NSLock()
        func append(_ line: String) {
            lock.lock(); defer { lock.unlock() }
            if text.count < 2000 { text += line + "\n" }
        }
        var snapshot: String { lock.lock(); defer { lock.unlock() }; return text }
    }

    /// Resolve the exiftool script: a bundled copy in one of `resourceDirs`,
    /// then the common Homebrew / official installer paths, then PATH.
    public static func locateBinary(resourceDirs: [URL]) -> URL {
        for dir in resourceDirs {
            let bundled = dir.appendingPathComponent("exiftool")
            if FileManager.default.isReadableFile(atPath: bundled.path) { return bundled }
        }
        for path in ["/opt/homebrew/bin/exiftool", "/usr/local/bin/exiftool"] {
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return URL(fileURLWithPath: "exiftool")
    }

    public static func locateConfig(resourceDirs: [URL]) -> URL? {
        for dir in resourceDirs {
            let cfg = dir.appendingPathComponent("exiftool.config")
            if FileManager.default.isReadableFile(atPath: cfg.path) { return cfg }
        }
        return nil
    }

    public static func start(resourceDirs: [URL]) throws -> ExifToolProcess {
        try ExifToolProcess(binary: locateBinary(resourceDirs: resourceDirs), config: locateConfig(resourceDirs: resourceDirs))
    }

    static func makeProcess(script: URL) -> Process {
        let p = Process()
        let perl = URL(fileURLWithPath: "/usr/bin/perl")
        if FileManager.default.isExecutableFile(atPath: perl.path), script.path.hasSuffix("exiftool") || script.pathExtension.isEmpty {
            // A bare "exiftool" PATH fallback needs resolving before perl can read it.
            var scriptPath = script.path
            if !script.path.contains("/") {
                scriptPath = resolveInPath(script.path) ?? script.path
            }
            p.executableURL = perl
            p.arguments = [scriptPath]
        } else {
            p.executableURL = script
            p.arguments = []
        }
        return p
    }

    static func resolveInPath(_ name: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin"
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    public init(binary: URL, config: URL?) throws {
        self.binary = binary
        self.config = config
        let p = ExifToolProcess.makeProcess(script: binary)
        var args = p.arguments ?? []
        // -config must be the very first exiftool argument; it cannot be passed
        // per-command in -stay_open mode.
        if let config { args += ["-config", config.path] }
        args += ["-stay_open", "True", "-@", "/dev/stdin"]
        p.arguments = args
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            throw ExifToolError("failed to start exiftool at \(binary.path): \(error.localizedDescription)")
        }
        process = p
        stdin = inPipe.fileHandleForWriting
        stdout = outPipe.fileHandleForReading

        // Mirror stderr to the console and keep a bounded copy so a startup
        // failure can report what exiftool/perl actually printed.
        let errHandle = errPipe.fileHandleForReading
        let buffer = stderrBuffer
        Thread.detachNewThread {
            var rest = Data()
            while true {
                let chunk = errHandle.availableData
                if chunk.isEmpty { break }
                rest.append(chunk)
                while let nl = rest.firstIndex(of: 0x0A) {
                    let line = String(decoding: rest[rest.startIndex..<nl], as: UTF8.self)
                    rest.removeSubrange(rest.startIndex...nl)
                    FileHandle.standardError.write(Data("[exiftool] \(line)\n".utf8))
                    buffer.append(line)
                }
            }
        }

        // Health check: a spawn can succeed and the process still die immediately
        // (e.g. the perl module tree missing next to the script).
        do {
            _ = try runCommand(["-ver"])
        } catch {
            Thread.sleep(forTimeInterval: 0.1)
            let stderrText = stderrBuffer.snapshot
            let base = "exiftool failed startup check: \(error)"
            throw ExifToolError(stderrText.isEmpty ? base : "\(base)\n\(stderrText)")
        }
    }

    deinit {
        stop()
    }

    /// Run a command and return stdout text. Each element of `args` is one CLI argument.
    public func runCommand(_ args: [String]) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        var payload = ""
        for a in args { payload += a + "\n" }
        payload += "-execute\n"
        do {
            try stdin.write(contentsOf: Data(payload.utf8))
        } catch {
            throw ExifToolError("exiftool stdin write: \(error.localizedDescription)")
        }

        var output = ""
        while true {
            if let nl = pending.firstIndex(of: 0x0A) {
                let lineData = pending[pending.startIndex..<nl]
                pending.removeSubrange(pending.startIndex...nl)
                let line = String(decoding: lineData, as: UTF8.self)
                if line.trimmingCharacters(in: .whitespacesAndNewlines) == "{ready}" { break }
                output += line + "\n"
                continue
            }
            let chunk = stdout.availableData
            if chunk.isEmpty {
                throw ExifToolError("exiftool exited unexpectedly")
            }
            pending.append(chunk)
        }
        return output
    }

    /// Extract the largest embedded JPEG preview from `file` and write it to
    /// `output`. Returns true if a preview was written, false if none found.
    ///
    /// Runs as a one-shot subprocess (not through the stay_open pipe) because
    /// exiftool writes binary preview data directly to stdout for some RAW
    /// formats, which would corrupt the stay_open stdout stream.
    public func extractPreview(file: URL, output: URL) throws -> Bool {
        for tag in ["-PreviewImage", "-JpgFromRaw"] {
            try? FileManager.default.removeItem(at: output)
            guard FileManager.default.createFile(atPath: output.path, contents: nil),
                  let outHandle = FileHandle(forWritingAtPath: output.path) else {
                throw ExifToolError("exiftool preview create file: \(output.path)")
            }
            let p = ExifToolProcess.makeProcess(script: binary)
            var args = p.arguments ?? []
            if let config { args += ["-config", config.path] }
            args += ["-b", tag, file.path]
            p.arguments = args
            p.standardOutput = outHandle
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
            } catch {
                try? outHandle.close()
                throw ExifToolError("exiftool preview spawn: \(error.localizedDescription)")
            }
            p.waitUntilExit()
            try? outHandle.close()
            let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.int64Value ?? 0
            if size > 0 { return true }
        }
        return false
    }

    static let readTags: [String] = [
        "-DateTimeOriginal", "-OffsetTimeOriginal",
        "-GPSLatitude", "-GPSLatitudeRef", "-GPSLongitude", "-GPSLongitudeRef",
        "-Make", "-Model", "-LensModel",
        "-XMP:DateTimeOriginal", "-XMP:FilmStock", "-XMP:Film",
        "-IPTC:Keywords", "-XMP:Subject",
    ]

    /// Read JSON metadata from `file` as a dictionary of tag → value.
    public func readMetadata(file: URL) throws -> [String: Any] {
        let output = try runCommand(["-json", "-coordFormat", "%.6f"] + ExifToolProcess.readTags + [file.path])
        return try ExifToolProcess.parseJsonObject(output)
    }

    static func parseJsonObject(_ output: String) throws -> [String: Any] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else { throw ExifToolError("exiftool json parse: not utf8") }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ExifToolError("exiftool json parse: \(error.localizedDescription)")
        }
        guard let arr = parsed as? [Any], let first = arr.first as? [String: Any] else {
            throw ExifToolError("exiftool returned empty JSON array")
        }
        return first
    }

    /// Read metadata from `raw` and merge in XMP tags from `xmp`. XMP sidecar
    /// values win for any overlapping keys (non-null values only).
    public func readMetadataWithSidecar(raw: URL, xmp: URL) throws -> [String: Any] {
        var rawJson = try readMetadata(file: raw)
        let xmpJson = try readMetadata(file: xmp)
        for (k, v) in xmpJson where !(v is NSNull) {
            rawJson[k] = v
        }
        return rawJson
    }

    /// Read the numeric EXIF Orientation tag (1–8). Returns 1 (normal) if absent or unreadable.
    public func readOrientation(file: URL) throws -> Int {
        let output = try runCommand(["-json", "-Orientation#", file.path])
        let obj = try ExifToolProcess.parseJsonObject(output)
        if let n = obj["Orientation"] as? NSNumber { return n.intValue }
        if let s = obj["Orientation"] as? String, let n = Int(s) { return n }
        return 1
    }

    public func stop() {
        guard process.isRunning else { return }
        try? stdin.write(contentsOf: Data("-stay_open\nFalse\n".utf8))
        try? stdin.close()
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning { process.terminate() }
    }
}
