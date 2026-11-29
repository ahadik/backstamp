import Foundation

/// Matching semantics: a photo whose instant falls anywhere inside a single
/// track's time span is always matched, interpolating across recording gaps of
/// any size — a gap means the logger failed to record, not that the subject
/// teleported. Tracks are never bridged: separate tracks are separate
/// recordings. `toleranceSecs` therefore only applies beyond a track's ends.
public enum GpxMatching {
    public static let defaultToleranceSecs = 60

    struct TrackMatch {
        var lat: Double
        var lng: Double
        /// Seconds from the target to the nearest recorded fix; ranks overlapping tracks.
        var nearestFixSecs: Int
    }

    static func matchWithin(_ points: [TrackPoint], target: Int, tolerance: Int) -> TrackMatch? {
        if points.isEmpty { return nil }
        var lo = 0
        var hi = points.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if points[mid].timestamp <= target { lo = mid + 1 } else { hi = mid }
        }
        let after = lo < points.count ? points[lo] : nil
        let before = lo > 0 ? points[lo - 1] : nil

        if before == nil, let after {
            let dist = after.timestamp - target
            return dist <= tolerance ? TrackMatch(lat: after.lat, lng: after.lng, nearestFixSecs: dist) : nil
        }
        if let before, after == nil {
            let dist = target - before.timestamp
            return dist <= tolerance ? TrackMatch(lat: before.lat, lng: before.lng, nearestFixSecs: dist) : nil
        }
        if let before, let after {
            let total = after.timestamp - before.timestamp
            if total == 0 {
                return TrackMatch(lat: before.lat, lng: before.lng, nearestFixSecs: target - before.timestamp)
            }
            let t = Double(target - before.timestamp) / Double(total)
            return TrackMatch(
                lat: before.lat + t * (after.lat - before.lat),
                lng: before.lng + t * (after.lng - before.lng),
                nearestFixSecs: min(target - before.timestamp, after.timestamp - target))
        }
        return nil
    }

    /// Best lat/lng for a UTC timestamp within a single track's sorted points.
    public static func matchToTrack(_ points: [TrackPoint], targetUtcSecs: Int, toleranceSecs: Int = defaultToleranceSecs) -> (lat: Double, lng: Double)? {
        guard let m = matchWithin(points, target: targetUtcSecs, tolerance: toleranceSecs) else { return nil }
        return (m.lat, m.lng)
    }

    /// Match against several tracks, each an independently recorded point list.
    /// When more than one covers the target, the one with a recorded fix nearest
    /// in time wins.
    public static func matchToTracks(_ tracks: [[TrackPoint]], targetUtcSecs: Int, toleranceSecs: Int = defaultToleranceSecs) -> (lat: Double, lng: Double)? {
        var best: TrackMatch? = nil
        for points in tracks {
            if let m = matchWithin(points, target: targetUtcSecs, tolerance: toleranceSecs) {
                if best == nil || m.nearestFixSecs < best!.nearestFixSecs { best = m }
            }
        }
        return best.map { ($0.lat, $0.lng) }
    }

    /// Count how many photos from a list would match against a set of tracks.
    /// Only photos with captureDate, captureTime, and timezone are candidates.
    public static func countMatches(_ photos: [Photo], tracks: [[TrackPoint]], toleranceSecs: Int = defaultToleranceSecs) -> (matching: Int, total: Int) {
        var matching = 0
        var total = 0
        for p in photos {
            let m = p.currentMetadata
            guard let d = m.captureDate, let t = m.captureTime, let tz = m.timezone else { continue }
            total += 1
            if let secs = DateTimeKit.toUtcSeconds(date: d, time: t, zone: tz),
               matchToTracks(tracks, targetUtcSecs: secs, toleranceSecs: toleranceSecs) != nil {
                matching += 1
            }
        }
        return (matching, total)
    }

    /// For each photo with date, time and timezone set, the GPS coordinates to
    /// assign. Photos with no timezone or no match are skipped.
    public static func autoTagUpdates(_ photos: [Photo], tracks: [[TrackPoint]], toleranceSecs: Int = defaultToleranceSecs) -> [(id: String, changes: MetadataPatch)] {
        var updates: [(id: String, changes: MetadataPatch)] = []
        for p in photos {
            let m = p.currentMetadata
            guard let d = m.captureDate, let t = m.captureTime, let tz = m.timezone else { continue }
            guard let secs = DateTimeKit.toUtcSeconds(date: d, time: t, zone: tz) else { continue }
            guard let match = matchToTracks(tracks, targetUtcSecs: secs, toleranceSecs: toleranceSecs) else { continue }
            updates.append((p.id, .coords(lat: match.lat, lng: match.lng)))
        }
        return updates
    }

    /// Per-track sorted point lists for the matchers, from session GPX files.
    public static func tracks(from gpxFiles: [GpxFile]) -> [[TrackPoint]] {
        gpxFiles.map { $0.trackPoints.sorted { $0.timestamp < $1.timestamp } }
    }

    /// True when at least one photo in the selection lands on an imported track.
    public static func anyPhotoOverlaps(_ photos: [Photo], tracks: [[TrackPoint]]) -> Bool {
        guard tracks.contains(where: { !$0.isEmpty }) else { return false }
        return photos.contains { p in
            let m = p.currentMetadata
            guard let d = m.captureDate, let t = m.captureTime, let tz = m.timezone else { return false }
            guard let secs = DateTimeKit.toUtcSeconds(date: d, time: t, zone: tz) else { return false }
            return matchToTracks(tracks, targetUtcSecs: secs) != nil
        }
    }
}
