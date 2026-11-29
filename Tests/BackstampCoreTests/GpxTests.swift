import XCTest
@testable import BackstampCore

final class GpxMatchingTests: XCTestCase {
    func testMatchToTrack() {
        XCTAssertNil(GpxMatching.matchToTrack([], targetUtcSecs: 50))
        let p = pts([(100, 37.0, -122.0)])
        XCTAssertEqual(GpxMatching.matchToTrack(p, targetUtcSecs: 100).map { [$0.lat, $0.lng] }, [37.0, -122.0])
        XCTAssertEqual(GpxMatching.matchToTrack(p, targetUtcSecs: 145).map { [$0.lat, $0.lng] }, [37.0, -122.0])
        XCTAssertNil(GpxMatching.matchToTrack(p, targetUtcSecs: 200))
        let mid = GpxMatching.matchToTrack(pts([(0, 0, 0), (100, 10, 10)]), targetUtcSecs: 50)
        XCTAssertCloseTo(mid?.lat, 5.0, 3)
        XCTAssertCloseTo(mid?.lng, 5.0, 3)
        let gap = GpxMatching.matchToTrack(pts([(0, 61.0, -142.0), (1680, 61.2, -142.2)]), targetUtcSecs: 840)
        XCTAssertCloseTo(gap?.lat, 61.1)
        XCTAssertCloseTo(gap?.lng, -142.1)
        let ends = pts([(100, 37.0, -122.0), (200, 37.1, -122.1)])
        XCTAssertNil(GpxMatching.matchToTrack(ends, targetUtcSecs: 30))
        XCTAssertEqual(GpxMatching.matchToTrack(ends, targetUtcSecs: 55)?.lat, 37.0)
        XCTAssertEqual(GpxMatching.matchToTrack(ends, targetUtcSecs: 255)?.lat, 37.1)
        XCTAssertNil(GpxMatching.matchToTrack(ends, targetUtcSecs: 265))
    }

    func testMatchToTracks() {
        let day1 = pts([(0, 61.0, -142.0), (100, 61.1, -142.1)])
        let day2 = pts([(10000, 62.0, -143.0), (10100, 62.1, -143.1)])
        XCTAssertNil(GpxMatching.matchToTracks([day1, day2], targetUtcSecs: 5000))
        let spans = GpxMatching.matchToTracks([pts([(0, 61.0, -142.0), (1000, 61.2, -142.2)]), day2], targetUtcSecs: 500)
        XCTAssertCloseTo(spans?.lat, 61.1)
        let sparse = pts([(0, 10.0, 10.0), (800, 11.0, 11.0)])
        let dense = pts([(395, 20.0, 20.0), (405, 20.1, 20.1)])
        XCTAssertCloseTo(GpxMatching.matchToTracks([sparse, dense], targetUtcSecs: 400)?.lat, 20.05, 3)
        XCTAssertNil(GpxMatching.matchToTracks([], targetUtcSecs: 100))
        XCTAssertNil(GpxMatching.matchToTracks([pts([(0, 1.0, 1.0)])], targetUtcSecs: 500))
    }

    func testCountMatches() {
        let track = pts([(0, 37.0, -122.0), (60, 37.1, -122.1)])
        let photos = [
            makePhoto("a", Metadata(captureDate: "1970-01-01", captureTime: "00:00:00", timezone: "UTC")),
            makePhoto("b", Metadata(captureDate: "1970-01-01", captureTime: "00:01:00", timezone: "UTC")),
            makePhoto("c", Metadata(captureDate: "1970-01-01", captureTime: "01:00:00", timezone: "UTC")),
        ]
        let r = GpxMatching.countMatches(photos, tracks: [track])
        XCTAssertEqual(r.total, 3)
        XCTAssertEqual(r.matching, 2)
        let skip = GpxMatching.countMatches([
            makePhoto("a", Metadata(captureDate: "1970-01-01", captureTime: "00:00:00")),
            makePhoto("b", Metadata(captureDate: "1970-01-01", captureTime: "00:00:00", timezone: "UTC")),
        ], tracks: [pts([(0, 37.0, -122.0)])])
        XCTAssertEqual(skip.total, 1)
        XCTAssertEqual(skip.matching, 1)
    }

