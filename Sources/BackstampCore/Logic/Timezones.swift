import Foundation

public struct TimezoneOption: Hashable, Sendable {
    public var value: String
    /// Display name only. Offsets are deliberately absent: a zone's offset depends
    /// on the date, so it is resolved at render time against the photo in hand.
    public var name: String
    public init(value: String, name: String) { self.value = value; self.name = name }
}

/// Curated shortlist, ordered by standard-time offset. Typing in the inspector's
/// timezone field searches the full IANA set beyond these.
public let workingTimezones: [TimezoneOption] = [
    .init(value: "Pacific/Midway", name: "Midway Island"),
    .init(value: "Pacific/Honolulu", name: "Hawaii"),
    .init(value: "America/Anchorage", name: "Alaska"),
    .init(value: "America/Los_Angeles", name: "US Pacific"),
    .init(value: "America/Denver", name: "US Mountain"),
    .init(value: "America/Phoenix", name: "US Arizona"),
    .init(value: "America/Chicago", name: "US Central"),
    .init(value: "America/Regina", name: "Saskatchewan"),
    .init(value: "America/New_York", name: "US Eastern"),
    .init(value: "America/Halifax", name: "Atlantic"),
    .init(value: "America/Sao_Paulo", name: "São Paulo"),
    .init(value: "Atlantic/Azores", name: "Azores"),
    .init(value: "Europe/London", name: "London"),
    .init(value: "Europe/Paris", name: "Central Europe"),
    .init(value: "Europe/Helsinki", name: "Eastern Europe"),
    .init(value: "Europe/Moscow", name: "Moscow"),
    .init(value: "Asia/Dubai", name: "Dubai"),
    .init(value: "Asia/Karachi", name: "Karachi"),
    .init(value: "Asia/Kolkata", name: "India"),
    .init(value: "Asia/Dhaka", name: "Dhaka"),
    .init(value: "Asia/Bangkok", name: "Bangkok"),
    .init(value: "Asia/Shanghai", name: "China"),
    .init(value: "Asia/Tokyo", name: "Tokyo"),
    .init(value: "Australia/Brisbane", name: "Brisbane"),
    .init(value: "Australia/Sydney", name: "Sydney"),
    .init(value: "Pacific/Guadalcanal", name: "Solomon Islands"),
    .init(value: "Pacific/Auckland", name: "Auckland"),
]

/// Every IANA zone the system knows, the equivalent of `Intl.supportedValuesOf("timeZone")`.
public let allIanaTimezones: [String] = TimeZone.knownTimeZoneIdentifiers.sorted()

/// Curated matches first, then any other IANA zone matching the search.
public func filteredTimezones(search: String) -> [TimezoneOption] {
    let s = search.lowercased()
    // An empty search lists the whole curated set (Swift's `contains("")` is false,
    // unlike JavaScript's `includes("")`).
    if s.isEmpty { return workingTimezones }
    let matches: (String) -> Bool = { v in
        let lower = v.lowercased()
        return lower.contains(s) || lower.replacingOccurrences(of: "_", with: " ").contains(s)
    }
    let curated = workingTimezones.filter { $0.name.lowercased().contains(s) || matches($0.value) }
    let curatedValues = Set(workingTimezones.map(\.value))
    let extra: [TimezoneOption] = s.isEmpty ? [] : allIanaTimezones
        .filter { !curatedValues.contains($0) && matches($0) }
        .map { TimezoneOption(value: $0, name: $0) }
    return curated + extra
}
