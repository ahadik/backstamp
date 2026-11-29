import Foundation

/// A thread-safe boolean used to request cancellation of a background job.
public final class AtomicFlag: @unchecked Sendable {
    private var value = false
    private let lock = NSLock()
    public init() {}
    public var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    public func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
}

public struct FailedFile: Hashable, Sendable {
    public var photoId: String
    public var filePath: String
    public var error: String
    public init(photoId: String, filePath: String, error: String) {
        self.photoId = photoId; self.filePath = filePath; self.error = error
    }
}

public struct RollbackResult: Sendable {
    public var canRollback: Bool
    public var failedFiles: [FailedFile]
}

public struct ResetResult: Sendable {
    public var failedFiles: [FailedFile]
}

public struct SessionLoadResult: Sendable {
    public var photos: [Photo]
    public var gpxFiles: [GpxFile]
    public var canRollback: Bool
    public var workingTimezone: String
    public var gridColumns: Int
    public var mapPanelHeight: Double
}

public struct SidecarSearchResult: Sendable {
    public var found: [String: String]
    public var missing: [String]
}

public enum ImportEvent: Sendable {
    case start(total: Int)
    case progress(done: Int, total: Int, photo: Photo?, error: String?)
    /// `cancelled` is true when the user stopped the import early; every photo the
    /// import had added is removed again and listed in `removedIds`.
    case complete(total: Int, skipped: Int, cancelled: Bool, removedIds: [String])
}

public enum RefreshEvent: Sendable {
    case start(total: Int)
    case progress(done: Int, total: Int, error: String?)
    case complete(total: Int, refreshed: Int, cancelled: Bool)
}

public enum ApplyEvent: Sendable {
    case progress(done: Int, total: Int, photoId: String, filePath: String, success: Bool, error: String?)
    case undoProgress(done: Int, total: Int)
    case complete(failedFiles: [FailedFile])
    case cancelled
}

/// The app's backend: one SQLite session store, one long-lived ExifTool process,
/// and the cancel flags for the three background jobs.
/// Methods are synchronous and may block on disk or ExifTool; call them off the
/// main thread. Background jobs report through callbacks on an arbitrary thread.
public final class Backend: @unchecked Sendable {
    public let appDataDir: URL
    public let thumbnailsDir: URL
    public let db: Database
    public let exiftool: ExifToolProcess
    let applyCancelFlag = AtomicFlag()
    let importCancelFlag = AtomicFlag()
    let refreshCancelFlag = AtomicFlag()

