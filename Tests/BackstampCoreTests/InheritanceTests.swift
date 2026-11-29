import XCTest
@testable import BackstampCore

final class InheritanceTests: XCTestCase {
    func settings(timestamp: (Bool?, GapMode?) = (nil, nil), location: (Bool?, GapMode?) = (nil, nil), camera: (Bool?, GapMode?) = (nil, nil)) -> DropSettings {
        var s = DropSettings.default
        if let e = timestamp.0 { s.timestamp.enabled = e }; if let m = timestamp.1 { s.timestamp.gapMode = m }
        if let e = location.0 { s.location.enabled = e }; if let m = location.1 { s.location.gapMode = m }
        if let e = camera.0 { s.camera.enabled = e }; if let m = camera.1 { s.camera.gapMode = m }
        return s
    }

    func gap(_ before: String?, _ after: String?, _ day: String) -> DropTarget {
        .gap(GapTarget(beforeId: before, afterId: after, dayKey: day))
    }

    func testPhotoDrop() {
        let target = makePhoto("t", Metadata(captureDate: "2024-03-15", captureTime: "10:30:00", gpsLat: 37.7, gpsLng: -122.4, cameraMake: "Canon", cameraModel: "EOS R5", lens: "RF 50mm", filmVendor: "Kodak", filmType: "Portra 400"))
        let changes = Inheritance.computeInheritance(draggingPhotos: [makePhoto("a"), makePhoto("b")], target: .photo(photoId: "t"), targetPhoto: target, neighborBefore: nil, neighborAfter: nil)
        XCTAssertEqual(changes.count, 2)
        for id in ["a", "b"] {
            XCTAssertEqual(changes[id]?.text(.captureDate), "2024-03-15")
            XCTAssertEqual(changes[id]?.text(.captureTime), "10:30:00")
            XCTAssertEqual(changes[id]?.number(.gpsLat), 37.7)
            XCTAssertEqual(changes[id]?.text(.cameraMake), "Canon")
            XCTAssertEqual(changes[id]?.text(.filmType), "Portra 400")
        }

        let master = makePhoto("t", Metadata(captureDate: "2024-03-15", captureTime: "10:30:00"))
        let keep = Inheritance.computeInheritance(draggingPhotos: [makePhoto("a", Metadata(captureDate: "2024-01-01", cameraMake: "Nikon", cameraModel: "F3"))], target: .photo(photoId: "t"), targetPhoto: master, neighborBefore: nil, neighborAfter: nil)
        XCTAssertEqual(keep["a"]?.text(.captureDate), "2024-03-15")
        XCTAssertFalse(keep["a"]!.contains(.cameraMake))
        XCTAssertFalse(keep["a"]!.contains(.cameraModel))
        let gps = Inheritance.computeInheritance(draggingPhotos: [makePhoto("a", Metadata(gpsLat: 37.7, gpsLng: -122.4))], target: .photo(photoId: "t"), targetPhoto: master, neighborBefore: nil, neighborAfter: nil)
        XCTAssertFalse(gps["a"]!.contains(.gpsLat))

        let disabled = Inheritance.computeInheritance(draggingPhotos: [makePhoto("a")], target: .photo(photoId: "t"), targetPhoto: makePhoto("t", Metadata(captureDate: "2024-03-15", captureTime: "10:30:00", gpsLat: 37.7, gpsLng: -122.4, cameraMake: "Canon")), neighborBefore: nil, neighborAfter: nil, settings: settings(timestamp: (false, nil), camera: (false, nil)))
        XCTAssertFalse(disabled["a"]!.contains(.captureDate))
        XCTAssertFalse(disabled["a"]!.contains(.cameraMake))
        XCTAssertEqual(disabled["a"]?.number(.gpsLat), 37.7)
        XCTAssertTrue(Inheritance.computeInheritance(draggingPhotos: [makePhoto("a")], target: .photo(photoId: "t"), targetPhoto: nil, neighborBefore: nil, neighborAfter: nil).isEmpty)
    }

