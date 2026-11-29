import Foundation

extension Backend {
    static func snakeName(_ anyName: String) -> String {
        if anyName == "film" { return "film" } // kept for backward compat with old apply_history rows
        return MetadataField(anyName: anyName)?.dbName ?? anyName
    }

    // MARK: Pending changes -------------------------------------------------------

    public func setPendingChanges(photoIds: [String], fields: [PendingField]) throws {
        try db.withLock {
            for id in photoIds {
                for f in fields {
                    try db.execute(
                        """
                        INSERT INTO metadata_current (photo_id, field, value, is_pending)
                        VALUES (?1, ?2, ?3, 1)
                        ON CONFLICT(photo_id, field)
                        DO UPDATE SET value = excluded.value, is_pending = 1
                        """,
                        [id, Backend.snakeName(f.field), f.value])
                }
            }
        }
    }

    public func setPendingChanges(photoIds: [String], changes: MetadataPatch) throws {
        try setPendingChanges(photoIds: photoIds, fields: changes.persistenceFields.map { PendingField(field: $0.field, value: $0.value) })
    }

    public func clearPendingChanges(photoIds: [String]) throws {
        try db.withLock {
            for id in photoIds {
                try db.execute("UPDATE metadata_current SET is_pending = 0 WHERE photo_id = ?1", [id])
            }
        }
    }

    // MARK: Apply -----------------------------------------------------------------

    static func photoWrite(photoId: String, filePath: String, changes: MetadataPatch) -> PhotoWrite {
        var fields: [FieldWrite] = []
        var utcOffset: String? = nil
        for field in changes.fields {
            let value = changes.entries[field]!.map { $0.stringValue }
            switch field {
            case .utcOffset: utcOffset = value
            case .timezone: continue // stored in SQLite, not written via ExifTool; utcOffset handles the EXIF write
            default: fields.append(FieldWrite(field: field.dbName, value: value))
            }
        }
        return PhotoWrite(photoId: photoId, filePath: URL(fileURLWithPath: filePath), fields: fields, utcOffset: utcOffset)
    }

    static func historyWrite(photoId: String, filePath: String, entries: [(String, String?)]) -> PhotoWrite {
        var fields: [FieldWrite] = []
        var utcOffset: String? = nil
        for (field, value) in entries {
            if field == "utc_offset" { utcOffset = value; continue }
            if field == "timezone" { continue }
            fields.append(FieldWrite(field: field, value: value))
        }
        return PhotoWrite(photoId: photoId, filePath: URL(fileURLWithPath: filePath), fields: fields, utcOffset: utcOffset)
    }

    /// The value currently on disk for a field: the session value when nothing is
    /// pending, else the most recently applied value, else the import value. This
    /// is what an Apply's history must record as `value_before` for Roll Back to
    /// restore the pre-apply file state rather than the pending edit itself.
    static func diskValue(db: Database, photoId: String, field: String) throws -> String? {
        if let row = try db.queryRow("SELECT value, is_pending FROM metadata_current WHERE photo_id = ?1 AND field = ?2", [photoId, field]),
           (row.int(1) ?? 0) == 0 {
            return row.string(0)
        }
        if let applied = try db.queryRow(
            """
            SELECT ah.value_after FROM apply_history ah JOIN apply_ops ao ON ao.id = ah.apply_id
            WHERE ah.photo_id = ?1 AND ah.field = ?2 ORDER BY ao.applied_at DESC LIMIT 1
            """, [photoId, field]) {
            return applied.string(0)
        }
        return try db.scalarString("SELECT value FROM metadata_original WHERE photo_id = ?1 AND field = ?2", [photoId, field])
    }

