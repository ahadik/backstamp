import XCTest
@testable import BackstampCore

/// End-to-end backend tests against the real ExifTool and the repo's test
/// fixtures: import (RAW + sidecar, TIFF), apply, rollback, reset, refresh, GPX.
/// Skipped when ExifTool or the fixtures are unavailable.
final class IntegrationTests: XCTestCase {
    static let repoRoot = URL(fileURLWithPath: #filePath)   // <repo>/Tests/BackstampCoreTests/IntegrationTests.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let fixtures = repoRoot.appendingPathComponent("test-fixtures")

    var tmp: URL!
    var backend: Backend!

    override func setUpWithError() throws {
        let resources = IntegrationTests.repoRoot.appendingPathComponent("Resources/exiftool")
        let exiftool = ExifToolProcess.locateBinary(resourceDirs: [resources])
        guard FileManager.default.fileExists(atPath: exiftool.path), exiftool.path != "exiftool" else {
            throw XCTSkip("exiftool not available")
        }
        guard FileManager.default.fileExists(atPath: IntegrationTests.fixtures.appendingPathComponent("3S1A1308.CR3").path) else {
            throw XCTSkip("fixtures not available")
        }
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("backstamp-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("photos"), withIntermediateDirectories: true)
        backend = try Backend(appDataDir: tmp.appendingPathComponent("data"), resourceDirs: [resources])
    }

    override func tearDownWithError() throws {
        backend = nil
        if let tmp { try? FileManager.default.removeItem(at: tmp) }
    }

    /// Copy a fixture into the scratch photos folder so writes never touch the repo.
    func copyFixture(_ name: String) throws -> String {
        let dest = tmp.appendingPathComponent("photos").appendingPathComponent(name)
        try FileManager.default.copyItem(at: IntegrationTests.fixtures.appendingPathComponent(name), to: dest)
        return dest.path
    }

    func runImport(_ paths: [String], sidecars: [String: String] = [:]) -> (photos: [Photo], errors: [String], skipped: Int) {
        let done = expectation(description: "import")
        final class Box: @unchecked Sendable { var photos: [Photo] = []; var errors: [String] = []; var skipped = 0 }
        let box = Box()
        backend.importPhotos(paths: paths, sidecarMap: sidecars) { event in
            switch event {
            case .start: break
            case .progress(_, _, let photo, let error):
                if let photo { box.photos.append(photo) }
                if let error { box.errors.append(error) }
            case .complete(_, let skipped, _, _):
                box.skipped = skipped
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 120)
        return (box.photos, box.errors, box.skipped)
    }

    func testImportRawWithSidecarAndTiff() throws {
        let cr3 = try copyFixture("3S1A1308.CR3")
        let xmp = try copyFixture("3S1A1308.xmp")
        let tif = try copyFixture("Image (227).tif")

        let sidecars = backend.findXmpSidecars([cr3])
        XCTAssertEqual(sidecars.found[cr3], xmp)

        let result = runImport([cr3, tif], sidecars: sidecars.found)
        XCTAssertEqual(result.errors, [])
        XCTAssertEqual(result.photos.count, 2)

        let raw = result.photos.first { $0.filePath == cr3 }!
        XCTAssertEqual(raw.currentMetadata.cameraMake, "Canon")
        XCTAssertNotNil(raw.currentMetadata.captureDate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: raw.thumbnailSmall))
        XCTAssertTrue(FileManager.default.fileExists(atPath: raw.thumbnailLarge))

        // Re-importing the same path is skipped as a duplicate.
        let again = runImport([cr3])
        XCTAssertEqual(again.photos.count, 0)

        let session = try backend.loadSession()
        XCTAssertEqual(session.photos.count, 2)
        XCTAssertEqual(session.photos.map(\.fileStatus), [.ok, .ok])
        XCTAssertFalse(session.canRollback)
    }

    func testPendingApplyRollbackReset() throws {
        let tif = try copyFixture("Image (227).tif")
        let imported = runImport([tif]).photos
        XCTAssertEqual(imported.count, 1)
        let id = imported[0].id

        // Queue a pending edit and confirm it round-trips through load_session.
        var patch = MetadataPatch()
        patch.set(.captureDate, text: "2024-03-15")
        patch.set(.captureTime, text: "14:30:00")
        patch.set(.timezone, text: "America/Denver")
        patch.set(.utcOffset, text: "-06:00")
        patch.set(.cameraMake, text: "Nikon")
        patch.set(.cameraModel, text: "F3")
        patch.set(.gpsLat, number: 39.7392)
        patch.set(.gpsLng, number: -104.9903)
        try backend.setPendingChanges(photoIds: [id], changes: patch)
        var loaded = try backend.loadSession().photos[0]
        XCTAssertEqual(loaded.pendingChanges?.text(.cameraModel), "F3")
        XCTAssertEqual(loaded.currentMetadata.gpsLat, 39.7392)

        // Apply writes the file and clears pending state.
        let payload = ApplyUtils.buildApplyPayload([loaded])
        let done = expectation(description: "apply")
        final class Box: @unchecked Sendable { var failed: [FailedFile] = []; var progress = 0 }
        let box = Box()
        try backend.applyChanges(payload) { event in
            switch event {
            case .progress: box.progress += 1
            case .complete(let failed): box.failed = failed; done.fulfill()
            case .cancelled: done.fulfill()
            case .undoProgress: break
            }
        }
        wait(for: [done], timeout: 120)
        XCTAssertEqual(box.failed, [])
        XCTAssertEqual(box.progress, 1)

        let onDisk = try backend.exiftool.readMetadata(file: URL(fileURLWithPath: tif))
        let written = MetadataParsing.parseMetadata(onDisk)
        XCTAssertEqual(written.captureDate, "2024-03-15")
        XCTAssertEqual(written.captureTime, "14:30:00")
        XCTAssertEqual(written.utcOffset, "-06:00")
        XCTAssertEqual(written.cameraMake, "Nikon")
        XCTAssertEqual(written.cameraModel, "F3")
        XCTAssertEqual(written.gpsLat.map { ($0 * 1000).rounded() / 1000 }, 39.739)
        XCTAssertEqual(written.gpsLng.map { ($0 * 1000).rounded() / 1000 }, -104.99)

        loaded = try backend.loadSession().photos[0]
        XCTAssertNil(loaded.pendingChanges)
        XCTAssertTrue(try backend.loadSession().canRollback)

        // Reset (session-only) brings the import values back as pending, since disk differs.
        _ = try backend.resetPhotos([id])
        loaded = try backend.loadSession().photos[0]
        XCTAssertNotNil(loaded.pendingChanges)
        XCTAssertEqual(loaded.currentMetadata.cameraMake, imported[0].originalMetadata.cameraMake)

        // Rollback restores the pre-apply values on disk.
        let rb = try backend.rollback()
        XCTAssertEqual(rb.failedFiles, [])
        XCTAssertFalse(rb.canRollback)
        let restored = MetadataParsing.parseMetadata(try backend.exiftool.readMetadata(file: URL(fileURLWithPath: tif)))
        XCTAssertEqual(restored.cameraMake, imported[0].originalMetadata.cameraMake)
        XCTAssertEqual(restored.captureDate, imported[0].originalMetadata.captureDate)
    }

    func testRawApplyWritesSidecar() throws {
        let cr3 = try copyFixture("3S1A1324.CR3")
        let id = runImport([cr3]).photos[0].id
        try backend.setPendingChanges(photoIds: [id], changes: .coords(lat: -33.8688, lng: 151.2093))
        let photo = try backend.loadSession().photos[0]
        let done = expectation(description: "apply")
        try backend.applyChanges(ApplyUtils.buildApplyPayload([photo])) { event in
            if case .complete = event { done.fulfill() }
        }
        wait(for: [done], timeout: 120)
        let sidecar = URL(fileURLWithPath: cr3).deletingPathExtension().appendingPathExtension("xmp")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path), "RAW apply must write an XMP sidecar")
        let written = MetadataParsing.parseMetadata(try backend.exiftool.readMetadata(file: sidecar))
        XCTAssertEqual(written.gpsLat.map { ($0 * 100).rounded() / 100 }, -33.87)
        XCTAssertEqual(written.gpsLng.map { ($0 * 100).rounded() / 100 }, 151.21)
    }