    func testNoDateAndBareNeighbors() {
        let c = Inheritance.computeInheritance(draggingPhotos: [makePhoto("a", Metadata(captureDate: "2024-01-01", captureTime: "08:00:00"))], target: gap(nil, nil, "no-date"), targetPhoto: nil, neighborBefore: nil, neighborAfter: nil)
        XCTAssertEqual(c["a"]?[.captureDate], .some(nil))
        XCTAssertEqual(c["a"]?[.captureTime], .some(nil))

        let before = makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00"))
        let after = makePhoto("a", Metadata(captureDate: "2024-03-15", captureTime: "12:00:00"))
        let x = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x", Metadata(gpsLat: 37.7, gpsLng: -122.4))], target: gap("b", "a", "2024-03-15"), targetPhoto: nil, neighborBefore: before, neighborAfter: after)
        XCTAssertFalse(x["x"]!.contains(.gpsLat))
        let cam = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x", Metadata(cameraMake: "Nikon", cameraModel: "F3"))], target: gap("b", nil, "2024-03-15"), targetPhoto: nil, neighborBefore: before, neighborAfter: nil)
        XCTAssertFalse(cam["x"]!.contains(.cameraMake))
    }

    func testGapBetweenDated() {
        let before = makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00"))
        let after = makePhoto("a", Metadata(captureDate: "2024-03-15", captureTime: "12:00:00"))
        let c = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap("b", "a", "2024-03-15"), targetPhoto: nil, neighborBefore: before, neighborAfter: after)
        XCTAssertEqual(c["x"]?.text(.captureDate), "2024-03-15")
        XCTAssertEqual(c["x"]?.text(.captureTime), "11:00:00")

