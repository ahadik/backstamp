import XCTest
@testable import BackstampCore

final class SelectorsTests: XCTestCase {
    let tz = "America/New_York"

    func testGroupingBasics() {
        XCTAssertEqual(Selectors.groupPhotosByDay([], workingTimezone: tz).count, 0)
        let blocks = Selectors.groupPhotosByDay([makePhoto("a")], workingTimezone: tz)
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks[0].dateKey, "no-date")
        XCTAssertEqual(blocks[0].label, "No Date")

        let grouped = Selectors.groupPhotosByDay([
            makePhoto("a", Metadata(captureDate: "2024-03-15")),
            makePhoto("b", Metadata(captureDate: "2024-03-16")),
            makePhoto("c", Metadata(captureDate: "2024-03-15")),
        ], workingTimezone: tz)
        XCTAssertEqual(grouped.map(\.dateKey), ["2024-03-15", "2024-03-16"])
        XCTAssertEqual(Set(grouped[0].photos.map(\.id)), ["a", "c"])

        let withNoDate = Selectors.groupPhotosByDay([makePhoto("a", Metadata(captureDate: "2024-01-01")), makePhoto("b")], workingTimezone: tz)
        XCTAssertEqual(withNoDate.map(\.dateKey), ["no-date", "2024-01-01"])