    /// Record the apply in SQLite, then write files one at a time on a background
    /// thread, streaming progress. A cancel stops new writes and undoes the files
    /// already written.
    public func applyChanges(_ payload: ApplyPayload, events: @escaping @Sendable (ApplyEvent) -> Void) throws {
        let total = payload.changes.count
        let applyId = UUID().uuidString.lowercased()
        applyCancelFlag.set(false)
        let cancel = applyCancelFlag

        var photoFilePaths: [String: String] = [:]
        try db.withLock {
            try db.execute("INSERT INTO apply_ops (id, applied_at, file_count) VALUES (?1, ?2, ?3)", [applyId, nowMillis(), total])
            for (photoId, changes) in payload.changes {
                let filePath = (try? db.scalarString("SELECT file_path FROM photos WHERE id = ?1", [photoId])) ?? ""
                photoFilePaths[photoId] = filePath
                for field in changes.fields {
                    let newValue = changes.entries[field]!.map { $0.stringValue }
                    let before = try Backend.diskValue(db: db, photoId: photoId, field: field.dbName)
                    try db.execute(
                        "INSERT INTO apply_history (apply_id, photo_id, field, value_before, value_after) VALUES (?1, ?2, ?3, ?4, ?5)",
                        [applyId, photoId, field.dbName, before, newValue])
                }
            }
        }

        let items = Array(payload.changes)
        let paths = photoFilePaths
        Thread.detachNewThread { [self] in
            var done = 0
            var cancelledAt: Int? = nil
            var failedFiles: [FailedFile] = []
            var writtenIds: [String] = []

            for (i, (photoId, changes)) in items.enumerated() {
                if cancel.isSet { cancelledAt = i; break }
                let filePath = paths[photoId] ?? ""
                let write = Backend.photoWrite(photoId: photoId, filePath: filePath, changes: changes)
                do {
                    try WriteMetadata.write(exiftool, write)
                    try? db.withLock {
                        for field in changes.fields {
                            let newValue = changes.entries[field]!.map { $0.stringValue }
                            try db.execute(
                                """
                                INSERT INTO metadata_current (photo_id, field, value, is_pending)
                                VALUES (?1, ?2, ?3, 0)
                                ON CONFLICT(photo_id, field)
                                DO UPDATE SET value = excluded.value, is_pending = 0
                                """,
                                [photoId, field.dbName, newValue])
                        }
                    }
                    writtenIds.append(photoId)
                    done += 1
                    events(.progress(done: done, total: total, photoId: photoId, filePath: filePath, success: true, error: nil))
                } catch {
                    let message = "\(error)"
                    failedFiles.append(FailedFile(photoId: photoId, filePath: filePath, error: message))
                    done += 1
                    events(.progress(done: done, total: total, photoId: photoId, filePath: filePath, success: false, error: message))
                }
            }

            if cancelledAt != nil {
                // Undo already-successfully-written files in reverse order.
                let undoEntries: [(String, String, String?)] = (try? db.query(
                    """
                    SELECT ah.photo_id, ah.field, ah.value_before
                    FROM apply_history ah JOIN photos p ON p.id = ah.photo_id
                    WHERE ah.apply_id = ?1
                    """, [applyId]))?.compactMap { row in
                        guard let pid = row.string(0), let field = row.string(1) else { return nil }
                        return (pid, field, row.string(2))
                    } ?? []

                let writtenSet = Set(writtenIds)
                var undoByPhoto: [String: [(String, String?)]] = [:]
                for (pid, field, before) in undoEntries where writtenSet.contains(pid) {
                    undoByPhoto[pid, default: []].append((field, before))
                }
                let undoTotal = undoByPhoto.count
                var undoDone = 0
                for photoId in writtenIds.reversed() {
                    guard let fields = undoByPhoto[photoId] else { continue }
                    let filePath = paths[photoId] ?? ""
                    let undoWrite = Backend.historyWrite(photoId: photoId, filePath: filePath, entries: fields)
                    _ = try? WriteMetadata.write(exiftool, undoWrite)
                    try? db.withLock {
                        for (field, before) in fields {
                            try db.execute(
                                """
                                INSERT INTO metadata_current (photo_id, field, value, is_pending)
                                VALUES (?1, ?2, ?3, 1)
                                ON CONFLICT(photo_id, field)
                                DO UPDATE SET value = excluded.value, is_pending = 1
                                """,
                                [photoId, field, before])
                        }
                    }
                    undoDone += 1
                    events(.undoProgress(done: undoDone, total: undoTotal))
                }
                try? db.withLock {
                    try db.execute("DELETE FROM apply_history WHERE apply_id = ?1", [applyId])
                    try db.execute("DELETE FROM apply_ops WHERE id = ?1", [applyId])
                }
                events(.cancelled)
            } else {
                // Normal completion — clean up apply_ops if all failed.
                if writtenIds.isEmpty && !failedFiles.isEmpty {
                    try? db.withLock {
                        try db.execute("DELETE FROM apply_history WHERE apply_id = ?1", [applyId])
                        try db.execute("DELETE FROM apply_ops WHERE id = ?1", [applyId])
                    }
                }
                events(.complete(failedFiles: failedFiles))
            }
        }
    }

    public func applyCancel() { applyCancelFlag.set(true) }

    // MARK: Rollback ------------------------------------------------------------

