import Foundation
import CryptoKit

public let supportedPhotoExtensions: [String] = [
    "jpg", "jpeg", "tif", "tiff", "heic",
    "dng", "cr3", "cr2", "nef", "arw", "raf", "orf", "rw2", "pef",
]

/// RAW formats whose metadata may live in an XMP sidecar next to the file.
public let rawPhotoExtensions: [String] = ["dng", "cr3", "cr2", "nef", "arw", "raf", "orf", "rw2", "pef"]

public let gpxExtensions: [String] = ["gpx"]

public func fileExtension(of path: String) -> String {
    (path as NSString).pathExtension.lowercased()
}

public func isRawPath(_ path: String) -> Bool { rawPhotoExtensions.contains(fileExtension(of: path)) }
public func isSupportedPhotoPath(_ path: String) -> Bool { supportedPhotoExtensions.contains(fileExtension(of: path)) }

extension Backend {
    /// Extensions worth surfacing when expanding a dropped/selected directory:
    /// importable photos plus XMP sidecars and GPX tracks.
    static func isImportable(_ path: String) -> Bool {
        let ext = fileExtension(of: path)
        return supportedPhotoExtensions.contains(ext) || ext == "xmp" || ext == "gpx"
    }

    static func collectImportableFiles(dir: URL, into out: inout [String]) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey], options: []) else { return }
        for entry in entries.sorted(by: { $0.path < $1.path }) {
            // Skip hidden files and directories (.DS_Store, .Trashes, …)
            if entry.lastPathComponent.hasPrefix(".") { continue }
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]) else { continue }
            // Symlinked directories are never recursed into — avoids cycles.
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                collectImportableFiles(dir: entry, into: &out)
            } else if values.isRegularFile == true, isImportable(entry.path) {
                out.append(entry.path)
            }
        }
    }

    /// Expand any directories among `paths` into the importable files they contain
    /// (recursively). Non-directory paths pass through unchanged.
    public func expandImportPaths(_ paths: [String]) -> [String] {
        var out: [String] = []
        for p in paths {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                Backend.collectImportableFiles(dir: URL(fileURLWithPath: p), into: &out)
            } else {
                out.append(p)
            }
        }
        return out
    }

    static func findSidecar(for rawPath: String) -> String? {
        let url = URL(fileURLWithPath: rawPath)
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        for ext in ["xmp", "XMP"] {
            let candidate = dir.appendingPathComponent(stem).appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate.path }
        }
        return nil
    }

    /// Check whether XMP sidecar files exist alongside each RAW path.
    public func findXmpSidecars(_ rawPaths: [String]) -> SidecarSearchResult {
        var found: [String: String] = [:]
        var missing: [String] = []
        for raw in rawPaths {
            if let xmp = Backend.findSidecar(for: raw) { found[raw] = xmp } else { missing.append(raw) }
        }
        return SidecarSearchResult(found: found, missing: missing)
    }

    static func computeFileHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            guard let chunk = try? handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func alreadyImported(path: String) -> Bool {
        (try? db.exists("SELECT 1 FROM photos WHERE file_path = ?1", [path])) ?? false
    }

    func alreadyImported(hash: String) -> Bool {
        (try? db.exists("SELECT 1 FROM photos WHERE file_hash = ?1", [hash])) ?? false
    }

    /// Write a photo's import baseline: one `metadata_original` row and one
    /// non-pending `metadata_current` row per populated field, plus its keywords.
    /// Absent fields get no row at all, which `resetPhotosInDb` relies on.
    func insertMetadataRows(id: String, metadata: Metadata, keywords: [String]) throws {
        try Backend.insertMetadataRows(db: db, id: id, metadata: metadata, keywords: keywords)
    }

    static func insertMetadataRows(db: Database, id: String, metadata: Metadata, keywords: [String]) throws {
        for field in MetadataField.allCases {
            guard let v = metadata[field] else { continue }
            let s = v.stringValue
            try db.execute("INSERT OR REPLACE INTO metadata_original (photo_id, field, value) VALUES (?1, ?2, ?3)", [id, field.dbName, s])
            try db.execute("INSERT OR REPLACE INTO metadata_current (photo_id, field, value, is_pending) VALUES (?1, ?2, ?3, 0)", [id, field.dbName, s])
        }
        for kw in keywords {
            try db.execute("INSERT OR IGNORE INTO photo_keywords (photo_id, keyword) VALUES (?1, ?2)", [id, kw])
        }
    }

    func insertPhoto(id: String, filePath: String, fileHash: String?, metadata: Metadata, keywords: [String]) throws {
        try db.withLock {
            let inserted = try db.execute(
                "INSERT OR IGNORE INTO photos (id, file_path, file_hash, added_at) VALUES (?1, ?2, ?3, ?4)",
                [id, filePath, fileHash, nowMillis()])
            // Duplicate path: the row was ignored, so metadata rows must not reference
            // an id that was never stored.
            if inserted == 0 { return }
            try insertMetadataRows(id: id, metadata: metadata, keywords: keywords)
        }
    }

    /// Replace a photo's session metadata with freshly read on-disk values, as if
    /// it had just been imported. Atomic per photo.
    public func replacePhotoMetadata(id: String, metadata: Metadata, keywords: [String]) throws {
        try Backend.replacePhotoMetadata(db: db, id: id, metadata: metadata, keywords: keywords)
    }

    public static func replacePhotoMetadata(db: Database, id: String, metadata: Metadata, keywords: [String]) throws {
        try db.transaction {
            for table in ["photo_keywords", "metadata_current", "metadata_original"] {
                try db.execute("DELETE FROM \(table) WHERE photo_id = ?1", [id])
            }
            try insertMetadataRows(db: db, id: id, metadata: metadata, keywords: keywords)
        }
    }

    /// Forget every recorded Apply.
    public func clearApplyHistory() throws {
        try Backend.clearApplyHistory(db: db)
    }

    public static func clearApplyHistory(db: Database) throws {
        try db.executeBatch("DELETE FROM apply_history; DELETE FROM apply_ops;")
    }

    /// Delete photos (and their thumbnails and metadata rows) by id.
    func removePhotoRecords(_ ids: [String]) throws {
        try Backend.removePhotoRecords(db: db, thumbnailsDir: thumbnailsDir, ids: ids)
    }

    public static func removePhotoRecords(db: Database, thumbnailsDir: URL, ids: [String]) throws {
        try db.withLock {
            for id in ids {
                if let path = try db.scalarString("SELECT file_path FROM photos WHERE id = ?1", [id]) {
                    let thumbs = Thumbnails.paths(for: path, in: thumbnailsDir)
                    try? FileManager.default.removeItem(at: thumbs.small)
                    try? FileManager.default.removeItem(at: thumbs.large)
                }
                try db.execute("DELETE FROM photo_keywords WHERE photo_id = ?1", [id])
                try db.execute("DELETE FROM metadata_current WHERE photo_id = ?1", [id])
                try db.execute("DELETE FROM metadata_original WHERE photo_id = ?1", [id])
                try db.execute("DELETE FROM photos WHERE id = ?1", [id])
            }
        }
    }

    public func removePhotos(_ ids: [String]) throws {
        try removePhotoRecords(ids)
    }

    public func reorderPhotos(_ orderedIds: [String]) throws {
        try db.transaction {
            for (i, id) in orderedIds.enumerated() {
                try db.execute("UPDATE photos SET sort_order = ?1 WHERE id = ?2", [i, id])
            }
        }
    }

    func processOneFile(path: String, fileHash: String?, sidecar: String?) throws -> Photo {
        let file = URL(fileURLWithPath: path)
        log("[import]   generating thumbnails...")
        let thumbs = try Thumbnails.generate(filePath: path, thumbnailsDir: thumbnailsDir, exiftool: exiftool)
        log("[import]   reading metadata...")
        let json: [String: Any]
        if let sidecar {
            log("[import]   merging XMP sidecar: \(sidecar)")
            json = try exiftool.readMetadataWithSidecar(raw: file, xmp: URL(fileURLWithPath: sidecar))
        } else {
            json = try exiftool.readMetadata(file: file)
        }
        log("[import]   inserting into db...")
        let metadata = MetadataParsing.parseMetadata(json)
        let keywords = MetadataParsing.extractKeywords(json)
        let id = UUID().uuidString.lowercased()
        try insertPhoto(id: id, filePath: path, fileHash: fileHash, metadata: metadata, keywords: keywords)
        return Photo(id: id, filePath: path, fileStatus: .ok,
                     thumbnailSmall: thumbs.small.path, thumbnailLarge: thumbs.large.path,
                     originalMetadata: metadata, currentMetadata: metadata, pendingChanges: nil)
    }

    /// Import photos on a background thread, streaming `ImportEvent`s.
    public func importPhotos(paths: [String], sidecarMap: [String: String], events: @escaping @Sendable (ImportEvent) -> Void) {
        importCancelFlag.set(false)
        let cancel = importCancelFlag
        Thread.detachNewThread { [self] in
            // Phase 1: extension filter
            let extensionOk = paths.filter { isSupportedPhotoPath($0) }

            // Phase 2: path dedup only (fast). Hash dedup is deferred per-file so
            // import:start fires immediately.
            var toImport: [String] = []
            var skipped = 0
            for p in extensionOk {
                if alreadyImported(path: p) { skipped += 1 } else { toImport.append(p) }
            }

            let total = toImport.count
            log("[import] \(total) to consider, \(skipped) already imported by path")
            events(.start(total: total))

            var importedIds: [String] = []
            var cancelled = false

            for (i, path) in toImport.enumerated() {
                if cancel.isSet {
                    cancelled = true
                    log("[import] cancelled after \(i) of \(total)")
                    break
                }
                let done = i + 1
                var fileHash: String? = nil
                if let hash = Backend.computeFileHash(path) {
                    if alreadyImported(hash: hash) {
                        skipped += 1
                        log("[import] (\(done)/\(total)) skipping hash duplicate: \(path)")
                        events(.progress(done: done, total: total, photo: nil, error: nil))
                        continue
                    }
                    fileHash = hash
                }
                log("[import] (\(done)/\(total)) starting: \(path)")
                do {
                    let photo = try processOneFile(path: path, fileHash: fileHash, sidecar: sidecarMap[path])
                    log("[import] (\(done)/\(total)) done: \(path)")
                    importedIds.append(photo.id)
                    events(.progress(done: done, total: total, photo: photo, error: nil))
                } catch {
                    log("[import] (\(done)/\(total)) error: \(path) — \(error)")
                    events(.progress(done: done, total: total, photo: nil, error: "\(path): \(error)"))
                }
            }

            // A cancel that lands while the last file is being processed still counts.
            if !cancelled && cancel.isSet {
                cancelled = true
                log("[import] cancelled after final file")
            }

            var removedIds: [String] = []
            if cancelled {
                log("[import] removing \(importedIds.count) photos from cancelled import")
                do { try removePhotoRecords(importedIds) } catch { log("[import] error removing cancelled photos: \(error)") }
                removedIds = importedIds
            }

            log("[import] complete (\(skipped) skipped, cancelled: \(cancelled))")
            events(.complete(total: total, skipped: skipped, cancelled: cancelled, removedIds: removedIds))
        }
    }

    /// Ask a running import to stop between files.
    public func importCancel() { importCancelFlag.set(true) }

    func refreshOnePhoto(id: String, path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { throw ExifToolError("file not found") }
        let sidecar = isRawPath(path) ? Backend.findSidecar(for: path) : nil
        let file = URL(fileURLWithPath: path)
        let json: [String: Any]
        if let sidecar {
            json = try exiftool.readMetadataWithSidecar(raw: file, xmp: URL(fileURLWithPath: sidecar))
        } else {
            json = try exiftool.readMetadata(file: file)
        }
        try replacePhotoMetadata(id: id, metadata: MetadataParsing.parseMetadata(json), keywords: MetadataParsing.extractKeywords(json))
    }

    /// Re-read metadata from disk for every photo and adopt it as the new import
    /// baseline. Pending edits are discarded and Apply history is cleared.
    public func refreshPhotos(events: @escaping @Sendable (RefreshEvent) -> Void) throws {
        refreshCancelFlag.set(false)
        let cancel = refreshCancelFlag
        let photos = try db.query("SELECT id, file_path FROM photos ORDER BY sort_order ASC, added_at ASC")
            .compactMap { row -> (String, String)? in
                guard let id = row.string(0), let p = row.string(1) else { return nil }
                return (id, p)
            }
        Thread.detachNewThread { [self] in
            let total = photos.count
            log("[refresh] \(total) photos to refresh")
            events(.start(total: total))
            var refreshed = 0
            var cancelled = false
            for (i, (id, path)) in photos.enumerated() {
                if cancel.isSet {
                    cancelled = true
                    log("[refresh] cancelled after \(i) of \(total)")
                    break
                }
                let done = i + 1
                var error: String? = nil
                do {
                    try refreshOnePhoto(id: id, path: path)
                    refreshed += 1
                    log("[refresh] (\(done)/\(total)) done: \(path)")
                } catch let e {
                    log("[refresh] (\(done)/\(total)) error: \(path) — \(e)")
                    error = "\(path): \(e)"
                }
                events(.progress(done: done, total: total, error: error))
            }
            if refreshed > 0 {
                do { try clearApplyHistory() } catch { log("[refresh] \(error)") }
            }
            log("[refresh] complete (\(refreshed) refreshed, cancelled: \(cancelled))")
            events(.complete(total: total, refreshed: refreshed, cancelled: cancelled))
        }
    }

    public func refreshCancel() { refreshCancelFlag.set(true) }
}
