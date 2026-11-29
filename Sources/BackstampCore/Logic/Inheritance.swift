import Foundation

/// How a group of fields is sourced on a gap drop.
public enum GapMode: String, Codable, Hashable, Sendable {
    case before, interpolate, after
}

public struct GroupSetting: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var gapMode: GapMode
    public init(enabled: Bool, gapMode: GapMode) { self.enabled = enabled; self.gapMode = gapMode }
}

public enum InheritGroup: String, CaseIterable, Hashable, Codable, Sendable {
    case timestamp, location, camera

    public var label: String {
        switch self {
        case .timestamp: return "Date & time"
        case .location: return "Location"
        case .camera: return "Camera & film"
        }
    }

    public var fields: [MetadataField] {
        switch self {
        case .timestamp: return [.captureDate, .captureTime, .utcOffset, .timezone]
        case .location: return [.gpsLat, .gpsLng]
        case .camera: return [.cameraMake, .cameraModel, .lens, .filmVendor, .filmType]
        }
    }
}

/// Per-group inheritance choices. Photo (clone) drops use only `enabled`;
/// gap drops also use `gapMode`. Camera never interpolates.
public struct DropSettings: Hashable, Codable, Sendable {
    public var timestamp: GroupSetting
    public var location: GroupSetting
    public var camera: GroupSetting

    public init(timestamp: GroupSetting, location: GroupSetting, camera: GroupSetting) {
        self.timestamp = timestamp; self.location = location; self.camera = camera
    }

    public static let `default` = DropSettings(
        timestamp: GroupSetting(enabled: true, gapMode: .interpolate),
        location: GroupSetting(enabled: true, gapMode: .interpolate),
        camera: GroupSetting(enabled: true, gapMode: .before))

    public subscript(group: InheritGroup) -> GroupSetting {
        get {
            switch group {
            case .timestamp: return timestamp
            case .location: return location
            case .camera: return camera
            }
        }
        set {
            switch group {
            case .timestamp: timestamp = newValue
            case .location: location = newValue
            case .camera: camera = newValue
            }
        }
    }