        let b2 = makePhoto("b", Metadata(captureDate: "2024-01-14", captureTime: "22:00:00", utcOffset: "-08:00"))
        let a2 = makePhoto("a", Metadata(captureDate: "2024-01-15", captureTime: "02:00:00", utcOffset: "-08:00"))
        let mid = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap("b", "a", "2024-01-15"), targetPhoto: nil, neighborBefore: b2, neighborAfter: a2)
        XCTAssertEqual(mid["x"]?.text(.captureDate), "2024-01-15")
        XCTAssertEqual(mid["x"]?.text(.captureTime), "00:00:00")
        XCTAssertEqual(mid["x"]?.text(.utcOffset), "-08:00")

        let b3 = makePhoto("b", Metadata(captureDate: "2024-02-15", captureTime: "21:00:00", utcOffset: "-08:00"))
        let a3 = makePhoto("a", Metadata(captureDate: "2024-02-16", captureTime: "01:00:00", utcOffset: "-08:00"))
        let off = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap("b", "a", "2024-02-16"), targetPhoto: nil, neighborBefore: b3, neighborAfter: a3)
        XCTAssertEqual(off["x"]?.text(.captureDate), "2024-02-15")
        XCTAssertEqual(off["x"]?.text(.captureTime), "23:00:00")

        let g = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap("b", "a", "2024-03-15"), targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(gpsLat: 0, gpsLng: 0)), neighborAfter: makePhoto("a", Metadata(gpsLat: 2, gpsLng: 4)))
        XCTAssertCloseTo(g["x"]?.number(.gpsLat), 1)
        XCTAssertCloseTo(g["x"]?.number(.gpsLng), 2)
    }

    func testAdoptModes() {
        let before = makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00", utcOffset: "-08:00", timezone: "America/Los_Angeles", gpsLat: 10, gpsLng: 20, cameraMake: "Nikon", cameraModel: "Z9"))
        let after = makePhoto("a", Metadata(captureDate: "2024-03-15", captureTime: "12:00:00", utcOffset: "-08:00", timezone: "America/Los_Angeles", gpsLat: 30, gpsLng: 40, cameraMake: "Canon", cameraModel: "R5"))
        let target = gap("b", "a", "2024-03-15")

        let adoptBefore = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x"), makePhoto("y")], target: target, targetPhoto: nil, neighborBefore: before, neighborAfter: after, settings: settings(timestamp: (nil, .before), location: (nil, .before), camera: (nil, .before)))
        for id in ["x", "y"] {
            XCTAssertEqual(adoptBefore[id]?.text(.captureTime), "10:00:00")
            XCTAssertEqual(adoptBefore[id]?.number(.gpsLat), 10)
            XCTAssertEqual(adoptBefore[id]?.text(.cameraMake), "Nikon")
        }
        let adoptAfter = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: target, targetPhoto: nil, neighborBefore: before, neighborAfter: after, settings: settings(timestamp: (nil, .after), location: (nil, .after), camera: (nil, .after)))
        XCTAssertEqual(adoptAfter["x"]?.text(.captureTime), "12:00:00")
        XCTAssertEqual(adoptAfter["x"]?.number(.gpsLat), 30)
        XCTAssertEqual(adoptAfter["x"]?.text(.cameraMake), "Canon")

        let bare = makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00"))
        let fallback = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: target, targetPhoto: nil, neighborBefore: bare, neighborAfter: after, settings: settings(location: (nil, .before), camera: (nil, .before)))
        XCTAssertEqual(fallback["x"]?.number(.gpsLat), 30)
        XCTAssertEqual(fallback["x"]?.text(.cameraMake), "Canon")

        let edge = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap("b", nil, "2024-03-15"), targetPhoto: nil, neighborBefore: before, neighborAfter: nil, settings: settings(timestamp: (nil, .after), camera: (nil, .after)))
        XCTAssertEqual(edge["x"]?.text(.captureTime), "10:00:00")
        XCTAssertEqual(edge["x"]?.text(.cameraMake), "Nikon")

        let none = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: target, targetPhoto: nil, neighborBefore: before, neighborAfter: after, settings: settings(timestamp: (false, nil), location: (false, nil), camera: (false, nil)))
        XCTAssertEqual(none["x"], MetadataPatch())

        let conflict = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: target, targetPhoto: nil, neighborBefore: before, neighborAfter: after, settings: settings(camera: (nil, .after)))
        XCTAssertEqual(conflict["x"]?.text(.cameraMake), "Canon")
        XCTAssertEqual(conflict["x"]?.text(.cameraModel), "R5")
    }

    func testEdgesAndStagger() {
        let start = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap(nil, "a", "2024-03-15"), targetPhoto: nil, neighborBefore: nil, neighborAfter: makePhoto("a", Metadata(captureTime: "10:00:00")))
        XCTAssertEqual(start["x"]?.text(.captureDate), "2024-03-15")
        XCTAssertEqual(start["x"]?.text(.captureTime), "09:59:00")
        let end = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap("b", nil, "2024-03-15"), targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00")), neighborAfter: nil)
        XCTAssertEqual(end["x"]?.text(.captureTime), "10:01:00")
        let none = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap(nil, nil, "2024-03-15"), targetPhoto: nil, neighborBefore: nil, neighborAfter: nil)
        XCTAssertEqual(none["x"]?.text(.captureDate), "2024-03-15")
        XCTAssertEqual(none["x"]?[.captureTime], .some(nil))

        let multi = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x"), makePhoto("y"), makePhoto("z")], target: gap("b", "a", "2024-03-15"), targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureDate: "2024-03-15", captureTime: "10:00:00")), neighborAfter: makePhoto("a", Metadata(captureDate: "2024-03-15", captureTime: "10:03:00")))
        XCTAssertEqual(multi["x"]?.text(.captureTime), "10:00:45")
        XCTAssertEqual(multi["y"]?.text(.captureTime), "10:01:30")
        XCTAssertEqual(multi["z"]?.text(.captureTime), "10:02:15")
        let stagger = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x"), makePhoto("y")], target: gap("b", nil, "2024-03-15"), targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00")), neighborAfter: nil)
        XCTAssertEqual(stagger["x"]?.text(.captureTime), "10:01:00")
        XCTAssertEqual(stagger["y"]?.text(.captureTime), "10:02:00")
    }

    func testCameraAndTimezoneDefaults() {
        let t = gap("b", "a", "2024-03-15")
        let same = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00", cameraMake: "Nikon", cameraModel: "Z9", lens: "50mm")), neighborAfter: makePhoto("a", Metadata(captureTime: "12:00:00", cameraMake: "Nikon", cameraModel: "Z9", lens: "50mm")))
        XCTAssertEqual(same["x"]?.text(.cameraModel), "Z9")
        let leftOnly = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(cameraMake: "Leica", cameraModel: "M6")), neighborAfter: makePhoto("a", Metadata(captureTime: "12:00:00")))
        XCTAssertEqual(leftOnly["x"]?.text(.cameraModel), "M6")
        let rightOnly = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00")), neighborAfter: makePhoto("a", Metadata(cameraMake: "Sony", cameraModel: "A7 IV")))
        XCTAssertEqual(rightOnly["x"]?.text(.cameraMake), "Sony")
        let neither = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00")), neighborAfter: makePhoto("a", Metadata(captureTime: "12:00:00")))
        XCTAssertFalse(neither["x"]!.contains(.cameraMake))
        let differ = Inheritance.computeInheritance(draggingPhotos: [makePhoto("x"), makePhoto("y")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(cameraMake: "Canon", filmVendor: "Kodak", filmType: "Portra 400")), neighborAfter: makePhoto("a", Metadata(cameraMake: "Fujifilm", filmVendor: "Fujifilm", filmType: "Velvia 50")))
        XCTAssertEqual(differ["y"]?.text(.filmType), "Portra 400")

        XCTAssertEqual(Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00", timezone: "America/New_York")), neighborAfter: makePhoto("a", Metadata(captureTime: "12:00:00", timezone: "Europe/Paris")))["x"]?.text(.timezone), "America/New_York")
        XCTAssertEqual(Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00")), neighborAfter: makePhoto("a", Metadata(captureTime: "12:00:00", timezone: "Asia/Tokyo")))["x"]?.text(.timezone), "Asia/Tokyo")
        XCTAssertFalse(Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: t, targetPhoto: nil, neighborBefore: makePhoto("b", Metadata(captureTime: "10:00:00")), neighborAfter: makePhoto("a", Metadata(captureTime: "12:00:00")))["x"]!.contains(.timezone))
        XCTAssertEqual(Inheritance.computeInheritance(draggingPhotos: [makePhoto("x")], target: gap(nil, "a", "2024-03-15"), targetPhoto: nil, neighborBefore: nil, neighborAfter: makePhoto("a", Metadata(captureTime: "10:00:00", timezone: "Pacific/Auckland")))["x"]?.text(.timezone), "Pacific/Auckland")
    }

    func testDropSettingsParsing() {
        XCTAssertEqual(DropSettings.parse(nil), .default)
        XCTAssertEqual(DropSettings.parse(""), .default)
        XCTAssertEqual(DropSettings.parse("not json"), .default)
        XCTAssertEqual(DropSettings.parse("[1,2]"), .default)
        let s = DropSettings(timestamp: GroupSetting(enabled: false, gapMode: .before), location: GroupSetting(enabled: true, gapMode: .after), camera: GroupSetting(enabled: false, gapMode: .after))
        XCTAssertEqual(DropSettings.parse(s.serialized()), s)
        let partial = DropSettings.parse("{\"timestamp\":{\"enabled\":false}}")
        XCTAssertFalse(partial.timestamp.enabled)
        XCTAssertEqual(partial.timestamp.gapMode, .interpolate)
        XCTAssertEqual(partial.location, DropSettings.default.location)
        XCTAssertEqual(DropSettings.parse("{\"camera\":{\"enabled\":true,\"gapMode\":\"interpolate\"}}").camera.gapMode, .before)
    }

    func testExtractCameraData() {
        XCTAssertNil(Inheritance.extractCameraData(makePhoto("x")))
        XCTAssertNil(Inheritance.extractCameraData(nil))
        let d = Inheritance.extractCameraData(makePhoto("x", Metadata(cameraMake: "Leica")))
        XCTAssertEqual(d?.cameraMake, "Leica")
        XCTAssertNil(d?.cameraModel)
    }
}