        let keys = Selectors.groupPhotosByDay([
            makePhoto("c", Metadata(captureDate: "2024-03-20")),
            makePhoto("a", Metadata(captureDate: "2024-03-10")),
            makePhoto("b", Metadata(captureDate: "2024-03-15")),
        ], workingTimezone: tz).map(\.dateKey)
        XCTAssertEqual(keys, ["2024-03-10", "2024-03-15", "2024-03-20"])
    }

    func testOrderingWithinBlock() {
        let byTime = Selectors.groupPhotosByDay([
            makePhoto("late", Metadata(captureDate: "2024-03-15", captureTime: "14:00:00")),
            makePhoto("early", Metadata(captureDate: "2024-03-15", captureTime: "08:00:00")),
        ], workingTimezone: tz)[0]
        XCTAssertEqual(byTime.photos.map(\.id), ["early", "late"])

        let nullAfter = Selectors.groupPhotosByDay([
            makePhoto("notime", Metadata(captureDate: "2024-03-15")),
            makePhoto("hastime", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")),
        ], workingTimezone: tz)[0]
        XCTAssertEqual(nullAfter.photos.map(\.id), ["hastime", "notime"])

        let tie = Selectors.groupPhotosByDay([
            makePhoto("z_photo", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")),
            makePhoto("a_photo", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")),
        ], workingTimezone: tz)[0]
        XCTAssertEqual(tie.photos.map(\.id), ["a_photo", "z_photo"])

        let utc = Selectors.groupPhotosByDay([
            makePhoto("second", Metadata(captureDate: "2024-03-16", captureTime: "02:00:00", utcOffset: "+00:00")),
            makePhoto("first", Metadata(captureDate: "2024-03-15", captureTime: "20:00:00", utcOffset: "-05:00")),
        ], workingTimezone: "America/New_York")[0]
        XCTAssertEqual(utc.photos.map(\.id), ["first", "second"])

        let shifted = Selectors.groupPhotosByDay([makePhoto("s", Metadata(captureDate: "2024-03-16", captureTime: "02:00:00", utcOffset: "+00:00"))], workingTimezone: "America/New_York")
        XCTAssertEqual(shifted[0].dateKey, "2024-03-15")
        XCTAssertTrue(Selectors.groupPhotosByDay([makePhoto("a", Metadata(captureDate: "2024-03-15"))], workingTimezone: tz)[0].label.contains("Friday"))
    }

    func testFlatOrderedIds() {
        let blocks = Selectors.groupPhotosByDay([
            makePhoto("a", Metadata(captureDate: "2024-03-15", captureTime: "08:00:00")),
            makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")),
            makePhoto("c", Metadata(captureDate: "2024-03-16")),
        ], workingTimezone: tz)
        XCTAssertEqual(Selectors.flatOrderedIds(blocks), ["a", "b", "c"])
        let noDateFirst = Selectors.groupPhotosByDay([makePhoto("dated", Metadata(captureDate: "2024-01-01")), makePhoto("nodated")], workingTimezone: tz)
        XCTAssertEqual(Selectors.flatOrderedIds(noDateFirst)[0], "nodated")
    }

    func testDateKey() {
        XCTAssertEqual(Selectors.dateKey(for: makePhoto("p"), workingTimezone: "UTC"), "no-date")
        XCTAssertEqual(Selectors.dateKey(for: makePhoto("p", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")), workingTimezone: tz), "2024-03-15")
        XCTAssertEqual(Selectors.dateKey(for: makePhoto("p", Metadata(captureDate: "2024-03-15", utcOffset: "+09:00")), workingTimezone: tz), "2024-03-15")
        XCTAssertEqual(Selectors.dateKey(for: makePhoto("p", Metadata(captureDate: "2024-03-14", captureTime: "22:00:00", utcOffset: "-05:00")), workingTimezone: "Asia/Tokyo"), "2024-03-15")
        XCTAssertEqual(Selectors.dateKey(for: makePhoto("p", Metadata(captureDate: "2024-03-15", captureTime: "01:00:00", utcOffset: "+09:00")), workingTimezone: tz), "2024-03-14")
        XCTAssertEqual(Selectors.dateKey(for: makePhoto("p", Metadata(captureDate: "2024-03-15", captureTime: "not-a-time", utcOffset: "+00:00")), workingTimezone: "UTC"), "2024-03-15")
    }

    func testFilters() {
        XCTAssertFalse(PhotoFilters.empty.isActive)
        XCTAssertFalse(PhotoFilters(cameras: []).isActive)
        XCTAssertTrue(PhotoFilters(dateAfter: "2024-01-01").isActive)
        XCTAssertTrue(PhotoFilters(cameras: [Selectors.noCameraKey]).isActive)

        let photos = [
            makePhoto("a", Metadata(captureDate: "2024-03-14", cameraMake: "Canon", cameraModel: "EOS R5")),
            makePhoto("b", Metadata(captureDate: "2024-03-15", cameraMake: "Nikon")),
            makePhoto("c", Metadata(captureDate: "2024-03-16")),
            makePhoto("d"),
        ]
        XCTAssertEqual(Selectors.filterPhotos(photos, filters: PhotoFilters(dateAfter: "2024-03-15"), workingTimezone: tz).map(\.id), ["b", "c"])
        XCTAssertEqual(Selectors.filterPhotos(photos, filters: PhotoFilters(dateBefore: "2024-03-15"), workingTimezone: tz).map(\.id), ["a", "b"])
        XCTAssertEqual(Selectors.filterPhotos(photos, filters: PhotoFilters(dateAfter: "2024-03-15", dateBefore: "2024-03-15"), workingTimezone: tz).map(\.id), ["b"])
        let key = Selectors.cameraKey(of: photos[0].currentMetadata)
        XCTAssertEqual(Selectors.filterPhotos(photos, filters: PhotoFilters(cameras: [key]), workingTimezone: tz).map(\.id), ["a"])
        XCTAssertEqual(Selectors.filterPhotos(photos, filters: PhotoFilters(cameras: [Selectors.noCameraKey]), workingTimezone: tz).map(\.id), ["c", "d"])
        XCTAssertEqual(Selectors.filterPhotos(photos, filters: PhotoFilters(dateAfter: "2024-03-16", cameras: [Selectors.noCameraKey]), workingTimezone: tz).map(\.id), ["c"])

        let makeOnly = makePhoto("m1", Metadata(cameraMake: "Canon"))
        let modelOnly = makePhoto("m2", Metadata(cameraModel: "Canon"))
        XCTAssertEqual(Selectors.filterPhotos([makeOnly, modelOnly], filters: PhotoFilters(cameras: [Selectors.cameraKey(of: makeOnly.currentMetadata)]), workingTimezone: tz).map(\.id), ["m1"])
    }

    func testCameraOptionsAndDateRange() {
        let options = Selectors.cameraOptions(from: [
            makePhoto("a", Metadata(cameraMake: "Nikon", cameraModel: "F3")),
            makePhoto("b", Metadata(cameraMake: "Canon", cameraModel: "EOS R5")),
            makePhoto("c", Metadata(cameraMake: "Canon", cameraModel: "EOS R5")),
        ])
        XCTAssertEqual(options.map { "\($0.label):\($0.count)" }, ["Canon EOS R5:2", "Nikon F3:1"])
        let last = Selectors.cameraOptions(from: [makePhoto("a"), makePhoto("b", Metadata(cameraMake: "Zeiss"))])
        XCTAssertEqual(last.map(\.label), ["Zeiss", "No camera"])
        XCTAssertEqual(last[1].key, Selectors.noCameraKey)
        XCTAssertTrue(Selectors.cameraOptions(from: []).isEmpty)

        let range = Selectors.photoDateRange([makePhoto("a", Metadata(captureDate: "2024-03-15")), makePhoto("b", Metadata(captureDate: "2024-01-02")), makePhoto("c")], workingTimezone: tz)
        XCTAssertEqual(range?.min, "2024-01-02")
        XCTAssertEqual(range?.max, "2024-03-15")
        XCTAssertNil(Selectors.photoDateRange([makePhoto("a")], workingTimezone: tz))
    }

    func testDeriveFieldValue() {
        XCTAssertEqual(InspectorUtils.deriveFieldValue([], { $0.captureDate }), .none)
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a"), makePhoto("b")], { $0.captureDate }), .none)
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(captureDate: "2024-03-15"))], { $0.captureDate }), .value("2024-03-15"))
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(cameraMake: "Nikon F3")), makePhoto("b", Metadata(cameraMake: "Nikon F3"))], { $0.cameraMake }), .value("Nikon F3"))
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(cameraMake: "Nikon F3")), makePhoto("b", Metadata(cameraMake: "Canon AE-1"))], { $0.cameraMake }), .multiple)
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(filmVendor: "Kodak")), makePhoto("b"), makePhoto("c", Metadata(filmVendor: "Kodak"))], { $0.filmVendor }), .multiple)
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a"), makePhoto("b", Metadata(timezone: "Asia/Tokyo"))], { $0.timezone }), .multiple)
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(gpsLat: 35.6762)), makePhoto("b", Metadata(gpsLat: 35.6762))], { $0.gpsLat }), .value(35.6762))
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(gpsLat: 35.6762)), makePhoto("b", Metadata(gpsLat: 48.8566))], { $0.gpsLat }), .multiple)
        XCTAssertEqual(InspectorUtils.deriveFieldValue([makePhoto("a", Metadata(gpsLat: 0)), makePhoto("b", Metadata(gpsLat: 0))], { $0.gpsLat }), .value(0))
    }

    func testSelectedPhotosInGridOrder() {
        let photos = [
            makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")),
            makePhoto("a", Metadata(captureDate: "2024-03-15", captureTime: "08:00:00")),
            makePhoto("c"),
        ]
        XCTAssertEqual(Selectors.selectedPhotosInGridOrder(photos, selectedIds: ["a", "b", "c"], filters: .empty, workingTimezone: tz).map(\.id), ["c", "a", "b"])
        XCTAssertEqual(Selectors.clampIndex(5, length: 3), 2)
        XCTAssertEqual(Selectors.clampIndex(-1, length: 3), 0)
        XCTAssertEqual(Selectors.clampIndex(1, length: 0), 0)
    }
}