    /// Re-apply the `value_before` entries of the most recent Apply, then forget it.
    public func rollback() throws -> RollbackResult {
        // Phase 1: load history
        let (applyId, byPhoto): (String, [String: (String, [(String, String?)])]) = try db.withLock {
            guard let applyId = try db.scalarString("SELECT id FROM apply_ops ORDER BY applied_at DESC LIMIT 1") else {
                throw DatabaseError("No apply history to roll back")
            }
            let rows = try db.query(
                """
                SELECT ah.photo_id, p.file_path, ah.field, ah.value_before
                FROM apply_history ah JOIN photos p ON p.id = ah.photo_id
                WHERE ah.apply_id = ?1
                """, [applyId])
            var byPhoto: [String: (String, [(String, String?)])] = [:]
            for row in rows {
                guard let pid = row.string(0), let path = row.string(1), let field = row.string(2) else { continue }
                var entry = byPhoto[pid] ?? (path, [])
                entry.1.append((field, row.string(3)))
                byPhoto[pid] = entry
            }
            log("[rollback] apply_id=\(applyId) photos=\(byPhoto.count)")
            return (applyId, byPhoto)
        }

        // Phase 2: write to disk via ExifTool
        var failedFiles: [FailedFile] = []
        var restoredIds: [String] = []
        for (photoId, (filePath, fields)) in byPhoto {
            let undoWrite = Backend.historyWrite(photoId: photoId, filePath: filePath, entries: fields)
            let tagArgs = WriteMetadata.buildExifToolArgs(undoWrite)
            log("[rollback] photo=\(photoId) fields=\(undoWrite.fields.count) tag_args=\(tagArgs.count)")
            if tagArgs.isEmpty {
                log("[rollback] skipping photo \(photoId) — no writable fields")
                restoredIds.append(photoId)
                continue
            }
            do {
                try WriteMetadata.write(exiftool, undoWrite)
                log("[rollback] restored \(photoId)")
                restoredIds.append(photoId)
            } catch {
                log("[rollback] failed \(photoId): \(error)")
                failedFiles.append(FailedFile(photoId: photoId, filePath: filePath, error: "\(error)"))
            }
        }

        try db.withLock {
            for photoId in restoredIds {
                guard let (_, fields) = byPhoto[photoId] else { continue }
                for (field, before) in fields {
                    try db.execute(
                        """
                        INSERT INTO metadata_current (photo_id, field, value, is_pending)
                        VALUES (?1, ?2, ?3, 0)
                        ON CONFLICT(photo_id, field) DO UPDATE SET value = excluded.value, is_pending = 0
                        """, [photoId, field, before])
                    try db.execute(
                        """
                        INSERT INTO metadata_original (photo_id, field, value)
                        VALUES (?1, ?2, ?3)
                        ON CONFLICT(photo_id, field) DO UPDATE SET value = excluded.value
                        """, [photoId, field, before])
                }
            }
            // Phase 3: clean up apply history
            try db.execute("DELETE FROM apply_history WHERE apply_id = ?1", [applyId])
            try db.execute("DELETE FROM apply_ops WHERE id = ?1", [applyId])
        }
        let remaining = (try? db.scalarInt("SELECT COUNT(*) FROM apply_ops")) ?? 0
        log("[rollback] done: \(restoredIds.count) restored, \(failedFiles.count) failed, \(remaining) apply_ops remaining")
        return RollbackResult(canRollback: remaining > 0, failedFiles: failedFiles)
    }

    // MARK: Reset ---------------------------------------------------------------

    /// Reset the given photos' session metadata back to the values present at
    /// import. Session-only: nothing is written to disk.
    public func resetPhotos(_ ids: [String]) throws -> ResetResult {
        if ids.isEmpty { return ResetResult(failedFiles: []) }
        try resetPhotosInDb(ids)
        return ResetResult(failedFiles: [])
    }

    /// For each field, `is_pending` is recomputed against the current on-disk
    /// state so that Apply becomes available exactly when disk is out of sync with
    /// the import values. A field that only ever existed as a pending edit is
    /// dropped; one that was applied but is absent at import is queued as a clear.
    public func resetPhotosInDb(_ ids: [String]) throws {
        try Backend.resetPhotosInDb(db: db, ids: ids)
    }

    public static func resetPhotosInDb(db: Database, ids: [String]) throws {
        try db.withLock {
            for photoId in ids {
                var original: [String: String?] = [:]
                for row in try db.query("SELECT field, value FROM metadata_original WHERE photo_id = ?1", [photoId]) {
                    if let f = row.string(0) { original[f] = .some(row.string(1)) }
                }
                // Latest value written to disk per field; ascending order so the newest wins.
                var applied: [String: String?] = [:]
                for row in try db.query(
                    """
                    SELECT ah.field, ah.value_after FROM apply_history ah
                    JOIN apply_ops ao ON ao.id = ah.apply_id
                    WHERE ah.photo_id = ?1 ORDER BY ao.applied_at ASC
                    """, [photoId]) {
                    if let f = row.string(0) { applied[f] = .some(row.string(1)) }
                }
                let current = try db.query("SELECT field, value, is_pending FROM metadata_current WHERE photo_id = ?1", [photoId])
                    .compactMap { row -> (String, String?, Int)? in
                        guard let f = row.string(0) else { return nil }
                        return (f, row.string(1), row.int(2) ?? 0)
                    }

                for (field, curValue, isPending) in current {
                    let diskValue: String?
                    if isPending == 0 {
                        diskValue = curValue
                    } else if let v = applied[field] {
                        diskValue = v
                    } else {
                        diskValue = original[field] ?? nil
                    }

                    if original[field] == nil {
                        // Field did not exist at import (e.g. GPS added later).
                        if diskValue == nil {
                            try db.execute("DELETE FROM metadata_current WHERE photo_id = ?1 AND field = ?2", [photoId, field])
                        } else {
                            try db.execute("UPDATE metadata_current SET value = NULL, is_pending = 1 WHERE photo_id = ?1 AND field = ?2", [photoId, field])
                        }
                        continue
                    }

                    let target: String? = original[field] ?? nil
                    let pending = target == diskValue ? 0 : 1
                    try db.execute("UPDATE metadata_current SET value = ?3, is_pending = ?4 WHERE photo_id = ?1 AND field = ?2",
                                   [photoId, field, target, pending])
                }
            }
        }
    }
}
