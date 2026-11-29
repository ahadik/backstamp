import Foundation

/// The eleven metadata fields Backstamp manages. `rawValue` is the camelCase
/// name used in the UI layer; `dbName` is the snake_case column value in SQLite.
public enum MetadataField: String, CaseIterable, Codable, Hashable, Sendable {
    case captureDate, captureTime, utcOffset, timezone
    case gpsLat, gpsLng
    case cameraMake, cameraModel, lens, filmVendor, filmType

    public var dbName: String {
        switch self {
        case .captureDate: return "capture_date"
        case .captureTime: return "capture_time"
        case .utcOffset: return "utc_offset"
        case .timezone: return "timezone"
        case .gpsLat: return "gps_lat"
        case .gpsLng: return "gps_lng"
        case .cameraMake: return "camera_make"
        case .cameraModel: return "camera_model"
        case .lens: return "lens"
        case .filmVendor: return "film_vendor"
        case .filmType: return "film_type"
        }
    }

    public init?(dbName: String) {
        guard let f = MetadataField.allCases.first(where: { $0.dbName == dbName }) else { return nil }
        self = f
    }

    /// Accepts either spelling, mirroring the backend's `camel_to_snake` table.
    public init?(anyName: String) {
        if let f = MetadataField(rawValue: anyName) { self = f; return }
        if let f = MetadataField(dbName: anyName) { self = f; return }
        return nil
    }

    public var isNumeric: Bool { self == .gpsLat || self == .gpsLng }
}

/// A metadata value: text for every field except the two GPS coordinates.
public enum FieldValue: Hashable, Sendable {
    case text(String)
    case number(Double)

    /// The form persisted to SQLite and passed to ExifTool — the same string
    /// JavaScript's `String(value)` produced in the original app.
    public var stringValue: String {
        switch self {
        case .text(let s): return s
        case .number(let d): return FieldValue.jsNumberString(d)
        }
    }

    public var textValue: String? {
        if case .text(let s) = self { return s }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let d): return d
        case .text(let s): return Double(s)
        }
    }

    /// Shortest round-trip representation, with no trailing ".0" for integral
    /// values, matching JavaScript number-to-string conversion for the
    /// coordinate magnitudes this app deals with.
    public static func jsNumberString(_ d: Double) -> String {
        if d.isNaN { return "NaN" }
        if d.isInfinite { return d < 0 ? "-Infinity" : "Infinity" }
        if d == d.rounded(), abs(d) < 1e21 {
            return String(Int64(d))
        }
        var s = "\(d)"
        if s.hasSuffix(".0") { s.removeLast(2) }
        return s
    }
}

/// The metadata state of one photo. Every field is optional: `nil` means the
/// photo carries no value for it.
public struct Metadata: Hashable, Codable, Sendable {
    public var captureDate: String?   // "YYYY-MM-DD"
    public var captureTime: String?   // "HH:MM:SS"
    public var utcOffset: String?     // e.g. "+09:00" from EXIF OffsetTimeOriginal
    public var timezone: String?      // IANA name
    public var gpsLat: Double?
    public var gpsLng: Double?
    public var cameraMake: String?    // e.g. "Canon"
    public var cameraModel: String?   // e.g. "EOS R5"
    public var lens: String?
    public var filmVendor: String?
    public var filmType: String?

    public init(
        captureDate: String? = nil, captureTime: String? = nil, utcOffset: String? = nil,
        timezone: String? = nil, gpsLat: Double? = nil, gpsLng: Double? = nil,
        cameraMake: String? = nil, cameraModel: String? = nil, lens: String? = nil,
        filmVendor: String? = nil, filmType: String? = nil
    ) {
        self.captureDate = captureDate; self.captureTime = captureTime; self.utcOffset = utcOffset
        self.timezone = timezone; self.gpsLat = gpsLat; self.gpsLng = gpsLng
        self.cameraMake = cameraMake; self.cameraModel = cameraModel; self.lens = lens
        self.filmVendor = filmVendor; self.filmType = filmType
    }

    public static let empty = Metadata()

