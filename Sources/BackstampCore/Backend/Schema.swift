import Foundation

/// SQLite schema and the sequential migration system (v0–v7). The schema is
/// unchanged since 1.x, so an existing session.db opens as is.
public enum Schema {
    public static let latestVersion = 7

    public static let sql = """
    CREATE TABLE IF NOT EXISTS photos (
        id          TEXT PRIMARY KEY,
        file_path   TEXT NOT NULL UNIQUE,
        file_hash   TEXT,
        added_at    INTEGER NOT NULL,
        nodateorder INTEGER,
        sort_order  INTEGER DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS metadata_original (
        photo_id TEXT NOT NULL,
        field    TEXT NOT NULL,
        value    TEXT,
        PRIMARY KEY (photo_id, field),
        FOREIGN KEY (photo_id) REFERENCES photos(id)
    );

    CREATE TABLE IF NOT EXISTS metadata_current (
        photo_id   TEXT NOT NULL,
        field      TEXT NOT NULL,
        value      TEXT,
        is_pending INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (photo_id, field),
        FOREIGN KEY (photo_id) REFERENCES photos(id)
    );

    CREATE TABLE IF NOT EXISTS apply_ops (
        id          TEXT PRIMARY KEY,
        applied_at  INTEGER NOT NULL,
        file_count  INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS apply_history (
        apply_id     TEXT NOT NULL,
        photo_id     TEXT NOT NULL,
        field        TEXT NOT NULL,
        value_before TEXT,
        value_after  TEXT,
        FOREIGN KEY (apply_id) REFERENCES apply_ops(id)
    );

    CREATE TABLE IF NOT EXISTS gpx_files (
        id             TEXT PRIMARY KEY,
        file_path      TEXT NOT NULL,
        added_at       INTEGER NOT NULL,
        track_points   TEXT,
        thumbnail_path TEXT
    );

    CREATE TABLE IF NOT EXISTS corpus (
        category    TEXT NOT NULL,
        value       TEXT NOT NULL,
        is_builtin  INTEGER NOT NULL DEFAULT 0,
        last_used   INTEGER,
        use_count   INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (category, value)
    );

    CREATE TABLE IF NOT EXISTS photo_keywords (
        photo_id TEXT NOT NULL,
        keyword  TEXT NOT NULL,
        PRIMARY KEY (photo_id, keyword),
        FOREIGN KEY (photo_id) REFERENCES photos(id)
    );

    CREATE TABLE IF NOT EXISTS settings (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );
    """

    public static func apply(to db: Database) throws {
        try db.executeBatch(sql)
    }

    /// Open (or create) the session database and bring it to the latest version.
    public static func openSessionDatabase(appDataDir: URL) throws -> Database {
        let thumbs = appDataDir.appendingPathComponent("thumbnails")
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        let db = try Database(path: appDataDir.appendingPathComponent("session.db").path)
        try apply(to: db)
        try runMigrations(db)
        return db
    }

