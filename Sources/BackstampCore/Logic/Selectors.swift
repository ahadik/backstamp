import Foundation

public struct DayBlock: Hashable, Sendable {
    public var dateKey: String
    public var label: String
    public var photos: [Photo]
}

public enum Selectors {
    public static let noDateKey = "no-date"

    public static func groupPhotosByDay(_ photos: [Photo], workingTimezone: String) -> [DayBlock] {
        var buckets: [String: [Photo]] = [:]
        var order: [String] = []
        for photo in photos {
            let key = dateKey(for: photo, workingTimezone: workingTimezone)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(photo)
        }
        for key in order {
            buckets[key]!.sort(by: comparePhotos)
        }
        let keys = order.sorted { a, b in
            if a == noDateKey { return true }
            if b == noDateKey { return false }
            return a < b
        }
        return keys.map { DayBlock(dateKey: $0, label: formatLabel($0), photos: buckets[$0]!) }
    }

    public static func flatOrderedIds(_ blocks: [DayBlock]) -> [String] {
        blocks.flatMap { $0.photos.map(\.id) }
    }

    public static func dateKey(for photo: Photo, workingTimezone: String) -> String {
        let m = photo.currentMetadata
        return DateTimeKit.dayKeyIn(date: m.captureDate, time: m.captureTime, utcOffset: m.utcOffset, workingZone: workingTimezone)
    }

    static func toUTCMillis(_ photo: Photo) -> Int64? {
        let m = photo.currentMetadata
        return DateTimeKit.instantFromStoredOffset(date: m.captureDate, time: m.captureTime, utcOffset: m.utcOffset)
    }

    static func toDateTimeString(_ photo: Photo) -> String? {
        let m = photo.currentMetadata
        guard let t = m.captureTime, !t.isEmpty else { return nil }
        if let d = m.captureDate { return "\(d)T\(t)" }
        return t
    }

    /// Chronological order with file path as the tiebreaker. Returns true when `a` sorts before `b`.
    static func comparePhotos(_ a: Photo, _ b: Photo) -> Bool {
        let ma = toUTCMillis(a)
        let mb = toUTCMillis(b)
        if let ma, let mb {
            if ma != mb { return ma < mb }
            return a.filePath < b.filePath
        }
        // Fallback: use date+time string so date contributes to order, not just time
        let sa = toDateTimeString(a)
        let sb = toDateTimeString(b)
        if sa == nil && sb == nil { return a.filePath < b.filePath }
        if sa == nil { return false }
        if sb == nil { return true }
        if sa! != sb! { return sa! < sb! }
        return a.filePath < b.filePath
    }

    public static func formatLabel(_ dateKey: String) -> String {
        if dateKey == noDateKey { return "No Date" }
        return DateTimeKit.formatDayKey(dateKey)
    }

    // MARK: Filters -----------------------------------------------------------

    /// Unit separator keeps make "Canon EOS" + model "R5" distinct from make "Canon" + model "EOS R5".
    public static let cameraKeySeparator = "\u{1F}"
    /// Key for a photo with neither make nor model.
    public static let noCameraKey = cameraKeySeparator

    public static func cameraKey(of meta: Metadata) -> String {
        "\(meta.cameraMake ?? "")\(cameraKeySeparator)\(meta.cameraModel ?? "")"
    }

    public static func cameraLabel(of meta: Metadata) -> String {
        let parts = [meta.cameraMake, meta.cameraModel].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "No camera" : parts.joined(separator: " ")
    }

    public struct CameraOption: Hashable, Identifiable, Sendable {
        public var key: String
        public var label: String
        public var count: Int
        public var id: String { key }
    }