    public subscript(field: MetadataField) -> FieldValue? {
        get {
            switch field {
            case .captureDate: return captureDate.map { .text($0) }
            case .captureTime: return captureTime.map { .text($0) }
            case .utcOffset: return utcOffset.map { .text($0) }
            case .timezone: return timezone.map { .text($0) }
            case .gpsLat: return gpsLat.map { .number($0) }
            case .gpsLng: return gpsLng.map { .number($0) }
            case .cameraMake: return cameraMake.map { .text($0) }
            case .cameraModel: return cameraModel.map { .text($0) }
            case .lens: return lens.map { .text($0) }
            case .filmVendor: return filmVendor.map { .text($0) }
            case .filmType: return filmType.map { .text($0) }
            }
        }
        set {
            switch field {
            case .captureDate: captureDate = newValue?.textValue
            case .captureTime: captureTime = newValue?.textValue
            case .utcOffset: utcOffset = newValue?.textValue
            case .timezone: timezone = newValue?.textValue
            case .gpsLat: gpsLat = newValue?.doubleValue
            case .gpsLng: gpsLng = newValue?.doubleValue
            case .cameraMake: cameraMake = newValue?.textValue
            case .cameraModel: cameraModel = newValue?.textValue
            case .lens: lens = newValue?.textValue
            case .filmVendor: filmVendor = newValue?.textValue
            case .filmType: filmType = newValue?.textValue
            }
        }
    }

    /// Apply a patch: every field the patch mentions is overwritten, including
    /// to `nil` when the patch carries an explicit null.
    public func applying(_ patch: MetadataPatch) -> Metadata {
        var out = self
        for (field, value) in patch.entries {
            out[field] = value
        }
        return out
    }

    /// Fields where `current` differs from `original`, as a patch; nil when identical.
    public static func diff(original: Metadata, current: Metadata) -> MetadataPatch? {
        var patch = MetadataPatch()
        for field in MetadataField.allCases where original[field] != current[field] {
            patch.set(field, current[field])
        }
        return patch.isEmpty ? nil : patch
    }
}

/// A partial metadata update. A field can be absent (untouched), present with
/// a value, or present with an explicit `nil` (clear the field).
public struct MetadataPatch: Hashable, Sendable {
    public private(set) var entries: [MetadataField: FieldValue?]

    public init(_ entries: [MetadataField: FieldValue?] = [:]) {
        self.entries = entries
    }

    public var isEmpty: Bool { entries.isEmpty }
    public var fields: [MetadataField] {
        MetadataField.allCases.filter { entries.keys.contains($0) }
    }

    public func contains(_ field: MetadataField) -> Bool { entries.keys.contains(field) }

    /// Outer nil: absent. Inner nil: explicit clear.
    public subscript(field: MetadataField) -> FieldValue?? {
        entries.keys.contains(field) ? .some(entries[field]!) : nil
    }

    /// The text value when present and non-null.
    public func text(_ field: MetadataField) -> String? {
        guard let v = entries[field], let v else { return nil }
        return v.textValue
    }

    public func number(_ field: MetadataField) -> Double? {
        guard let v = entries[field], let v else { return nil }
        return v.doubleValue
    }

    public mutating func set(_ field: MetadataField, _ value: FieldValue?) {
        entries[field] = .some(value)
    }

    public mutating func set(_ field: MetadataField, text: String?) {
        entries[field] = .some(text.map { .text($0) })
    }

    public mutating func set(_ field: MetadataField, number: Double?) {
        entries[field] = .some(number.map { .number($0) })
    }

    public mutating func remove(_ field: MetadataField) {
        entries.removeValue(forKey: field)
    }

    /// Merge, with `other` winning on overlapping fields (object spread order).
    public func merging(_ other: MetadataPatch) -> MetadataPatch {
        var out = self
        for (k, v) in other.entries { out.entries[k] = .some(v) }
        return out
    }

    /// `(camelCase field, string value or nil)` pairs in canonical field order,
    /// ready for the session store's pending-change table.
    public var persistenceFields: [(field: String, value: String?)] {
        fields.map { f in (f.rawValue, entries[f]!.map { $0.stringValue }) }
    }

    /// Stable key identifying the payload, used to batch identical edits.
    public var groupingKey: String {
        fields.map { f in
            let v = entries[f]!
            return "\(f.rawValue)=\(v.map { $0.stringValue } ?? "\u{0}null")"
        }.joined(separator: "\u{1F}")
    }

    // Convenience builders ----------------------------------------------------

    public static func text(_ field: MetadataField, _ value: String?) -> MetadataPatch {
        var p = MetadataPatch(); p.set(field, text: value); return p
    }

    public static func coords(lat: Double, lng: Double) -> MetadataPatch {
        var p = MetadataPatch()
        p.set(.gpsLat, number: lat)
        p.set(.gpsLng, number: lng)
        return p
    }
}

/// A persisted pending field, as the session store receives it.
public struct PendingField: Hashable, Sendable {
    public var field: String
    public var value: String?
    public init(field: String, value: String?) { self.field = field; self.value = value }
}