    // Each version step runs inside its own transaction: an interrupted or failing
    // migration must roll back entirely rather than commit a partial shape with
    // user_version unbumped.
    public static func runMigrations(_ db: Database) throws {
        let version = db.userVersion
        if version < 1 {
            try db.transaction {
                if try !db.columnExists(table: "photos", column: "sort_order") {
                    try db.executeBatch("ALTER TABLE photos ADD COLUMN sort_order INTEGER DEFAULT 0")
                }
                db.userVersion = 1
            }
        }
        if version < 2 {
            try db.transaction {
                try db.executeBatch("CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);")
                db.userVersion = 2
            }
        }
        if version < 3 {
            try db.transaction {
                if try !db.columnExists(table: "corpus", column: "vendor") {
                    try db.executeBatch("ALTER TABLE corpus ADD COLUMN vendor TEXT")
                }
                try db.executeBatch("UPDATE corpus SET category = 'film_vendor' WHERE category = 'film';")
                // Migrate old 'film' metadata rows to vendor + type (split on first space).
                let rows = try db.query(
                    """
                    SELECT photo_id, field, value FROM metadata_current WHERE field = 'film'
                    UNION ALL
                    SELECT photo_id, field, value FROM metadata_original WHERE field = 'film'
                    """)
                for row in rows {
                    guard let photoId = row.string(0), let value = row.string(2) else { continue }
                    let vendor: String?
                    let filmType: String?
                    if let sp = value.firstIndex(of: " ") {
                        vendor = String(value[..<sp])
                        filmType = String(value[value.index(after: sp)...])
                    } else {
                        vendor = value
                        filmType = nil
                    }
                    for (table, field, val) in [
                        ("metadata_current", "film_vendor", vendor),
                        ("metadata_current", "film_type", filmType),
                        ("metadata_original", "film_vendor", vendor),
                        ("metadata_original", "film_type", filmType),
                    ] {
                        if let val {
                            try db.execute("INSERT OR REPLACE INTO \(table) (photo_id, field, value) VALUES (?1, ?2, ?3)", [photoId, field, val])
                        }
                    }
                    try db.execute("DELETE FROM metadata_current WHERE photo_id = ?1 AND field = 'film'", [photoId])
                    try db.execute("DELETE FROM metadata_original WHERE photo_id = ?1 AND field = 'film'", [photoId])
                }
                db.userVersion = 3
            }
        }
        if version < 4 {
            try db.transaction {
                try CorpusSeed.seedFilmCorpus(db)
                db.userVersion = 4
            }
        }
        if version < 5 {
            try db.transaction {
                for col in ["track_points", "thumbnail_path"] {
                    if try !db.columnExists(table: "gpx_files", column: col) {
                        try db.executeBatch("ALTER TABLE gpx_files ADD COLUMN \(col) TEXT")
                    }
                }
                db.userVersion = 5
            }
        }
        if version < 6 {
            try db.transaction {
                try CorpusSeed.seedCameraCorpus(db)
                db.userVersion = 6
            }
        }
        if version < 7 {
            try db.transaction {
                // Split legacy camera_body rows ("Make Model") into separate make/model rows.
                let knownMakes = ["Phase One", "Fujifilm", "Hasselblad", "Panasonic", "Olympus",
                                  "Samsung", "Pentax", "Canon", "Nikon", "Sony", "Leica",
                                  "Sigma", "Ricoh", "Apple", "Google", "Fuji"]
                for table in ["metadata_original", "metadata_current"] {
                    let rows = try db.query("SELECT photo_id, value FROM \(table) WHERE field = 'camera_body'")
                    for row in rows {
                        guard let photoId = row.string(0), let body = row.string(1) else { continue }
                        let make = knownMakes.first { m in
                            body.utf8.count >= m.utf8.count &&
                            String(decoding: Array(body.utf8.prefix(m.utf8.count)), as: UTF8.self).caseInsensitiveCompare(m) == .orderedSame
                        }
                        var cameraMake: String? = nil
                        var cameraModel: String? = nil
                        if let m = make {
                            let rest = String(decoding: Array(body.utf8.dropFirst(m.utf8.count)), as: UTF8.self).trimmingCharacters(in: .whitespaces)
                            cameraMake = m
                            cameraModel = rest.isEmpty ? nil : rest
                        } else {
                            cameraModel = body
                        }
                        if let v = cameraMake {
                            try db.execute("INSERT OR REPLACE INTO \(table) (photo_id, field, value) VALUES (?1, ?2, ?3)", [photoId, "camera_make", v])
                        }
                        if let v = cameraModel {
                            try db.execute("INSERT OR REPLACE INTO \(table) (photo_id, field, value) VALUES (?1, ?2, ?3)", [photoId, "camera_model", v])
                        }
                        try db.execute("DELETE FROM \(table) WHERE photo_id = ?1 AND field = 'camera_body'", [photoId])
                    }
                }
                db.userVersion = 7
            }
        }
    }
}