    /// Distinct camera values across the full photo set, sorted by label with
    /// "No camera" last — the checkbox list offered by the camera filter panel.
    public static func cameraOptions(from photos: [Photo]) -> [CameraOption] {
        var byKey: [String: CameraOption] = [:]
        var order: [String] = []
        for p in photos {
            let key = cameraKey(of: p.currentMetadata)
            if var existing = byKey[key] {
                existing.count += 1
                byKey[key] = existing
            } else {
                byKey[key] = CameraOption(key: key, label: cameraLabel(of: p.currentMetadata), count: 1)
                order.append(key)
            }
        }
        return order.map { byKey[$0]! }.sorted { a, b in
            if a.key == noCameraKey { return false }
            if b.key == noCameraKey { return true }
            return a.label.localizedCompare(b.label) == .orderedAscending
        }
    }

    /// Earliest and latest day keys across the photo set, for date input bounds.
    public static func photoDateRange(_ photos: [Photo], workingTimezone: String) -> (min: String, max: String)? {
        var lo: String? = nil
        var hi: String? = nil
        for p in photos {
            let key = dateKey(for: p, workingTimezone: workingTimezone)
            if key == noDateKey { continue }
            if lo == nil || key < lo! { lo = key }
            if hi == nil || key > hi! { hi = key }
        }
        if let lo, let hi { return (lo, hi) }
        return nil
    }

    /// Photos passing the active filters. Date bounds compare the same working-
    /// timezone day key that drives grid grouping; photos without a resolvable
    /// date are excluded whenever a date bound is set.
    public static func filterPhotos(_ photos: [Photo], filters: PhotoFilters, workingTimezone: String) -> [Photo] {
        if !filters.isActive { return photos }
        let cameraSet: Set<String>? = (filters.cameras.map { !$0.isEmpty } ?? false) ? Set(filters.cameras!) : nil
        return photos.filter { photo in
            if filters.dateAfter != nil || filters.dateBefore != nil {
                let key = dateKey(for: photo, workingTimezone: workingTimezone)
                if key == noDateKey { return false }
                if let after = filters.dateAfter, key < after { return false }
                if let before = filters.dateBefore, key > before { return false }
            }
            if let cameraSet, !cameraSet.contains(cameraKey(of: photo.currentMetadata)) { return false }
            return true
        }
    }

    /// Selected photos in the order the grid displays them, so stepping through
    /// the preview follows what the user sees rather than click order.
    public static func selectedPhotosInGridOrder(_ photos: [Photo], selectedIds: Set<String>, filters: PhotoFilters, workingTimezone: String) -> [Photo] {
        if selectedIds.isEmpty { return [] }
        let visible = filterPhotos(photos, filters: filters, workingTimezone: workingTimezone)
        let byId = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        return flatOrderedIds(groupPhotosByDay(visible, workingTimezone: workingTimezone))
            .filter { selectedIds.contains($0) }
            .compactMap { byId[$0] }
    }

    /// Quick Look-style stepping: stops at either end rather than wrapping.
    public static func clampIndex(_ index: Int, length: Int) -> Int {
        if length <= 0 { return 0 }
        return min(max(index, 0), length - 1)
    }
}

/// Returns the shared field value if every selected photo agrees, `.multiple`
/// if the values differ. A mix of set and unset values also reads as multiple.
/// `.none` if all values are nil or the selection is empty.
public enum Derived<T: Hashable>: Hashable {
    case none
    case multiple
    case value(T)

    public var value: T? {
        if case .value(let v) = self { return v }
        return nil
    }
    public var isMultiple: Bool { self == .multiple }
    public var isNone: Bool { self == .none }
}

public enum InspectorUtils {
    public static func deriveFieldValue<T: Hashable>(_ photos: [Photo], _ getter: (Metadata) -> T?) -> Derived<T> {
        if photos.isEmpty { return .none }
        let values = photos.map { getter($0.currentMetadata) }
        let first = values[0]
        let allSame = values.allSatisfy { $0 == first }
        if !allSame { return .multiple }
        if let first { return .value(first) }
        return .none
    }

    /// How many distinct values the selection holds for a field (used by the
    /// "Overwrite N different values?" confirmation).
    public static func distinctCount<T: Hashable>(_ photos: [Photo], _ getter: (Metadata) -> T?) -> Int {
        Set(photos.map { getter($0.currentMetadata) }).count
    }
}