    /// `~/Library/Application Support/com.alexhadik.backstamp`, the directory every
    /// release has used, so an existing session is picked up unchanged.
    public static func defaultAppDataDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("com.alexhadik.backstamp", isDirectory: true)
    }

    public init(appDataDir: URL, resourceDirs: [URL]) throws {
        self.appDataDir = appDataDir
        try FileManager.default.createDirectory(at: appDataDir, withIntermediateDirectories: true)
        db = try Schema.openSessionDatabase(appDataDir: appDataDir)
        exiftool = try ExifToolProcess.start(resourceDirs: resourceDirs)
        thumbnailsDir = appDataDir.appendingPathComponent("thumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: thumbnailsDir, withIntermediateDirectories: true)
    }

    func log(_ message: String) {
        print(message)
    }

    // MARK: Session -------------------------------------------------------------

    func loadMetadata(photoId: String, current: Bool) -> Metadata {
        let table = current ? "metadata_current" : "metadata_original"
        var m = Metadata()
        let rows = (try? db.query("SELECT field, value FROM \(table) WHERE photo_id = ?1", [photoId])) ?? []
        for row in rows {
            guard let field = row.string(0), let value = row.string(1), let f = MetadataField(dbName: field) else { continue }
            if f.isNumeric {
                if let d = Double(value) { m[f] = .number(d) }
            } else {
                m[f] = .text(value)
            }
        }
        return m
    }

    func loadPending(photoId: String) -> MetadataPatch? {
        let rows = (try? db.query("SELECT field, value FROM metadata_current WHERE photo_id = ?1 AND is_pending = 1", [photoId])) ?? []
        if rows.isEmpty { return nil }
        var patch = MetadataPatch()
        for row in rows {
            guard let field = row.string(0), let f = MetadataField(dbName: field) else { continue }
            let value = row.string(1)
            if let value {
                if f.isNumeric, let d = Double(value) { patch.set(f, number: d) } else { patch.set(f, text: value) }
            } else {
                patch.set(f, nil)
            }
        }
        return patch.isEmpty ? nil : patch
    }

    func photoRow(id: String, filePath: String) -> Photo {
        let status: FileStatus = FileManager.default.fileExists(atPath: filePath) ? .ok : .missing
        let thumbs = Thumbnails.paths(for: filePath, in: thumbnailsDir)
        return Photo(
            id: id, filePath: filePath, fileStatus: status,
            thumbnailSmall: thumbs.small.path, thumbnailLarge: thumbs.large.path,
            originalMetadata: loadMetadata(photoId: id, current: false),
            currentMetadata: loadMetadata(photoId: id, current: true),
            pendingChanges: loadPending(photoId: id))
    }

    func decodeTrackPoints(_ json: String?) -> [TrackPoint] {
        guard let json, let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { o in
            guard let lat = (o["lat"] as? NSNumber)?.doubleValue, let lng = (o["lng"] as? NSNumber)?.doubleValue,
                  let ts = (o["timestamp"] as? NSNumber)?.intValue else { return nil }
            return TrackPoint(lat: lat, lng: lng, timestamp: ts)
        }
    }

    func encodeTrackPoints(_ points: [TrackPoint]) throws -> String {
        let arr = points.map { ["lat": $0.lat, "lng": $0.lng, "timestamp": $0.timestamp] as [String: Any] }
        let data = try JSONSerialization.data(withJSONObject: arr)
        return String(decoding: data, as: UTF8.self)
    }

    public func loadSession() throws -> SessionLoadResult {
        try db.withLock {
            let photoRows = try db.query("SELECT id, file_path FROM photos ORDER BY sort_order ASC, added_at ASC")
            let photos = photoRows.compactMap { row -> Photo? in
                guard let id = row.string(0), let path = row.string(1) else { return nil }
                return photoRow(id: id, filePath: path)
            }

            let gpxRows = try db.query("SELECT id, file_path, added_at, track_points, thumbnail_path FROM gpx_files ORDER BY added_at ASC")
            let gpxFiles = gpxRows.compactMap { row -> GpxFile? in
                guard let id = row.string(0), let path = row.string(1) else { return nil }
                let points = decodeTrackPoints(row.string(3))
                let tz = points.first.flatMap { TimezoneLookup.shared.timezone(lat: $0.lat, lng: $0.lng) }
                return GpxFile(id: id, filePath: path, addedAt: row.int64(2) ?? 0, trackPoints: points, thumbnailPath: row.string(4), timezone: tz)
            }

            let canRollback = ((try? db.scalarInt("SELECT COUNT(*) FROM apply_ops")) ?? 0) > 0
            let workingTimezone = (try? db.scalarString("SELECT value FROM settings WHERE key = 'ui.workingTimezone'")) ?? "America/Los_Angeles"
            let gridColumns = (try? db.scalarString("SELECT value FROM settings WHERE key = 'ui.gridColumns'")).flatMap { Int($0) } ?? 5
            let mapPanelHeight = (try? db.scalarString("SELECT value FROM settings WHERE key = 'ui.mapPanelHeight'")).flatMap { Double($0) } ?? 200

            return SessionLoadResult(photos: photos, gpxFiles: gpxFiles, canRollback: canRollback,
                                     workingTimezone: workingTimezone, gridColumns: gridColumns, mapPanelHeight: mapPanelHeight)
        }
    }

    public func clearSession() throws {
        try db.withLock {
            let paths = try db.query("SELECT file_path FROM photos ORDER BY added_at").compactMap { $0.string(0) }
            if paths.isEmpty {
                log("[clear_session] no photos to clear")
            } else {
                log("[clear_session] clearing \(paths.count) photo(s):")
                for p in paths { log("  - \(p)") }
            }
            try db.executeBatch("""
                DELETE FROM apply_history;
                DELETE FROM apply_ops;
                DELETE FROM photo_keywords;
                DELETE FROM metadata_current;
                DELETE FROM metadata_original;
                DELETE FROM photos;
                DELETE FROM gpx_files;
                DELETE FROM settings WHERE key LIKE 'ui.%';
                """)
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: thumbnailsDir.path) {
            try fm.removeItem(at: thumbnailsDir)
            try fm.createDirectory(at: thumbnailsDir, withIntermediateDirectories: true)
        }
    }

    // MARK: Settings ------------------------------------------------------------

    public func getSetting(_ key: String) throws -> String? {
        try db.scalarString("SELECT value FROM settings WHERE key = ?1", [key])
    }

    public func setSetting(_ key: String, _ value: String) throws {
        try db.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [key, value])
    }

    // MARK: Corpus --------------------------------------------------------------

    func loadCategory(_ category: String) -> [CorpusEntry] {
        let rows = (try? db.query("SELECT value, is_builtin, last_used, use_count, vendor FROM corpus WHERE category = ?1 ORDER BY value", [category])) ?? []
        return rows.compactMap { row in
            guard let value = row.string(0) else { return nil }
            return CorpusEntry(value: value, isBuiltin: (row.int64(1) ?? 0) != 0, lastUsed: row.int64(2), useCount: row.int(3) ?? 0, vendor: row.string(4))
        }
    }

    public func loadCorpus() throws -> CorpusState {
        db.withLock {
            CorpusState(
                cameraMakeOptions: loadCategory("camera_make"),
                cameraModelOptions: loadCategory("camera_model"),
                lensOptions: loadCategory("lens"),
                filmVendors: loadCategory("film_vendor"),
                filmTypes: loadCategory("film_type"))
        }
    }

    public func addCorpusEntry(category: String, value: String, vendor: String?) throws {
        try db.execute(
            "INSERT OR IGNORE INTO corpus (category, value, is_builtin, use_count, vendor) VALUES (?1, ?2, 0, 0, ?3)",
            [category, value.trimmingCharacters(in: .whitespaces), vendor])
    }

    public func removeCorpusEntry(category: String, value: String, vendor: String?) throws {
        try db.withLock {
            if category == "film_vendor" {
                try db.execute("DELETE FROM corpus WHERE category = 'film_type' AND vendor = ?1 AND is_builtin = 0", [value])
            }
            if let vendor {
                try db.execute("DELETE FROM corpus WHERE category = ?1 AND value = ?2 AND vendor IS ?3 AND is_builtin = 0", [category, value, vendor])
            } else {
                try db.execute("DELETE FROM corpus WHERE category = ?1 AND value = ?2 AND is_builtin = 0", [category, value])
            }
        }
    }

    public func recordCorpusUse(category: String, value: String, vendor: String?) throws {
        let now = nowMillis()
        try db.withLock {
            if let vendor {
                let updated = try db.execute(
                    "UPDATE corpus SET last_used = ?1, use_count = use_count + 1 WHERE category = ?2 AND value = ?3 AND vendor IS ?4",
                    [now, category, value, vendor])
                if updated == 0 {
                    // Legacy null-vendor entry — promote it.
                    try db.execute(
                        "UPDATE corpus SET last_used = ?1, use_count = use_count + 1, vendor = ?4 WHERE category = ?2 AND value = ?3 AND vendor IS NULL",
                        [now, category, value, vendor])
                }
            } else {
                try db.execute("UPDATE corpus SET last_used = ?1, use_count = use_count + 1 WHERE category = ?2 AND value = ?3", [now, category, value])
            }
        }
    }

    // MARK: Timezone ------------------------------------------------------------

    /// IANA zone for a coordinate, or "" when none resolves (open ocean).
    public func resolveTimezone(lat: Double, lng: Double) -> String {
        TimezoneLookup.shared.timezone(lat: lat, lng: lng) ?? ""
    }

    // MARK: GPX -----------------------------------------------------------------

    /// Import a GPX file. Errors if the file overlaps timestamps with an existing
    /// GPX file in the session.
    public func importGpx(path: String) throws -> GpxFile {
        let points = try GpxParser.parse(path: path)
        let newRange = GpxParser.timestampRange(points)
        return try db.withLock {
            if let newRange {
                let existing = try db.query("SELECT id, track_points FROM gpx_files")
                for row in existing {
                    let pts = decodeTrackPoints(row.string(1))
                    if let r = GpxParser.timestampRange(pts), GpxParser.rangesOverlap(newRange, r) {
                        throw DatabaseError("Multiple GPX files with overlapping timestamps cannot be added (conflicts with file id=\(row.string(0) ?? "?"))")
                    }
                }
            }
            let id = UUID().uuidString.lowercased()
            let addedAt = nowMillis()
            try db.execute("INSERT INTO gpx_files (id, file_path, added_at, track_points) VALUES (?1, ?2, ?3, ?4)",
                           [id, path, addedAt, try encodeTrackPoints(points)])
            let tz = points.first.flatMap { TimezoneLookup.shared.timezone(lat: $0.lat, lng: $0.lng) }
            return GpxFile(id: id, filePath: path, addedAt: addedAt, trackPoints: points, thumbnailPath: nil, timezone: tz)
        }
    }

    public func removeGpx(id: String) throws {
        try db.execute("DELETE FROM gpx_files WHERE id = ?1", [id])
    }

    /// Save a GPX route thumbnail (JPEG bytes) to the thumbnails directory and
    /// record the path. Returns the absolute path of the saved file.
    public func saveGpxThumbnail(id: String, data: Data) throws -> String {
        let dest = thumbnailsDir.appendingPathComponent("gpx_\(id).jpg")
        try data.write(to: dest, options: .atomic)
        try db.execute("UPDATE gpx_files SET thumbnail_path = ?1 WHERE id = ?2", [dest.path, id])
        return dest.path
    }
}