    func testGpxParserFixture() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test-fixtures/bangalore-walk-2026-02-13.gpx")
        guard FileManager.default.fileExists(atPath: fixture.path) else { throw XCTSkip("fixture not present") }
        let points = try GpxParser.parse(path: fixture.path)
        XCTAssertGreaterThan(points.count, 1)
        XCTAssertTrue(zip(points, points.dropFirst()).allSatisfy { $0.timestamp <= $1.timestamp })
        XCTAssertTrue(points.allSatisfy { $0.lat > 12 && $0.lat < 14 && $0.lng > 77 && $0.lng < 78 }, "Bangalore coordinates expected")
        XCTAssertEqual(TimezoneLookup.shared.timezone(lat: points[0].lat, lng: points[0].lng), "Asia/Kolkata")
    }

    func testTimezoneLookup() {
        XCTAssertEqual(TimezoneLookup.shared.timezone(lat: 37.7749, lng: -122.4194), "America/Los_Angeles")
        XCTAssertEqual(TimezoneLookup.shared.timezone(lat: 39.7392, lng: -104.9903), "America/Denver")
        XCTAssertEqual(TimezoneLookup.shared.timezone(lat: 35.6762, lng: 139.6503), "Asia/Tokyo")
    }
}

final class TrackScrubTests: XCTestCase {
    func testNearestPointOnTrack() {
        XCTAssertNil(TrackScrub.nearestPointOnTrack([], cursorLat: 0, cursorLng: 0))
        let single = TrackScrub.nearestPointOnTrack(pts([(100, 37.0, -122.0)]), cursorLat: 37.0, cursorLng: -122.1)!
        XCTAssertEqual(single.lat, 37.0); XCTAssertEqual(single.lng, -122.0); XCTAssertEqual(single.timestampUtcSecs, 100)

        let seg = pts([(1000, 0, 0), (2000, 0, 1)])
        let mid = TrackScrub.nearestPointOnTrack(seg, cursorLat: 0.1, cursorLng: 0.5)!
        XCTAssertCloseTo(mid.lng, 0.5); XCTAssertCloseTo(mid.lat, 0); XCTAssertEqual(mid.timestampUtcSecs, 1500)
        let clamped = TrackScrub.nearestPointOnTrack(seg, cursorLat: 0, cursorLng: -0.5)!
        XCTAssertEqual(clamped.lng, 0); XCTAssertEqual(clamped.timestampUtcSecs, 1000)

        let l = TrackScrub.nearestPointOnTrack(pts([(0, 0, 0), (100, 0, 1), (200, 1, 1)]), cursorLat: 0.5, cursorLng: 1.01)!
        XCTAssertCloseTo(l.lng, 1); XCTAssertCloseTo(l.lat, 0.5); XCTAssertEqual(l.timestampUtcSecs, 150)

        let dup = TrackScrub.nearestPointOnTrack(pts([(1000, 0, 0), (2000, 0, 0)]), cursorLat: 0, cursorLng: 0.1)!
        XCTAssertEqual(dup.lng, 0); XCTAssertEqual(dup.timestampUtcSecs, 1000)
    }

    func testNearestPointOnTracks() {
        XCTAssertNil(TrackScrub.nearestPointOnTracks([("g1", [])], cursorLat: 0, cursorLng: 0))
        let snap = TrackScrub.nearestPointOnTracks([("far", pts([(0, 5, 5)])), ("near", pts([(1000, 0, 0), (2000, 0, 1)]))], cursorLat: 0.01, cursorLng: 0.5)!
        XCTAssertEqual(snap.gpxId, "near"); XCTAssertCloseTo(snap.lng, 0.5); XCTAssertEqual(snap.timestampUtcSecs, 1500)
    }

