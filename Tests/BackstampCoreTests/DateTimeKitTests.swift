import XCTest
@testable import BackstampCore

final class DateTimeKitTests: XCTestCase {
    typealias K = DateTimeKit

    func testUtcOffsetForResolvesSeasonalOffset() {
        XCTAssertEqual(K.utcOffsetFor(date: "2026-01-15", time: "12:00:00", zone: "America/Denver"), "-07:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-07-03", time: "12:00:00", zone: "America/Denver"), "-06:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-01-15", time: "12:00:00", zone: "America/Phoenix"), "-07:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-07-03", time: "12:00:00", zone: "America/Phoenix"), "-07:00")
    }

    func testUtcOffsetForTransitions() {
        XCTAssertEqual(K.utcOffsetFor(date: "2026-11-01", time: "01:00:00", zone: "America/Denver"), "-06:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-11-01", time: "15:00:00", zone: "America/Denver"), "-07:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-03-08", time: "01:00:00", zone: "America/Denver"), "-07:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-03-08", time: "15:00:00", zone: "America/Denver"), "-06:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-03-15", time: "12:00:00", zone: "Europe/Paris"), "+01:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-04-15", time: "12:00:00", zone: "Europe/Paris"), "+02:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-01-15", time: "12:00:00", zone: "Australia/Sydney"), "+11:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-07-15", time: "12:00:00", zone: "Australia/Sydney"), "+10:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-01-15", time: "12:00:00", zone: "Australia/Brisbane"), "+10:00")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-07-03", time: "12:00:00", zone: "Asia/Kolkata"), "+05:30")
        XCTAssertEqual(K.utcOffsetFor(date: "2026-07-03", time: nil, zone: "America/Denver"), "-06:00")
    }

    func testUtcOffsetForReturnsNilRatherThanUtc() {
        XCTAssertNil(K.utcOffsetFor(date: "2026-07-03", time: "12:00:00", zone: "Not/A/Timezone"))
        XCTAssertNil(K.utcOffsetFor(date: nil, time: "12:00:00", zone: "America/Denver"))
        XCTAssertNil(K.utcOffsetFor(date: "2026-07-03", time: "12:00:00", zone: nil))
    }

    func testZonedInstantDstEdges() {
        let ambiguous = K.zonedInstant(date: "2026-11-01", time: "01:30:00", zone: "America/Denver")!
        XCTAssertEqual(K.formatOffsetColon(minutes: ambiguous.offsetMinutes), "-06:00")
        XCTAssertEqual(K.wallClock(of: ambiguous.instant, in: ambiguous.zone).time, "01:30:00")

        let after = K.zonedInstant(date: "2026-11-01", time: "03:00:00", zone: "America/Denver")!
        XCTAssertEqual(K.formatOffsetColon(minutes: after.offsetMinutes), "-07:00")

        let gap = K.zonedInstant(date: "2026-03-08", time: "02:30:00", zone: "America/Denver")!
        XCTAssertEqual(K.formatOffsetColon(minutes: gap.offsetMinutes), "-06:00")
        XCTAssertEqual(K.wallClock(of: gap.instant, in: gap.zone).time, "03:30:00")

        let auckland = K.zonedInstant(date: "2026-04-05", time: "02:30:00", zone: "Pacific/Auckland")!
        XCTAssertEqual(K.formatOffsetColon(minutes: auckland.offsetMinutes), "+13:00")
    }

    func testToUtcSeconds() {
        XCTAssertEqual(K.toUtcSeconds(date: "2024-01-15", time: "12:00:00", zone: "America/Los_Angeles"), 1705348800)
        XCTAssertEqual(K.toUtcSeconds(date: "2024-07-15", time: "12:00:00", zone: "America/Los_Angeles"), 1721070000)
        XCTAssertEqual(K.toUtcSeconds(date: "2024-03-15", time: "09:00:00", zone: "Asia/Tokyo"), 1710460800)
        XCTAssertNil(K.toUtcSeconds(date: "2024-01-15", time: "12:00:00", zone: "Not/A/Timezone"))
    }

    func testShiftWallClock() {
        XCTAssertEqual(K.shiftWallClock(date: "2026-11-01", time: "23:30:00", zone: "America/Denver", hours: 1).map { [$0.date, $0.time] }, ["2026-11-02", "00:30:00"])
        XCTAssertEqual(K.shiftWallClock(date: "2026-11-02", time: "00:30:00", zone: "America/Denver", hours: -1).map { [$0.date, $0.time] }, ["2026-11-01", "23:30:00"])
        XCTAssertEqual(K.shiftWallClock(date: "2026-11-01", time: "23:00:00", zone: "Asia/Tokyo", hours: 2).map { [$0.date, $0.time] }, ["2026-11-02", "01:00:00"])
        XCTAssertEqual(K.shiftWallClock(date: "2026-11-02", time: "01:00:00", zone: "Pacific/Auckland", hours: -2).map { [$0.date, $0.time] }, ["2026-11-01", "23:00:00"])
        // 01:30 MDT + 1h lands on 01:30 MST — the same wall-clock hour repeats.
        XCTAssertEqual(K.shiftWallClock(date: "2026-11-01", time: "01:30:00", zone: "America/Denver", hours: 1).map { [$0.date, $0.time] }, ["2026-11-01", "01:30:00"])
        XCTAssertEqual(K.shiftWallClock(date: "2026-03-08", time: "01:30:00", zone: "America/Denver", hours: 1).map { [$0.date, $0.time] }, ["2026-03-08", "03:30:00"])
        XCTAssertEqual(K.shiftWallClock(date: "2026-06-15", time: "23:00:00", zone: nil, hours: 2).map { [$0.date, $0.time] }, ["2026-06-16", "01:00:00"])
    }

    func testDayKeyIn() {
        XCTAssertEqual(K.dayKeyIn(date: "2024-03-15", time: "09:00:00", utcOffset: "+09:00", workingZone: "America/New_York"), "2024-03-14")
        XCTAssertEqual(K.dayKeyIn(date: "2024-03-15", time: "09:00:00", utcOffset: "+09:00", workingZone: "Asia/Tokyo"), "2024-03-15")
        XCTAssertEqual(K.dayKeyIn(date: "2024-03-15", time: nil, utcOffset: "+09:00", workingZone: "America/New_York"), "2024-03-15")
        XCTAssertEqual(K.dayKeyIn(date: "2024-03-15", time: "09:00:00", utcOffset: nil, workingZone: "America/New_York"), "2024-03-15")
        XCTAssertEqual(K.dayKeyIn(date: "2024-03-15", time: "09:00:00", utcOffset: "+09:00", workingZone: "Not/A/Timezone"), "2024-03-15")
        XCTAssertEqual(K.dayKeyIn(date: nil, time: "09:00:00", utcOffset: "+09:00", workingZone: "UTC"), "no-date")
    }

    func testInstantFromStoredOffset() {
        XCTAssertEqual(K.instantFromStoredOffset(date: "2024-01-15", time: "12:00:00", utcOffset: "-08:00"), 1705348800000)
        XCTAssertNil(K.instantFromStoredOffset(date: "2024-01-15", time: nil, utcOffset: "-08:00"))
        XCTAssertNil(K.instantFromStoredOffset(date: "not-a-date", time: "12:00:00", utcOffset: "-08:00"))
        XCTAssertNil(K.instantFromStoredOffset(date: "2024-03-15", time: "not-a-time", utcOffset: "+00:00"))
    }

    func testResolveZoneOffsets() {
        let summer = K.resolveZoneOffsets(zones: ["America/Denver"], dates: [CaptureDate(date: "2026-07-03", time: "12:00:00")])
        XCTAssertEqual(summer["America/Denver"]!, ZoneOffsetLabel(abbr: "MDT", offset: "UTC−6"))
        let winter = K.resolveZoneOffsets(zones: ["America/Denver"], dates: [CaptureDate(date: "2026-01-15", time: "12:00:00")])
        XCTAssertEqual(winter["America/Denver"]!, ZoneOffsetLabel(abbr: "MST", offset: "UTC−7"))
        XCTAssertEqual(K.resolveZoneOffsets(zones: ["Asia/Kolkata"], dates: [CaptureDate(date: "2026-07-03", time: "12:00:00")])["Asia/Kolkata"]!?.offset, "UTC+5:30")

        let straddle = K.resolveZoneOffsets(zones: ["America/Denver", "Asia/Tokyo"], dates: [CaptureDate(date: "2026-01-15", time: "12:00:00"), CaptureDate(date: "2026-07-03", time: "12:00:00")])
        XCTAssertNil(straddle["America/Denver"]!)
        XCTAssertEqual(straddle["Asia/Tokyo"]!, ZoneOffsetLabel(abbr: nil, offset: "UTC+9"))

        let same = K.resolveZoneOffsets(zones: ["America/Denver"], dates: [CaptureDate(date: "2026-07-01", time: "09:00:00"), CaptureDate(date: "2026-07-03", time: "18:00:00")])
        XCTAssertEqual(same["America/Denver"]!, ZoneOffsetLabel(abbr: "MDT", offset: "UTC−6"))
        XCTAssertNil(K.resolveZoneOffsets(zones: ["America/Denver"], dates: [])["America/Denver"]!)
        XCTAssertNil(K.resolveZoneOffsets(zones: ["Not/A/Timezone"], dates: [CaptureDate(date: "2026-07-03", time: nil)])["Not/A/Timezone"]!)
    }

    func testFormatting() {
        XCTAssertEqual(K.formatZoneOffset(ZoneOffsetLabel(abbr: "MDT", offset: "UTC−6")), "MDT UTC−6")
        XCTAssertEqual(K.formatZoneOffset(ZoneOffsetLabel(abbr: nil, offset: "UTC+9")), "UTC+9")
        XCTAssertEqual(K.offsetToMinutes("+09:00"), 540)
        XCTAssertEqual(K.offsetToMinutes("-08:00"), -480)
        XCTAssertEqual(K.offsetToMinutes("+05:30"), 330)
        XCTAssertNil(K.offsetToMinutes("Z"))
        XCTAssertNil(K.offsetToMinutes("-8:00"))
        XCTAssertNil(K.offsetToMinutes("PST"))
        XCTAssertEqual(K.formatUtcOffset("-08:00"), "UTC−8")
        XCTAssertEqual(K.formatUtcOffset("+09:00"), "UTC+9")
        XCTAssertEqual(K.formatUtcOffset("+05:30"), "UTC+5:30")
        XCTAssertNil(K.formatUtcOffset("bogus"))
        XCTAssertEqual(K.formatDayKey("2024-01-01"), "Monday, January 1, 2024")
        XCTAssertEqual(K.formatDayKey("2024-03-15"), "Friday, March 15, 2024")
        XCTAssertEqual(K.formatDayKey("2024-12-31"), "Tuesday, December 31, 2024")
    }

    func testDistinctCaptureDates() {
        let photos = [
            makePhoto("a", Metadata(captureDate: "2026-07-03", captureTime: "12:00:00")),
            makePhoto("b", Metadata(captureDate: "2026-07-03", captureTime: "12:00:00")),
            makePhoto("c", Metadata(captureDate: "2026-07-04", captureTime: "12:00:00")),
            makePhoto("d", Metadata(captureTime: "12:00:00")),
        ]
        XCTAssertEqual(K.distinctCaptureDates(photos), [CaptureDate(date: "2026-07-03", time: "12:00:00"), CaptureDate(date: "2026-07-04", time: "12:00:00")])
        XCTAssertEqual(K.distinctCaptureDates([makePhoto("a", Metadata(captureDate: "2026-07-03")), makePhoto("b", Metadata(captureDate: "2026-07-03", captureTime: "12:00:00"))]).count, 2)
    }

    func testWallClockInZone() {
        XCTAssertEqual(K.wallClockInZone(date: "2026-08-03", time: "10:02:00", utcOffset: "-08:00", zone: "America/Los_Angeles").map { [$0.date, $0.time] }, ["2026-08-03", "11:02:00"])
        XCTAssertEqual(K.wallClockInZone(date: "2026-08-03", time: "10:02:00", utcOffset: "-08:00", zone: "America/Anchorage").map { [$0.date, $0.time] }, ["2026-08-03", "10:02:00"])
        XCTAssertEqual(K.wallClockInZone(date: "2026-08-03", time: "23:30:00", utcOffset: "-08:00", zone: "Asia/Tokyo").map { [$0.date, $0.time] }, ["2026-08-04", "16:30:00"])
        XCTAssertNil(K.wallClockInZone(date: "2026-08-03", time: "10:02:00", utcOffset: "-08:00", zone: "Not/AZone"))
        XCTAssertNil(K.wallClockInZone(date: "2026-08-03", time: "10:02:00", utcOffset: "PST", zone: "America/Anchorage"))
    }

    func testWallClockFromUtcSeconds() {
        let pst = K.wallClockFromUtcSeconds(1705348800, zone: "America/Los_Angeles")!
        XCTAssertEqual([pst.date, pst.time, pst.utcOffset], ["2024-01-15", "12:00:00", "-08:00"])
        let pdt = K.wallClockFromUtcSeconds(1721070000, zone: "America/Los_Angeles")!
        XCTAssertEqual([pdt.date, pdt.time, pdt.utcOffset], ["2024-07-15", "12:00:00", "-07:00"])
        let tokyo = K.wallClockFromUtcSeconds(1705348800, zone: "Asia/Tokyo")!
        XCTAssertEqual([tokyo.date, tokyo.time, tokyo.utcOffset], ["2024-01-16", "05:00:00", "+09:00"])
        let paris = K.wallClockFromUtcSeconds(1705348800, zone: "Europe/Paris")!
        XCTAssertEqual(K.toUtcSeconds(date: paris.date, time: paris.time, zone: "Europe/Paris"), 1705348800)
        XCTAssertNil(K.wallClockFromUtcSeconds(1705348800, zone: "Not/AZone"))
    }

    func testWithDerivedOffset() {
        let blank = Metadata()
        let gps = patch([.gpsLat: .number(1)])
        XCTAssertEqual(K.withDerivedOffset(current: blank, changes: gps), gps)
        XCTAssertEqual(
            K.withDerivedOffset(current: Metadata(timezone: "America/Denver"), changes: patch([.captureDate: .text("2026-07-03")])),
            patch([.captureDate: .text("2026-07-03"), .utcOffset: .text("-06:00")]))
        XCTAssertEqual(
            K.withDerivedOffset(current: blank, changes: patch([.timezone: .text("America/Denver")])),
            patch([.timezone: .text("America/Denver"), .utcOffset: nil]))
        let current = Metadata(captureDate: "2026-07-03", utcOffset: "-06:00", timezone: "America/Denver")
        XCTAssertEqual(K.withDerivedOffset(current: current, changes: patch([.timezone: nil])), patch([.timezone: nil, .utcOffset: nil]))
        let camera = Metadata(captureDate: "2026-07-03", utcOffset: "+09:00")
        let timeOnly = patch([.captureTime: .text("11:00:00")])
        XCTAssertEqual(K.withDerivedOffset(current: camera, changes: timeOnly), timeOnly)
    }

    func testParseTimeInput() {
        XCTAssertEqual(K.parseTimeInput("3pm"), "15:00:00")
        XCTAssertEqual(K.parseTimeInput("3:05 PM"), "15:05:00")
        XCTAssertEqual(K.parseTimeInput("12am"), "00:00:00")
        XCTAssertEqual(K.parseTimeInput("12pm"), "12:00:00")
        XCTAssertEqual(K.parseTimeInput("14:30"), "14:30:00")
        XCTAssertEqual(K.parseTimeInput("14:30:15"), "14:30:15")
        XCTAssertEqual(K.parseTimeInput("9"), "09:00:00")
        XCTAssertNil(K.parseTimeInput("25:00"))
        XCTAssertNil(K.parseTimeInput("13pm"))
        XCTAssertNil(K.parseTimeInput(""))
        XCTAssertNil(K.parseTimeInput("noon"))
        XCTAssertEqual(K.formatTimeDisplay("15:05:00"), "3:05 PM")
        XCTAssertEqual(K.formatTimeDisplay("00:30:00"), "12:30 AM")
    }

    func testFilteredTimezones() {
        XCTAssertEqual(filteredTimezones(search: "").map(\.value), workingTimezones.map(\.value))
        XCTAssertEqual(filteredTimezones(search: "mountain").map(\.value), ["America/Denver"])
        XCTAssertTrue(filteredTimezones(search: "boise").contains { $0.value == "America/Boise" })
        XCTAssertTrue(filteredTimezones(search: "los angeles").contains { $0.value == "America/Los_Angeles" })
    }

    func testFormatSnapTime() {
        XCTAssertTrue(K.formatSnapTime(utcSecs: 1705348800, timezone: "America/Los_Angeles").contains("Jan 15"))
        XCTAssertTrue(K.formatSnapTime(utcSecs: 1705348800, timezone: "America/Los_Angeles").contains("12:00:00 PM"))
        XCTAssertTrue(K.formatSnapTime(utcSecs: 1705348800, timezone: nil).contains("8:00:00 PM"))
        XCTAssertTrue(K.formatSnapTime(utcSecs: 1705348800, timezone: "Not/AZone").contains("8:00:00 PM"))
    }
}