    func testRefreshAndRemove() throws {
        let tif = try copyFixture("Image (333).tif")
        let id = runImport([tif]).photos[0].id
        try backend.setPendingChanges(photoIds: [id], changes: .text(.lens, "Edited"))
        let done = expectation(description: "refresh")
        try backend.refreshPhotos { event in
            if case .complete(_, let refreshed, let cancelled) = event {
                XCTAssertEqual(refreshed, 1); XCTAssertFalse(cancelled); done.fulfill()
            }
        }
        wait(for: [done], timeout: 60)
        XCTAssertNil(try backend.loadSession().photos[0].pendingChanges)
        try backend.removePhotos([id])
        XCTAssertEqual(try backend.loadSession().photos.count, 0)
    }

    func testGpxImportAndOverlapRejection() throws {
        let gpx = try copyFixture("bangalore-walk-2026-02-13.gpx")
        let file = try backend.importGpx(path: gpx)
        XCTAssertGreaterThan(file.trackPoints.count, 1)
        XCTAssertEqual(file.timezone, "Asia/Kolkata")
        XCTAssertThrowsError(try backend.importGpx(path: gpx)) { error in
            XCTAssertTrue("\(error)".contains("overlapping"))
        }
        let path = try backend.saveGpxThumbnail(id: file.id, data: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        XCTAssertEqual(try backend.loadSession().gpxFiles[0].thumbnailPath, path)
        try backend.removeGpx(id: file.id)
        XCTAssertEqual(try backend.loadSession().gpxFiles.count, 0)
    }

    func testCorpusAndSettings() throws {
        try backend.setSetting("ui.gridColumns", "7")
        XCTAssertEqual(try backend.getSetting("ui.gridColumns"), "7")
        try backend.addCorpusEntry(category: "lens", value: "Test 50mm", vendor: nil)
        try backend.recordCorpusUse(category: "lens", value: "Test 50mm", vendor: nil)
        let corpus = try backend.loadCorpus()
        let entry = corpus.lensOptions.first { $0.value == "Test 50mm" }
        XCTAssertEqual(entry?.useCount, 1)
        XCTAssertFalse(entry?.isBuiltin ?? true)
        try backend.removeCorpusEntry(category: "lens", value: "Test 50mm", vendor: nil)
        XCTAssertNil(try backend.loadCorpus().lensOptions.first { $0.value == "Test 50mm" })
    }
}