    func testBuildScrubChanges() {
        let snap = ScrubSnap(gpxId: "g", lat: 37.5, lng: -122.5, timestampUtcSecs: 1705348800)
        let tokyo = TrackScrub.buildScrubChanges([makePhoto("p1", Metadata(timezone: "Asia/Tokyo"))], snap: snap, gpxTimezone: "America/Los_Angeles")[0].changes
        XCTAssertEqual(tokyo, patch([.gpsLat: .number(37.5), .gpsLng: .number(-122.5), .captureDate: .text("2024-01-16"), .captureTime: .text("05:00:00"), .timezone: .text("Asia/Tokyo"), .utcOffset: .text("+09:00")]))
        let viaGpx = TrackScrub.buildScrubChanges([makePhoto("p1")], snap: snap, gpxTimezone: "America/Los_Angeles")[0].changes
        XCTAssertEqual(viaGpx.text(.captureDate), "2024-01-15"); XCTAssertEqual(viaGpx.text(.captureTime), "12:00:00")
        XCTAssertEqual(viaGpx.text(.timezone), "America/Los_Angeles"); XCTAssertEqual(viaGpx.text(.utcOffset), "-08:00")
        let viaUtc = TrackScrub.buildScrubChanges([makePhoto("p1")], snap: snap, gpxTimezone: nil)[0].changes
        XCTAssertEqual(viaUtc.text(.captureTime), "20:00:00"); XCTAssertEqual(viaUtc.text(.timezone), "UTC"); XCTAssertEqual(viaUtc.text(.utcOffset), "+00:00")
        let locOnly = TrackScrub.buildScrubChanges([makePhoto("p1")], snap: ScrubSnap(gpxId: "g", lat: 37.5, lng: -122.5, timestampUtcSecs: nil), gpxTimezone: "UTC")[0].changes
        XCTAssertEqual(locOnly, .coords(lat: 37.5, lng: -122.5))
    }

    func testPlanScrubApply() {
        let snap = ScrubSnap(gpxId: "g1", lat: 1, lng: 2, timestampUtcSecs: 1000)
        XCTAssertNil(TrackScrub.planScrubApply([makePhoto("p1")], snap: snap, gpxTimezone: nil).confirm)
        XCTAssertEqual(TrackScrub.planScrubApply([makePhoto("p1", Metadata(captureDate: "2024-01-01"))], snap: snap, gpxTimezone: nil).confirm,
                       ScrubConfirm(photoCount: 1, overwriteCount: 1, setsTime: true, fromTrack: true))
        XCTAssertEqual(TrackScrub.planScrubApply([makePhoto("p1", Metadata(gpsLat: 5, gpsLng: 6))], snap: snap, gpxTimezone: nil).confirm?.overwriteCount, 1)
        XCTAssertEqual(TrackScrub.planScrubApply([makePhoto("p1"), makePhoto("p2")], snap: snap, gpxTimezone: nil).confirm,
                       ScrubConfirm(photoCount: 2, overwriteCount: 0, setsTime: true, fromTrack: true))
        XCTAssertNil(TrackScrub.planScrubApply([makePhoto("p1", Metadata(captureDate: "2024-01-01"))], snap: ScrubSnap(gpxId: "g1", lat: 1, lng: 2, timestampUtcSecs: nil), gpxTimezone: nil).confirm)
        let free = TrackScrub.planScrubApply([makePhoto("p1"), makePhoto("p2")], snap: ScrubSnap(gpxId: nil, lat: 1, lng: 2, timestampUtcSecs: nil), gpxTimezone: nil)
        XCTAssertEqual(free.confirm, ScrubConfirm(photoCount: 2, overwriteCount: 0, setsTime: false, fromTrack: false))
        XCTAssertEqual(free.updates[0].changes, .coords(lat: 1, lng: 2))
    }

    func testConfirmMessages() {
        XCTAssertEqual(TrackScrub.confirmMessage(ScrubConfirm(photoCount: 1, overwriteCount: 1, setsTime: true, fromTrack: true)),
                       "This photo already has a time or location set. Replace it with this track point?")
        XCTAssertEqual(TrackScrub.confirmMessage(ScrubConfirm(photoCount: 3, overwriteCount: 0, setsTime: true, fromTrack: true)),
                       "Set the time and location of 3 photos to this track point?")
        XCTAssertEqual(TrackScrub.confirmMessage(ScrubConfirm(photoCount: 3, overwriteCount: 2, setsTime: true, fromTrack: true)),
                       "Set the time and location of 3 photos to this track point? 2 of them already have existing values that will be replaced.")
        XCTAssertEqual(TrackScrub.confirmMessage(ScrubConfirm(photoCount: 2, overwriteCount: 1, setsTime: false, fromTrack: true)),
                       "Set the location of 2 photos to this track point? 1 of them already has existing values that will be replaced.")
        XCTAssertEqual(TrackScrub.confirmMessage(ScrubConfirm(photoCount: 2, overwriteCount: 0, setsTime: false, fromTrack: false)),
                       "Set the location of 2 photos to this point?")
        XCTAssertEqual(TrackScrub.confirmMessage(ScrubConfirm(photoCount: 1, overwriteCount: 1, setsTime: false, fromTrack: false)),
                       "This photo already has a location set. Replace it with this point?")
    }
}
