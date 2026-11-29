import XCTest
@testable import BackstampCore

final class DatabaseTests: XCTestCase {
    func freshDb() throws -> Database {
        let db = try Database.inMemory()
        try Schema.apply(to: db)
        return db
    }

    func testSchemaRoundTrips() throws {
        let db = try freshDb()
        try db.execute("INSERT INTO photos (id, file_path, added_at) VALUES (?1, ?2, ?3)", ["test-id", "/tmp/a.jpg", 1_700_000_000])
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM photos"), 1)
        try db.execute("INSERT INTO metadata_original (photo_id, field, value) VALUES (?1, ?2, ?3)", ["test-id", "capture_date", "2024-03-15"])
        XCTAssertEqual(try db.scalarString("SELECT value FROM metadata_original WHERE photo_id = ?1 AND field = ?2", ["test-id", "capture_date"]), "2024-03-15")
        try Schema.apply(to: db) // idempotent
        try db.execute("INSERT INTO settings (key, value) VALUES (?1, ?2)", ["ui.gridColumns", "6"])
        XCTAssertEqual(try db.scalarString("SELECT value FROM settings WHERE key = ?1", ["ui.gridColumns"]), "6")
    }

    func testMigrationsReachLatestAndAreIdempotent() throws {
        let db = try freshDb()
        try Schema.runMigrations(db)
        XCTAssertEqual(db.userVersion, 7)
        XCTAssertGreaterThan(try db.scalarInt("SELECT COUNT(*) FROM corpus") ?? 0, 0)
        try Schema.runMigrations(db)
        XCTAssertEqual(db.userVersion, 7)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM corpus WHERE category = 'film_vendor'"), CorpusSeed.filmVendors.count)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM corpus WHERE category = 'film_type'"), CorpusSeed.filmTypes.count)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM corpus WHERE category = 'camera_model'"), CorpusSeed.cameraModels.count)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM corpus WHERE category = 'lens'"), CorpusSeed.lenses.count)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM corpus WHERE category = 'film_type' AND vendor IS NULL"), 0)
    }

    func testV5RecoversFromPartialColumnAdd() throws {
        let db = try freshDb()
        try db.executeBatch("""
            ALTER TABLE corpus ADD COLUMN vendor TEXT;
            DROP TABLE gpx_files;
            CREATE TABLE gpx_files (id TEXT PRIMARY KEY, file_path TEXT NOT NULL, added_at INTEGER NOT NULL, track_points TEXT);
            """)
        db.userVersion = 4
        try Schema.runMigrations(db)
        XCTAssertTrue(try db.columnExists(table: "gpx_files", column: "thumbnail_path"))
        XCTAssertEqual(db.userVersion, 7)
    }

    func testV7SplitsCameraBody() throws {
        let db = try freshDb()
        try db.executeBatch("ALTER TABLE corpus ADD COLUMN vendor TEXT;")
        db.userVersion = 6
        try db.execute("INSERT INTO photos (id, file_path, added_at) VALUES ('p', '/p.jpg', 1)")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p', 'camera_body', 'Canon EOS R5', 0)")
        try Schema.runMigrations(db)
        XCTAssertEqual(try db.scalarString("SELECT value FROM metadata_current WHERE photo_id = 'p' AND field = 'camera_make'"), "Canon")
        XCTAssertEqual(try db.scalarString("SELECT value FROM metadata_current WHERE photo_id = 'p' AND field = 'camera_model'"), "EOS R5")
        XCTAssertNil(try db.scalarString("SELECT value FROM metadata_current WHERE photo_id = 'p' AND field = 'camera_body'"))
    }

    // MARK: Reset

    func seedPhoto(_ db: Database, _ id: String) throws {
        try db.execute("INSERT INTO photos (id, file_path, added_at) VALUES (?1, ?2, ?3)", [id, "/photos/\(id).jpg", 1_700_000_000])
    }

    func read(_ db: Database, _ id: String, _ field: String) throws -> (String?, Int)? {
        guard let row = try db.queryRow("SELECT value, is_pending FROM metadata_current WHERE photo_id = ?1 AND field = ?2", [id, field]) else { return nil }
        return (row.string(0), row.int(1) ?? 0)
    }

    func applyToDisk(_ db: Database, _ id: String, _ field: String, before: String?, after: String?) throws {
        let applyId = "apply-\(id)-\(field)"
        try db.execute("INSERT INTO apply_ops (id, applied_at, file_count) VALUES (?1, ?2, 1)", [applyId, 1_700_000_100])
        try db.execute("INSERT INTO apply_history (apply_id, photo_id, field, value_before, value_after) VALUES (?1, ?2, ?3, ?4, ?5)", [applyId, id, field, before, after])
    }

    func testAppliedThenResetLeavesPending() throws {
        let db = try freshDb()
        try seedPhoto(db, "p1")
        try db.execute("INSERT INTO metadata_original (photo_id, field, value) VALUES ('p1', 'capture_date', '2024-06-01')")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p1', 'capture_date', '2020-01-01', 0)")
        try applyToDisk(db, "p1", "capture_date", before: "2024-06-01", after: "2020-01-01")
        try Backend.resetPhotosInDb(db: db, ids: ["p1"])
        let (value, pending) = try read(db, "p1", "capture_date")!
        XCTAssertEqual(value, "2024-06-01"); XCTAssertEqual(pending, 1)
    }

    func testEditedNeverAppliedThenResetHasNoPending() throws {
        let db = try freshDb()
        try seedPhoto(db, "p2")
        try db.execute("INSERT INTO metadata_original (photo_id, field, value) VALUES ('p2', 'capture_date', '2024-06-01')")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p2', 'capture_date', '2020-01-01', 1)")
        try Backend.resetPhotosInDb(db: db, ids: ["p2"])
        let (value, pending) = try read(db, "p2", "capture_date")!
        XCTAssertEqual(value, "2024-06-01"); XCTAssertEqual(pending, 0)
    }

    func testAddedFieldHandling() throws {
        let db = try freshDb()
        try seedPhoto(db, "p3")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p3', 'gps_lat', '37.5', 1)")
        try Backend.resetPhotosInDb(db: db, ids: ["p3"])
        XCTAssertNil(try read(db, "p3", "gps_lat"))

        try seedPhoto(db, "p4")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p4', 'gps_lat', '37.5', 0)")
        try applyToDisk(db, "p4", "gps_lat", before: nil, after: "37.5")
        try Backend.resetPhotosInDb(db: db, ids: ["p4"])
        let (value, pending) = try read(db, "p4", "gps_lat")!
        XCTAssertNil(value); XCTAssertEqual(pending, 1)
    }

    func testReplacePhotoMetadata() throws {
        let db = try freshDb()
        try db.execute("INSERT INTO photos (id, file_path, file_hash, added_at, sort_order) VALUES ('p', '/photos/p.jpg', 'h', 1, 7)")
        try db.execute("INSERT INTO metadata_original (photo_id, field, value) VALUES ('p', 'capture_date', '2024-01-01')")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p', 'capture_date', '2020-05-05', 1)")
        try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES ('p', 'gps_lat', '1.5', 1)")
        try db.execute("INSERT INTO photo_keywords (photo_id, keyword) VALUES ('p', 'stale')")
        try Backend.replacePhotoMetadata(db: db, id: "p", metadata: Metadata(captureDate: "2024-06-15", cameraMake: "Leica"), keywords: ["fresh"])
        let rows = try db.query("SELECT field, value FROM metadata_current WHERE photo_id = 'p' ORDER BY field").map { "\($0.string(0)!)=\($0.string(1)!)" }
        XCTAssertEqual(rows, ["camera_make=Leica", "capture_date=2024-06-15"])
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM metadata_current WHERE photo_id = 'p' AND is_pending = 1"), 0)
        XCTAssertEqual(try db.query("SELECT keyword FROM photo_keywords WHERE photo_id = 'p'").map { $0.string(0)! }, ["fresh"])
        XCTAssertEqual(try db.scalarInt("SELECT sort_order FROM photos WHERE id = 'p'"), 7)
    }

    func testRemovePhotoRecords() throws {
        let db = try freshDb()
        for id in ["keep", "gone"] {
            try seedPhoto(db, id)
            try db.execute("INSERT INTO metadata_current (photo_id, field, value, is_pending) VALUES (?1, 'lens', 'x', 0)", [id])
            try db.execute("INSERT INTO photo_keywords (photo_id, keyword) VALUES (?1, 'kw')", [id])
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let thumbs = Thumbnails.paths(for: "/photos/gone.jpg", in: dir)
        try Data("s".utf8).write(to: thumbs.small); try Data("l".utf8).write(to: thumbs.large)
        try Backend.removePhotoRecords(db: db, thumbnailsDir: dir, ids: ["gone", "never-existed"])
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM photos WHERE id = 'gone'"), 0)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM metadata_current WHERE photo_id = 'gone'"), 0)
        XCTAssertEqual(try db.scalarInt("SELECT COUNT(*) FROM photos WHERE id = 'keep'"), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbs.small.path))
        XCTAssertEqual(Thumbnails.pathKey("/test.jpg").count, 64)
    }
}