    /// Parses a persisted settings JSON string, falling back to defaults for
    /// anything missing or malformed.
    public static func parse(_ raw: String?) -> DropSettings {
        var result = DropSettings.default
        guard let raw, let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return result }
        for group in InheritGroup.allCases {
            guard let g = parsed[group.rawValue] as? [String: Any] else { continue }
            if let enabled = g["enabled"] as? Bool { result[group].enabled = enabled }
            if let mode = g["gapMode"] as? String {
                if mode == "before" || mode == "after" {
                    result[group].gapMode = GapMode(rawValue: mode)!
                } else if mode == "interpolate", group != .camera {
                    result[group].gapMode = .interpolate
                }
            }
        }
        return result
    }

    /// JSON in the same shape the original app persisted.
    public func serialized() -> String {
        var obj: [String: Any] = [:]
        for group in InheritGroup.allCases {
            obj[group.rawValue] = ["enabled": self[group].enabled, "gapMode": self[group].gapMode.rawValue]
        }
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

public struct GapTarget: Hashable, Sendable {
    public var beforeId: String?
    public var afterId: String?
    public var dayKey: String
    public init(beforeId: String?, afterId: String?, dayKey: String) {
        self.beforeId = beforeId; self.afterId = afterId; self.dayKey = dayKey
    }
}

public enum DropTarget: Hashable, Sendable {
    case photo(photoId: String)
    case gap(GapTarget)

    public var isPhoto: Bool {
        if case .photo = self { return true }
        return false
    }
}

public struct CameraData: Hashable, Sendable {
    public var cameraMake: String?
    public var cameraModel: String?
    public var lens: String?
    public var filmVendor: String?
    public var filmType: String?
}

public enum Inheritance {
    public static func hasGroupData(_ photo: Photo?, _ group: InheritGroup) -> Bool {
        guard let photo else { return false }
        let m = photo.currentMetadata
        switch group {
        case .timestamp: return m.captureDate != nil || m.captureTime != nil
        case .location: return m.gpsLat != nil && m.gpsLng != nil
        case .camera: return extractCameraData(photo) != nil
        }
    }

    public static func extractCameraData(_ photo: Photo?) -> CameraData? {
        guard let photo else { return nil }
        let m = photo.currentMetadata
        if m.cameraMake == nil && m.cameraModel == nil && m.lens == nil && m.filmVendor == nil && m.filmType == nil { return nil }
        return CameraData(cameraMake: m.cameraMake, cameraModel: m.cameraModel, lens: m.lens, filmVendor: m.filmVendor, filmType: m.filmType)
    }

    static func copyGroupFields(_ source: Photo, _ group: InheritGroup, into patch: inout MetadataPatch) {
        let m = source.currentMetadata
        for field in group.fields {
            if let v = m[field] { patch.set(field, v) }
        }
    }

    /// Resolves which neighbor an "adopt before/after" choice actually reads from:
    /// the chosen side, falling back to the other side when the chosen neighbor is
    /// missing or has no data for the group.
    static func adoptSource(_ mode: GapMode, _ before: Photo?, _ after: Photo?, _ group: InheritGroup) -> Photo? {
        let primary = mode == .before ? before : after
        let secondary = mode == .before ? after : before
        if hasGroupData(primary, group) { return primary }
        if hasGroupData(secondary, group) { return secondary }
        return nil
    }

    public static func computeInheritance(
        draggingPhotos: [Photo],
        target: DropTarget,
        targetPhoto: Photo?,
        neighborBefore: Photo?,
        neighborAfter: Photo?,
        settings: DropSettings = .default
    ) -> [String: MetadataPatch] {
        var changes: [String: MetadataPatch] = [:]

        switch target {
        case .photo:
            guard let targetPhoto else { return changes }
            var photoChanges = MetadataPatch()
            for group in InheritGroup.allCases where settings[group].enabled {
                copyGroupFields(targetPhoto, group, into: &photoChanges)
            }
            for p in draggingPhotos { changes[p.id] = photoChanges }
            return changes

        case .gap(let gap):
            if gap.dayKey == Selectors.noDateKey {
                for p in draggingPhotos {
                    var c = MetadataPatch()
                    c.set(.captureDate, text: nil)
                    c.set(.captureTime, text: nil)
                    changes[p.id] = c
                }
                return changes
            }

            let tz = neighborBefore?.currentMetadata.timezone ?? neighborAfter?.currentMetadata.timezone
            let resolvedUtcOffset = neighborBefore?.currentMetadata.utcOffset ?? neighborAfter?.currentMetadata.utcOffset

            let timestampSource = settings.timestamp.gapMode == .interpolate ? nil : adoptSource(settings.timestamp.gapMode, neighborBefore, neighborAfter, .timestamp)
            let locationSource = settings.location.gapMode == .interpolate ? nil : adoptSource(settings.location.gapMode, neighborBefore, neighborAfter, .location)
            let cameraSource = settings.camera.gapMode == .interpolate ? nil : adoptSource(settings.camera.gapMode, neighborBefore, neighborAfter, .camera)

            for (i, p) in draggingPhotos.enumerated() {
                var photoChanges = MetadataPatch()

                if settings.timestamp.enabled {
                    if settings.timestamp.gapMode == .interpolate {
                        let t = interpolateTimestamp(neighborBefore, neighborAfter, index: i, total: draggingPhotos.count, dayKey: gap.dayKey)
                        photoChanges.set(.captureDate, text: t.captureDate)
                        photoChanges.set(.captureTime, text: t.captureTime)
                        if let tz { photoChanges.set(.timezone, text: tz) }
                        if let resolvedUtcOffset { photoChanges.set(.utcOffset, text: resolvedUtcOffset) }
                    } else if let timestampSource {
                        copyGroupFields(timestampSource, .timestamp, into: &photoChanges)
                    }
                }

                if settings.location.enabled {
                    if settings.location.gapMode == .interpolate {
                        photoChanges = photoChanges.merging(interpolateGps(neighborBefore, neighborAfter, index: i, total: draggingPhotos.count))
                    } else if let locationSource {
                        copyGroupFields(locationSource, .location, into: &photoChanges)
                    }
                }

                if settings.camera.enabled, let cameraSource {
                    copyGroupFields(cameraSource, .camera, into: &photoChanges)
                }

                changes[p.id] = photoChanges
            }
            return changes
        }
    }

    static func photoToUTCMillis(_ photo: Photo) -> Int64? {
        let m = photo.currentMetadata
        guard let d = m.captureDate, let t = m.captureTime, let off = m.utcOffset else { return nil }
        return DateTimeKit.instantFromStoredOffset(date: d, time: t, utcOffset: off)
    }

    static func utcMillisToLocal(_ ms: Int64, utcOffset: String) -> (captureDate: String, captureTime: String)? {
        guard let offsetMinutes = DateTimeKit.offsetToMinutes(utcOffset) else { return nil }
        let f = DateTimeKit.wallFields(ofMillis: ms + Int64(offsetMinutes) * 60_000)
        return (DateTimeKit.formatDate(f.year, f.month, f.day), "\(DateTimeKit.pad2(f.hour)):\(DateTimeKit.pad2(f.minute)):\(DateTimeKit.pad2(f.second))")
    }

    static func interpolateTimestamp(_ before: Photo?, _ after: Photo?, index: Int, total: Int, dayKey: String) -> (captureDate: String?, captureTime: String?) {
        if before == nil && after == nil { return (dayKey, nil) }

        if before == nil, let after {
            // gap at start of block: use first photo's time minus 1 min per dragged photo
            let afterTime = after.currentMetadata.captureTime
            return (after.currentMetadata.captureDate ?? dayKey, afterTime.map { subtractMinutes($0, total - index) })
        }

        if let before, after == nil {
            // gap at end of block: use last photo's time plus 1 min per dragged photo
            let beforeTime = before.currentMetadata.captureTime
            return (before.currentMetadata.captureDate ?? dayKey, beforeTime.map { addMinutes($0, index + 1) })
        }

        let before = before!, after = after!
        // gap between two dated photos: interpolate
        let t = Double(index + 1) / Double(total + 1)

        // Interpolate in UTC to correctly handle photos whose local times span midnight
        let bMs = photoToUTCMillis(before)
        let aMs = photoToUTCMillis(after)
        let utcOffset = before.currentMetadata.utcOffset ?? after.currentMetadata.utcOffset
        if let bMs, let aMs, let utcOffset,
           let local = utcMillisToLocal(bMs + Int64((Double(aMs - bMs) * t).rounded()), utcOffset: utcOffset) {
            return (local.captureDate, local.captureTime)
        }

        // Fallback: naive same-day time interpolation (used when utcOffset is absent)
        let bt = before.currentMetadata.captureTime
        let at = after.currentMetadata.captureTime
        guard let bt, let at else {
            return (dayKey, bt ?? at)
        }
        let bSec = timeToSeconds(bt)
        let aSec = timeToSeconds(at)
        let interpolated = bSec + Int((Double(aSec - bSec) * t).rounded())
        return (dayKey, secondsToTime(interpolated))
    }

    static func interpolateGps(_ before: Photo?, _ after: Photo?, index: Int, total: Int) -> MetadataPatch {
        let bLat = before?.currentMetadata.gpsLat, bLng = before?.currentMetadata.gpsLng
        let aLat = after?.currentMetadata.gpsLat, aLng = after?.currentMetadata.gpsLng
        if let bLat, let bLng, let aLat, let aLng {
            // Linear interpolation is accurate for distances < 100 km
            let t = Double(index + 1) / Double(total + 1)
            return .coords(lat: bLat + (aLat - bLat) * t, lng: bLng + (aLng - bLng) * t)
        }
        if let bLat, let bLng { return .coords(lat: bLat, lng: bLng) }
        if let aLat, let aLng { return .coords(lat: aLat, lng: aLng) }
        return MetadataPatch()
    }

    static func timeToSeconds(_ t: String) -> Int {
        let parts = t.split(separator: ":").map { Int($0) ?? 0 }
        let h = parts.count > 0 ? parts[0] : 0
        let m = parts.count > 1 ? parts[1] : 0
        let s = parts.count > 2 ? parts[2] : 0
        return h * 3600 + m * 60 + s
    }

    static func secondsToTime(_ sec: Int) -> String {
        let s = max(0, sec)
        let h = s / 3600
        let m = (s % 3600) / 60
        let ss = s % 60
        return [h, m, ss].map { DateTimeKit.pad2($0) }.joined(separator: ":")
    }

    static func addMinutes(_ time: String, _ mins: Int) -> String { secondsToTime(timeToSeconds(time) + mins * 60) }
    static func subtractMinutes(_ time: String, _ mins: Int) -> String { secondsToTime(timeToSeconds(time) - mins * 60) }
}
