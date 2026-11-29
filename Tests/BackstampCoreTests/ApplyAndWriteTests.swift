import XCTest
@testable import BackstampCore

final class ApplyPayloadTests: XCTestCase {
    func photo(_ id: String, pending: MetadataPatch? = nil, current: Metadata = Metadata()) -> Photo {
        makePhoto(id, Metadata(), current: current, pending: pending)
    }

    func testPayload() {
        let p = ApplyUtils.buildApplyPayload([photo("a"), photo("b", pending: patch([.lens: .text("Canon RF 50mm")]))])
        XCTAssertNil(p.changes["a"]); XCTAssertNotNil(p.changes["b"])
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureDate: .text("2024-07-15"), .timezone: .text("America/Los_Angeles")]))]).changes["a"]?.text(.utcOffset), "-07:00")
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureDate: .text("2024-01-15")]), current: Metadata(timezone: "America/Los_Angeles"))]).changes["a"]?.text(.utcOffset), "-08:00")
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.timezone: .text("America/Los_Angeles")]))]).changes["a"]?[.utcOffset], .some(nil))

        let supDate = ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureTime: .text("14:30:00")]), current: Metadata(captureDate: "2024-03-15"))]).changes["a"]!
        XCTAssertEqual(supDate.text(.captureDate), "2024-03-15"); XCTAssertEqual(supDate.text(.captureTime), "14:30:00")
        XCTAssertFalse(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureTime: .text("14:30:00")]))]).changes["a"]!.contains(.captureDate))
        let supTime = ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureDate: .text("2024-03-15")]), current: Metadata(captureTime: "09:00:00"))]).changes["a"]!
        XCTAssertEqual(supTime.text(.captureTime), "09:00:00")
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureDate: .text("2024-03-15")]))]).changes["a"]?[.captureTime], .some(nil))
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureTime: .text("14:30:00")]), current: Metadata(captureDate: "2024-07-15", timezone: "America/Los_Angeles"))]).changes["a"]?.text(.utcOffset), "-07:00")
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureDate: .text("2024-07-15")]))]).changes["a"]?[.utcOffset], .some(nil))
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.timezone: .text("America/Denver")]), current: Metadata(captureDate: "2026-07-03", captureTime: "12:00:00", utcOffset: "-08:00"))]).changes["a"]?.text(.utcOffset), "-06:00")
        let dst = ApplyUtils.buildApplyPayload([
            photo("a", pending: patch([.captureDate: .text("2026-11-01"), .captureTime: .text("01:00:00"), .timezone: .text("America/Denver")])),
            photo("b", pending: patch([.captureDate: .text("2026-11-01"), .captureTime: .text("15:00:00"), .timezone: .text("America/Denver")])),
        ])
        XCTAssertEqual(dst.changes["a"]?.text(.utcOffset), "-06:00"); XCTAssertEqual(dst.changes["b"]?.text(.utcOffset), "-07:00")
        XCTAssertEqual(ApplyUtils.buildApplyPayload([photo("a", pending: patch([.captureDate: .text("2026-07-03"), .captureTime: .text("12:00:00"), .timezone: .text("America/Phoenix")]))]).changes["a"]?.text(.utcOffset), "-07:00")
        let all = ApplyUtils.buildApplyPayload([photo("a", pending: patch([.cameraMake: .text("Canon"), .cameraModel: .text("EOS R5"), .lens: .text("RF 50mm")]))]).changes["a"]!
        XCTAssertEqual(all.text(.cameraModel), "EOS R5"); XCTAssertFalse(all.contains(.utcOffset))
        XCTAssertTrue(ApplyUtils.buildApplyPayload([photo("a"), photo("b")]).changes.isEmpty)
    }

    func testGrouping() {
        let groups = ApplyUtils.groupUpdates([("a", patch([.lens: .text("x")])), ("b", patch([.lens: .text("x")])), ("c", patch([.lens: .text("y")]))])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].ids, ["a", "b"])
    }

    func testJsNumberString() {
        XCTAssertEqual(FieldValue.jsNumberString(37.5), "37.5")
        XCTAssertEqual(FieldValue.jsNumberString(37), "37")
        XCTAssertEqual(FieldValue.jsNumberString(-122.4194), "-122.4194")
        XCTAssertEqual(FieldValue.jsNumberString(0), "0")
    }
}

final class WriteMetadataTests: XCTestCase {
    func write(_ fields: [(String, String?)], offset: String? = nil) -> PhotoWrite {
        PhotoWrite(photoId: "test", filePath: URL(fileURLWithPath: "/tmp/photo.jpg"), fields: fields.map { FieldWrite(field: $0.0, value: $0.1) }, utcOffset: offset)
    }

