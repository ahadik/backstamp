import Foundation

/// A wall-clock date + optional time pair, as fed to `resolveZoneOffsets`.
public struct CaptureDate: Hashable, Sendable {
    public var date: String
    public var time: String?
    public init(date: String, time: String?) { self.date = date; self.time = time }
}

public struct ZonedInstant: Sendable {
    public var instant: Date
    public var zone: TimeZone
    /// Offset in minutes east of UTC at `instant`.
    public var offsetMinutes: Int { zone.secondsFromGMT(for: instant) / 60 }
}

public struct ZoneOffsetLabel: Hashable, Sendable {
    /// Zone abbreviation for the instant, e.g. "MDT" — or nil for zones where the
    /// system has no real abbreviation and just echoes the offset ("GMT+9").
    public var abbr: String?
    /// Offset for display, e.g. "UTC−6" or "UTC+5:30".
    public var offset: String
}

/// The single place in the app that knows how timezones work.
///
/// Photos carry a wall-clock date + time (what the camera showed) plus an IANA
/// zone name. The UTC offset is always *derived* from those three at the moment
/// it's needed — never stored as the source of truth, because a zone's offset
/// depends on the instant (DST). `utcOffset` in the DB is a frozen snapshot of
/// that derivation, written to EXIF; it is not authoritative.
public enum DateTimeKit {
    static let defaultTime = "00:00:00"
    static let dayMillis: Int64 = 24 * 60 * 60 * 1000
    public static let utc = TimeZone(identifier: "UTC")!
    public static let displayLocale = Locale(identifier: "en_US")

