import Foundation

/// A pick position on the map: snapped onto a GPX track (gpxId set, with its
/// interpolated instant) or a free drop anywhere else (gpxId nil, no time).
public struct ScrubSnap: Hashable, Sendable {
    public var gpxId: String?
    public var lat: Double
    public var lng: Double
    /// Interpolated UTC epoch seconds, or nil when the track carries no usable times.
    public var timestampUtcSecs: Int?

    public init(gpxId: String?, lat: Double, lng: Double, timestampUtcSecs: Int?) {
        self.gpxId = gpxId; self.lat = lat; self.lng = lng; self.timestampUtcSecs = timestampUtcSecs
    }
}

public struct NearestPoint: Sendable {
    public var lat: Double
    public var lng: Double
    public var timestampUtcSecs: Int?
    /// Squared distance from the cursor in latitude-scaled degrees; ranks candidates.
    public var dist2: Double
}

public struct ScrubConfirm: Hashable, Sendable {
    public var photoCount: Int
    /// Photos whose existing time or location the click would replace.
    public var overwriteCount: Int
    public var setsTime: Bool
    /// True for a track snap, false for a free drop elsewhere on the map.
    public var fromTrack: Bool
}

public struct ScrubPlan: Sendable {
    public var updates: [(id: String, changes: MetadataPatch)]
    /// Nil when the edit can apply silently: a single photo with nothing to replace.
    public var confirm: ScrubConfirm?
}

/// The GPX track scrubber: hover near a rendered track, snap to the nearest
/// point *on* the line, and click to stamp the selected photos with that
/// position and its interpolated capture time.
public enum TrackScrub {
    /// Nearest point on the polyline through `points` (in draw order) to `cursor`.
    /// Distances use a local equirectangular frame around the cursor.
    public static func nearestPointOnTrack(_ points: [TrackPoint], cursorLat: Double, cursorLng: Double) -> NearestPoint? {
        if points.isEmpty { return nil }
        let cosLat = cos(cursorLat * .pi / 180)
        let px: (TrackPoint) -> Double = { ($0.lng - cursorLng) * cosLat }
        let py: (TrackPoint) -> Double = { $0.lat - cursorLat }

        if points.count == 1 {
            let p = points[0]
            let x = px(p), y = py(p)
            return NearestPoint(lat: p.lat, lng: p.lng, timestampUtcSecs: p.timestamp, dist2: x * x + y * y)
        }

        var best: NearestPoint? = nil
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let ax = px(a), ay = py(a)
            let dx = px(b) - ax, dy = py(b) - ay
            let len2 = dx * dx + dy * dy
            // Project the origin (cursor) onto the segment, clamped to its ends.
            let t = len2 == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / len2))
            let sx = ax + t * dx, sy = ay + t * dy
            let dist2 = sx * sx + sy * sy
            if best == nil || dist2 < best!.dist2 {
                let ts = Int((Double(a.timestamp) + t * Double(b.timestamp - a.timestamp)).rounded())
                best = NearestPoint(
                    lat: a.lat + t * (b.lat - a.lat),
                    lng: a.lng + t * (b.lng - a.lng),
                    timestampUtcSecs: ts,
                    dist2: dist2)
            }
        }
        return best
    }

    /// Nearest snap across several tracks; the closest track wins.
    public static func nearestPointOnTracks(_ tracks: [(id: String, points: [TrackPoint])], cursorLat: Double, cursorLng: Double) -> ScrubSnap? {
        var best: (NearestPoint, String)? = nil
        for track in tracks {
            if let near = nearestPointOnTrack(track.points, cursorLat: cursorLat, cursorLng: cursorLng),
               best == nil || near.dist2 < best!.0.dist2 {
                best = (near, track.id)
            }
        }
        guard let (near, id) = best else { return nil }
        return ScrubSnap(gpxId: id, lat: near.lat, lng: near.lng, timestampUtcSecs: near.timestampUtcSecs)
    }

    /// Per-photo pending changes for stamping `snap` onto `photos`. Location is
    /// always set; time only when the snap has one. The wall clock is expressed in
    /// the photo's own timezone when set, else the GPX file's, else UTC.
    public static func buildScrubChanges(_ photos: [Photo], snap: ScrubSnap, gpxTimezone: String?) -> [(id: String, changes: MetadataPatch)] {
        photos.map { photo in
            var changes = MetadataPatch.coords(lat: snap.lat, lng: snap.lng)
            if let secs = snap.timestampUtcSecs {
                let zone = photo.currentMetadata.timezone ?? gpxTimezone ?? "UTC"
                if let wall = DateTimeKit.wallClockFromUtcSeconds(secs, zone: zone) {
                    changes.set(.captureDate, text: wall.date)
                    changes.set(.captureTime, text: wall.time)
                    changes.set(.timezone, text: zone)
                    changes.set(.utcOffset, text: wall.utcOffset)
                }
            }
            return (photo.id, changes)
        }
    }

    /// Build the change set for a scrub click and decide whether it needs
    /// confirmation: always for more than one photo, and for a single photo
    /// whenever a value it already carries would be replaced.
    public static func planScrubApply(_ photos: [Photo], snap: ScrubSnap, gpxTimezone: String?) -> ScrubPlan {
        let setsTime = snap.timestampUtcSecs != nil
        let overwriteCount = photos.filter { p in
            let m = p.currentMetadata
            let hasLocation = m.gpsLat != nil || m.gpsLng != nil
            let hasTime = m.captureDate != nil || m.captureTime != nil
            return hasLocation || (setsTime && hasTime)
        }.count
        let confirm: ScrubConfirm? = (photos.count > 1 || overwriteCount > 0)
            ? ScrubConfirm(photoCount: photos.count, overwriteCount: overwriteCount, setsTime: setsTime, fromTrack: snap.gpxId != nil)
            : nil
        return ScrubPlan(updates: buildScrubChanges(photos, snap: snap, gpxTimezone: gpxTimezone), confirm: confirm)
    }

    public static func confirmMessage(_ c: ScrubConfirm) -> String {
        let what = c.setsTime ? "time and location" : "location"
        let target = c.fromTrack ? "this track point" : "this point"
        if c.photoCount == 1 {
            return "This photo already has a \(c.setsTime ? "time or location" : "location") set. Replace it with \(target)?"
        }
        let base = "Set the \(what) of \(c.photoCount) photos to \(target)?"
        if c.overwriteCount == 0 { return base }
        let has = c.overwriteCount == 1 ? "1 of them already has" : "\(c.overwriteCount) of them already have"
        return "\(base) \(has) existing values that will be replaced."
    }
}