    func testGps() {
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lat", "37.7749")])).contains("-GPSLatitudeRef=N"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lat", "37.7749")])).contains("-GPSLatitude=37.7749"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lat", "-33.8688")])).contains("-GPSLatitudeRef=S"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lat", "-33.8688")])).contains("-GPSLatitude=-33.8688"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lng", "151.2093")])).contains("-GPSLongitudeRef=E"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lng", "-122.4194")])).contains("-GPSLongitude=-122.4194"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("gps_lng", "-122.4194")])).contains("-GPSLongitudeRef=W"))
    }

    func testCameraAndDates() {
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("camera_make", "Canon")])).contains("-Make=Canon"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("camera_model", "EOS R5")])).contains("-Model=EOS R5"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("camera_make", nil)])).contains("-Make="))
        let dt = WriteMetadata.buildExifToolArgs(write([("capture_date", "2024-03-15"), ("capture_time", "14:30:00")], offset: "-07:00"))
        for a in ["-DateTimeOriginal=2024:03:15 14:30:00", "-CreateDate=2024:03:15 14:30:00", "-ModifyDate=2024:03:15 14:30:00", "-FileModifyDate=2024:03:15 14:30:00", "-OffsetTimeOriginal=-07:00"] {
            XCTAssertTrue(dt.contains(a), a)
        }
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("capture_date", "2024-03-15")])).contains("-DateTimeOriginal=2024:03:15 00:00:00"))
        let clear = WriteMetadata.buildExifToolArgs(write([("capture_date", nil)]))
        for a in ["-DateTimeOriginal=", "-CreateDate=", "-ModifyDate=", "-OffsetTimeOriginal="] { XCTAssertTrue(clear.contains(a), a) }
    }

    func testFilm() {
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("film_vendor", "Kodak"), ("film_type", "Portra 400")])).contains("-XMP-pm:FilmStock=Kodak Portra 400"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("film_vendor", "Kodak"), ("film_type", nil)])).contains("-XMP-pm:FilmStock=Kodak"))
        XCTAssertTrue(WriteMetadata.buildExifToolArgs(write([("film_vendor", nil)])).contains("-XMP-pm:FilmStock="))
    }

    func testTargets() {
        for ext in ["cr3", "nef", "arw", "raf", "dng", "cr2", "orf", "rw2"] {
            guard case .sidecar(let url) = writeTarget(for: URL(fileURLWithPath: "/tmp/photo.\(ext)")) else { return XCTFail(ext) }
            XCTAssertEqual(url.path, "/tmp/photo.xmp")
        }
        for ext in ["jpg", "jpeg", "JPG", "JPEG", "tif", "tiff", "heic"] {
            guard case .inline = writeTarget(for: URL(fileURLWithPath: "/tmp/photo.\(ext)")) else { return XCTFail(ext) }
        }
    }
}

final class MetadataParsingTests: XCTestCase {
    let sample = """
    [{"SourceFile": "/photos/test.jpg", "DateTimeOriginal": "2024:03:15 14:30:00", "GPSLatitude": "37.774929", "GPSLatitudeRef": "N",
      "GPSLongitude": "122.419416", "GPSLongitudeRef": "W", "Make": "Canon", "Model": "EOS R5", "LensModel": "RF 50mm F1.2 L USM"}]
    """

    func testParsing() throws {
        let m = try MetadataParsing.parseExifToolOutput(sample)
        XCTAssertEqual(m.captureDate, "2024-03-15"); XCTAssertEqual(m.captureTime, "14:30:00")
        XCTAssertEqual(m.cameraMake, "Canon"); XCTAssertEqual(m.cameraModel, "EOS R5"); XCTAssertEqual(m.lens, "RF 50mm F1.2 L USM")
        XCTAssertCloseTo(m.gpsLat, 37.774929, 5); XCTAssertCloseTo(m.gpsLng, -122.419416, 5)
        XCTAssertNil(m.utcOffset); XCTAssertNil(m.timezone); XCTAssertNil(m.filmVendor)
        let empty = try MetadataParsing.parseExifToolOutput("[{}]")
        XCTAssertNil(empty.captureDate); XCTAssertNil(empty.gpsLat); XCTAssertNil(empty.cameraMake)
        XCTAssertThrowsError(try MetadataParsing.parseExifToolOutput("[]"))
        XCTAssertThrowsError(try MetadataParsing.parseExifToolOutput("not json"))
    }

    func testFilmAndOffsets() throws {
        let film = try MetadataParsing.parseExifToolOutput("[{\"FilmStock\": \"Kodak Portra 400\", \"Film\": \"other\"}]")
        XCTAssertEqual(film.filmVendor, "Kodak"); XCTAssertEqual(film.filmType, "Portra 400")
        let film2 = try MetadataParsing.parseExifToolOutput("[{\"Film\": \"Fujifilm Velvia 50\"}]")
        XCTAssertEqual(film2.filmVendor, "Fujifilm"); XCTAssertEqual(film2.filmType, "Velvia 50")
        XCTAssertEqual(try MetadataParsing.parseExifToolOutput("[{\"OffsetTimeOriginal\": \"+09:00\"}]").utcOffset, "+09:00")
        XCTAssertEqual(try MetadataParsing.parseExifToolOutput("[{\"OffsetTimeOriginal\": \"Z\"}]").utcOffset, "+00:00")
        let xmp = try MetadataParsing.parseExifToolOutput("[{\"DateTimeOriginal\": \"2020:01:01 00:00:00\", \"XMP:DateTimeOriginal\": \"2024-06-15T09:45:30+02:00\"}]")
        XCTAssertEqual(xmp.captureDate, "2024-06-15"); XCTAssertEqual(xmp.captureTime, "09:45:30"); XCTAssertEqual(xmp.utcOffset, "+02:00")
        XCTAssertEqual(MetadataParsing.extractUtcOffset("2024:03:15 14:30:00-08:00"), "-08:00")
        XCTAssertNil(MetadataParsing.extractUtcOffset("2024-03-15Tあいうえおかき"))
        XCTAssertEqual(MetadataParsing.parseExifDatetime("2024:03:15 あいうえおかき").0, nil)
        XCTAssertEqual(MetadataParsing.parseXmpDatetime("2024-03-15Tあいうえおかき").0, nil)
    }

    func testKeywords() {
        XCTAssertEqual(MetadataParsing.extractKeywords(["IPTC:Keywords": ["Travel", "Japan", "travel"]]), ["travel", "japan"])
        XCTAssertEqual(MetadataParsing.extractKeywords(["XMP:Subject": "cats, dogs"]), ["cats", "dogs"])
    }
}