    // MARK: Parsing -----------------------------------------------------------

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return leap ? 29 : 28
        default: return 0
        }
    }

    /// Strict "YYYY-MM-DD" → (year, month, day), nil if malformed or impossible.
    public static func parseDate(_ s: String) -> (year: Int, month: Int, day: Int)? {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
        guard (1...12).contains(m), d >= 1, d <= daysIn(month: m, year: y) else { return nil }
        return (y, m, d)
    }

    /// "HH:MM", "HH:MM:SS" or "HH:MM:SS.fff" → (h, m, s, ms); nil if malformed.
    public static func parseTime(_ s: String) -> (hour: Int, minute: Int, second: Int, millis: Int)? {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              parts[0].count == 2, parts[1].count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        var sec = 0
        var ms = 0
        if parts.count == 3 {
            let secParts = parts[2].split(separator: ".", omittingEmptySubsequences: false)
            guard secParts.count == 1 || secParts.count == 2, secParts[0].count == 2, let sv = Int(secParts[0]) else { return nil }
            sec = sv
            if secParts.count == 2 {
                let frac = String(secParts[1].prefix(3))
                guard !frac.isEmpty, let f = Int(frac) else { return nil }
                ms = f * Int(pow(10.0, Double(3 - frac.count)))
            }
        }
        guard (0...23).contains(h), (0...59).contains(m), (0...59).contains(sec) else { return nil }
        return (h, m, sec, ms)
    }

    /// Epoch days for a proleptic Gregorian civil date (Howard Hinnant's algorithm).
    static func daysFromCivil(_ y: Int, _ m: Int, _ d: Int) -> Int64 {
        let y2 = m <= 2 ? y - 1 : y
        let era = (y2 >= 0 ? y2 : y2 - 399) / 400
        let yoe = y2 - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return Int64(era) * 146097 + Int64(doe) - 719468
    }

    static func civilFromDays(_ z0: Int64) -> (Int, Int, Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (Int(m <= 2 ? y + 1 : y), Int(m), Int(d))
    }

    /// Wall-clock fields as a plain millisecond count, free of any zone (i.e. read as UTC).
    public static func wallMillis(date: String, time: String?) -> Int64? {
        guard let d = parseDate(date), let t = parseTime(time ?? defaultTime) else { return nil }
        let days = daysFromCivil(d.year, d.month, d.day)
        return days * dayMillis + Int64(t.hour) * 3_600_000 + Int64(t.minute) * 60_000 + Int64(t.second) * 1000 + Int64(t.millis)
    }

    /// Wall-clock fields of a UTC millisecond count, as if read in UTC.
    public static func wallFields(ofMillis ms: Int64) -> (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) {
        let days = ms >= 0 ? ms / dayMillis : -((-ms + dayMillis - 1) / dayMillis)
        let rem = ms - days * dayMillis
        let (y, mo, d) = civilFromDays(days)
        let secs = Int(rem / 1000)
        return (y, mo, d, secs / 3600, (secs % 3600) / 60, secs % 60)
    }

    static func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    static func formatDate(_ y: Int, _ m: Int, _ d: Int) -> String {
        let ys = y < 0 ? "-" + String(format: "%06d", -y) : (y > 9999 ? "+" + String(format: "%06d", y) : String(format: "%04d", y))
        return "\(ys)-\(pad2(m))-\(pad2(d))"
    }

    /// Wall clock of `instant` viewed in `zone`, as ("YYYY-MM-DD", "HH:MM:SS").
    public static func wallClock(of instant: Date, in zone: TimeZone) -> (date: String, time: String) {
        let ms = Int64((instant.timeIntervalSince1970 * 1000).rounded())
        let local = ms + Int64(zone.secondsFromGMT(for: instant)) * 1000
        let f = wallFields(ofMillis: local)
        return (formatDate(f.year, f.month, f.day), "\(pad2(f.hour)):\(pad2(f.minute)):\(pad2(f.second))")
    }

    /// "±HH:MM" for a signed minute offset (luxon's "ZZ" token).
    public static func formatOffsetColon(minutes: Int) -> String {
        let sign = minutes < 0 ? "-" : "+"
        let a = abs(minutes)
        return "\(sign)\(pad2(a / 60)):\(pad2(a % 60))"
    }

    // MARK: Instants ------------------------------------------------------------

    /// Build the instant for a wall-clock date + time interpreted in `zone`.
    ///
    /// DST edge cases are resolved here, deterministically:
    /// - Ambiguous times (the repeated hour at fall-back) resolve to the *earlier*
    ///   instant, i.e. still-DST. A camera that reads 01:30 twice recorded the first.
    /// - Nonexistent times (the skipped hour at spring-forward) shift forward to the
    ///   post-transition offset rather than becoming invalid.
    ///
    /// Returns nil if the inputs don't parse or the zone is unknown.
    public static func zonedInstant(date: String?, time: String?, zone: String?) -> ZonedInstant? {
        guard let date, let zone, let tz = TimeZone(identifier: zone) else { return nil }
        guard let wallMs = wallMillis(date: date, time: time) else { return nil }

        let offsetAt: (Int64) -> Int = { ms in tz.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ms) / 1000)) / 60 }

        // Every offset that could apply near this wall time. A transition is never
        // closer than a day to another one, so the offsets a day either side cover it.
        var offsets = Set<Int>()
        offsets.insert(offsetAt(wallMs - dayMillis))
        offsets.insert(offsetAt(wallMs))
        offsets.insert(offsetAt(wallMs + dayMillis))

        // An offset is a real reading of this wall time if the zone actually uses
        // that offset at the instant it implies. Two matches: ambiguous. None: a gap.
        let instants = offsets
            .filter { offsetAt(wallMs - Int64($0) * 60_000) == $0 }
            .map { wallMs - Int64($0) * 60_000 }

        let millis: Int64
        if let m = instants.min() {
            millis = m
        } else {
            // In a gap, read the time with the pre-transition offset; viewed in the
            // zone that lands just past the jump (02:30 MST shows as 03:30 MDT).
            millis = wallMs - Int64(offsetAt(wallMs - dayMillis)) * 60_000
        }
        return ZonedInstant(instant: Date(timeIntervalSince1970: Double(millis) / 1000), zone: tz)
    }

    /// The UTC offset ("-06:00") that applies to this photo, resolved at its actual
    /// capture instant rather than at an arbitrary reference point in the day.
    public static func utcOffsetFor(date: String?, time: String?, zone: String?) -> String? {
        guard let z = zonedInstant(date: date, time: time, zone: zone) else { return nil }
        return formatOffsetColon(minutes: z.offsetMinutes)
    }

    /// Unix epoch seconds for a wall-clock date + time in `zone`.
    public static func toUtcSeconds(date: String?, time: String?, zone: String?) -> Int? {
        guard let z = zonedInstant(date: date, time: time, zone: zone) else { return nil }
        return Int(z.instant.timeIntervalSince1970.rounded())
    }

    /// Minutes east of UTC for a stored "±HH:MM" offset, nil if unrecognised.
    public static func offsetToMinutes(_ utcOffset: String) -> Int? {
        let chars = Array(utcOffset)
        guard chars.count == 6, chars[0] == "+" || chars[0] == "-", chars[3] == ":",
              let h = Int(String(chars[1...2])), let m = Int(String(chars[4...5])) else { return nil }
        return (chars[0] == "-" ? -1 : 1) * (h * 60 + m)
    }

    /// Looser offset parse used when reading ISO strings: "Z", "±HH:MM", "±HHMM", "±HH".
    static func parseIsoOffsetMinutes(_ s: String) -> Int? {
        if s == "Z" || s == "z" { return 0 }
        let chars = Array(s)
        guard let first = chars.first, first == "+" || first == "-" else { return nil }
        let rest = String(chars.dropFirst())
        let sign = first == "-" ? -1 : 1
        if rest.count == 2, let h = Int(rest) { return sign * h * 60 }
        if rest.count == 4, let h = Int(rest.prefix(2)), let m = Int(rest.suffix(2)) { return sign * (h * 60 + m) }
        if rest.count == 5, rest.dropFirst(2).first == ":", let h = Int(rest.prefix(2)), let m = Int(rest.suffix(2)) { return sign * (h * 60 + m) }
        return nil
    }

    /// Render a stored "±HH:MM" offset as "UTC−8" / "UTC+5:30", nil if unrecognised.
    public static func formatUtcOffset(_ utcOffset: String) -> String? {
        guard let m = offsetToMinutes(utcOffset) else { return nil }
        return formatOffsetLabel(minutes: m)
    }

    /// Re-express a wall-clock time in `zone` while preserving the instant it names
    /// under `utcOffset`. This is the "adjust clock time" half of a timezone change:
    /// the moment of capture stays fixed and the displayed time moves.
    public static func wallClockInZone(date: String, time: String, utcOffset: String, zone: String) -> (date: String, time: String)? {
        guard let millis = instantFromStoredOffset(date: date, time: time, utcOffset: utcOffset),
              let tz = TimeZone(identifier: zone) else { return nil }
        return wallClock(of: Date(timeIntervalSince1970: Double(millis) / 1000), in: tz)
    }

    /// Wall-clock date/time and frozen offset for a UTC instant viewed in `zone` —
    /// the inverse of toUtcSeconds, used when the instant (not the wall clock) is
    /// the source of truth, e.g. a GPX track point.
    public static func wallClockFromUtcSeconds(_ utcSecs: Int, zone: String) -> (date: String, time: String, utcOffset: String)? {
        guard let tz = TimeZone(identifier: zone) else { return nil }
        let instant = Date(timeIntervalSince1970: Double(utcSecs))
        let wc = wallClock(of: instant, in: tz)
        return (wc.date, wc.time, formatOffsetColon(minutes: tz.secondsFromGMT(for: instant) / 60))
    }

    /// Milliseconds for a stored date + time + frozen offset, as written to EXIF.
    public static func instantFromStoredOffset(date: String?, time: String?, utcOffset: String?) -> Int64? {
        guard let date, let time, let utcOffset, !time.isEmpty, !utcOffset.isEmpty else { return nil }
        guard let wall = wallMillis(date: date, time: time), let off = parseIsoOffsetMinutes(utcOffset) else { return nil }
        return wall - Int64(off) * 60_000
    }

    /// Shift a wall-clock time by whole hours, expressed in its zone: the instant
    /// moves by exactly `hours`×3600 s and the result is read back in the zone, so
    /// day rollover and DST both fall out of the zone arithmetic.
    public static func shiftWallClock(date: String, time: String, zone: String?, hours: Int) -> (date: String, time: String)? {
        // With no zone we still want the increment to work; UTC gives DST-free
        // arithmetic with correct day rollover, which is the best available answer.
        guard let z = zonedInstant(date: date, time: time, zone: zone ?? "UTC") else { return nil }
        let shifted = z.instant.addingTimeInterval(Double(hours) * 3600)
        return wallClock(of: shifted, in: z.zone)
    }

    /// Which day a photo lands in when viewed through the working timezone.
    /// Falls back to the raw capture date when the photo has no resolvable instant.
    public static func dayKeyIn(date: String?, time: String?, utcOffset: String?, workingZone: String) -> String {
        guard let date else { return "no-date" }
        guard let millis = instantFromStoredOffset(date: date, time: time, utcOffset: utcOffset),
              let tz = TimeZone(identifier: workingZone) else { return date }
        return wallClock(of: Date(timeIntervalSince1970: Double(millis) / 1000), in: tz).date
    }

    /// Human date-block heading, e.g. "Friday, July 3, 2026".
    public static func formatDayKey(_ dateKey: String) -> String {
        guard let d = parseDate(dateKey) else { return dateKey }
        let weekday = weekdayName(daysFromCivil(d.year, d.month, d.day))
        return "\(weekday), \(monthNames[d.month - 1]) \(d.day), \(d.year)"
    }

    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let weekdayNames = ["Thursday", "Friday", "Saturday", "Sunday", "Monday", "Tuesday", "Wednesday"] // 1970-01-01 was a Thursday

    static func weekdayName(_ epochDays: Int64) -> String {
        let idx = Int(((epochDays % 7) + 7) % 7)
        return weekdayNames[idx]
    }

    /// "MDT UTC−6", or just "UTC+9" where the zone has no distinct abbreviation.
    public static func formatZoneOffset(_ label: ZoneOffsetLabel) -> String {
        if let abbr = label.abbr { return "\(abbr) \(label.offset)" }
        return label.offset
    }

    /// Render an offset in minutes as "UTC−6" / "UTC+5:30" (true minus sign).
    public static func formatOffsetLabel(minutes offsetMinutes: Int) -> String {
        let sign = offsetMinutes < 0 ? "−" : "+"
        let a = abs(offsetMinutes)
        let hours = a / 60
        let mins = a % 60
        return mins == 0 ? "UTC\(sign)\(hours)" : "UTC\(sign)\(hours):\(pad2(mins))"
    }

    /// Zone abbreviation at the wall time, or nil when the system only has a
    /// "GMT+9"-style placeholder (which would duplicate the offset we render).
    static func abbreviation(zone: TimeZone, date: String, time: String?) -> String? {
        guard let z = zonedInstant(date: date, time: time, zone: zone.identifier) else { return nil }
        guard let raw = zone.abbreviation(for: z.instant) else { return nil }
        if raw.hasPrefix("GMT") || raw.hasPrefix("UTC") { return nil }
        return raw
    }

    /// Resolve display offsets for a set of zones against the dates currently in
    /// play (typically the capture dates of the selected photos).
    ///
    /// A zone only gets a label when every supplied date resolves to the *same*
    /// offset in that zone. If the selection straddles a DST transition — or has no
    /// dates at all — the zone maps to nil and callers show a bare name.
    public static func resolveZoneOffsets(zones: [String], dates: [CaptureDate]) -> [String: ZoneOffsetLabel?] {
        var result: [String: ZoneOffsetLabel?] = [:]
        if dates.isEmpty {
            for z in zones { result[z] = .some(nil) }
            return result
        }
        for zone in zones {
            var offset: Int? = nil
            var consistent = true
            for cd in dates {
                guard let z = zonedInstant(date: cd.date, time: cd.time, zone: zone) else { consistent = false; break }
                let current = z.offsetMinutes
                if offset == nil { offset = current }
                else if current != offset { consistent = false; break }
            }
            if consistent, let offset, let tz = TimeZone(identifier: zone) {
                result[zone] = .some(ZoneOffsetLabel(
                    abbr: abbreviation(zone: tz, date: dates[0].date, time: dates[0].time),
                    offset: formatOffsetLabel(minutes: offset)))
            } else {
                result[zone] = .some(nil)
            }
        }
        return result
    }

    /// Today's local date, for resolving offsets on controls with no photo attached.
    public static func todayDate() -> CaptureDate {
        let wc = wallClock(of: Date(), in: TimeZone.current)
        return CaptureDate(date: wc.date, time: nil)
    }

    /// Distinct date+time pairs across photos, for feeding `resolveZoneOffsets`.
    public static func distinctCaptureDates(_ photos: [Photo]) -> [CaptureDate] {
        var seen = Set<String>()
        var out: [CaptureDate] = []
        for p in photos {
            guard let d = p.currentMetadata.captureDate else { continue }
            let key = "\(d)T\(p.currentMetadata.captureTime ?? "")"
            if seen.insert(key).inserted { out.append(CaptureDate(date: d, time: p.currentMetadata.captureTime)) }
        }
        return out
    }

    /// Re-derive the stored offset for an edit, so it tracks date + time + zone no
    /// matter which control produced the edit. Applied centrally by the session
    /// store; nothing else needs to remember to set `utcOffset`.
    ///
    /// - An edit that touches none of the inputs is returned untouched.
    /// - When a zone is in effect afterward, the offset is resolved at the
    ///   resulting instant — nil if there is no date yet to resolve against.
    /// - Clearing the zone clears the offset, since nothing remains to derive from.
    /// - With no zone before or after, a camera-recorded offset is left alone.
    public static func withDerivedOffset(current: Metadata, changes: MetadataPatch) -> MetadataPatch {
        let touches = changes.contains(.captureDate) || changes.contains(.captureTime) || changes.contains(.timezone)
        if !touches { return changes }
        let next = current.applying(changes)
        guard let tz = next.timezone, !tz.isEmpty else {
            if changes.contains(.timezone) {
                var out = changes
                out.set(.utcOffset, text: nil)
                return out
            }
            return changes
        }
        var out = changes
        out.set(.utcOffset, text: utcOffsetFor(date: next.captureDate, time: next.captureTime, zone: tz))
        return out
    }

    /// "Jun 12, 2:34:56 PM" in the given zone, for the track scrub tooltip.
    public static func formatSnapTime(utcSecs: Int, timezone: String?) -> String {
        let tz = timezone.flatMap { TimeZone(identifier: $0) } ?? utc
        let f = DateFormatter()
        f.locale = displayLocale
        f.timeZone = tz
        f.dateFormat = "MMM d, h:mm:ss a"
        return f.string(from: Date(timeIntervalSince1970: Double(utcSecs)))
    }

    /// Format "HH:MM:SS" for display as "h:mm AM/PM".
    public static func formatTimeDisplay(_ time24: String) -> String {
        let parts = time24.split(separator: ":", omittingEmptySubsequences: false)
        let h24 = parts.count > 0 ? Int(parts[0]) ?? 0 : 0
        let m = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let period = h24 >= 12 ? "PM" : "AM"
        var h12 = h24 % 12
        if h12 == 0 { h12 = 12 }
        return "\(h12):\(pad2(m)) \(period)"
    }

    /// Parse freeform time text to "HH:MM:SS", or nil if unrecognised.
    public static func parseTimeInput(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.filter { !$0.isWhitespace }
        if s.isEmpty { return nil }
        var ampm: String? = nil
        if s.hasSuffix("am") { ampm = "am"; s.removeLast(2) }
        else if s.hasSuffix("pm") { ampm = "pm"; s.removeLast(2) }

        var h: Int
        var m = 0
        var sec = 0
        let colonParts = s.split(separator: ":", omittingEmptySubsequences: false)
        if colonParts.count >= 2, colonParts.count <= 3,
           (1...2).contains(colonParts[0].count), colonParts[1].count == 2,
           colonParts.allSatisfy({ $0.allSatisfy(\.isNumber) && !$0.isEmpty }),
           colonParts.count == 2 || colonParts[2].count == 2 {
            h = Int(colonParts[0])!
            m = Int(colonParts[1])!
            if colonParts.count == 3 { sec = Int(colonParts[2])! }
        } else if colonParts.count == 1, (1...2).contains(s.count), s.allSatisfy(\.isNumber) {
            h = Int(s)!
        } else {
            return nil
        }
        if m > 59 || sec > 59 { return nil }
        if ampm == "am" {
            if h == 12 { h = 0 } else if h > 12 { return nil }
        } else if ampm == "pm" {
            if h != 12 { h += 12 }
            if h > 23 { return nil }
        } else if h > 23 {
            return nil
        }
        return "\(pad2(h)):\(pad2(m)):\(pad2(sec))"
    }
}
