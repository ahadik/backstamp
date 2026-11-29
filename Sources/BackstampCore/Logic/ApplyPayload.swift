import Foundation

/// Per-photo field changes handed to the metadata writer.
public struct ApplyPayload: Sendable {
    public var changes: [String: MetadataPatch]
    public init(changes: [String: MetadataPatch]) { self.changes = changes }
}

public enum ApplyUtils {
    public static func buildApplyPayload(_ photos: [Photo]) -> ApplyPayload {
        var changes: [String: MetadataPatch] = [:]
        for photo in photos {
            guard let p = photo.pendingChanges else { continue }
            let hasPendingDate = p.contains(.captureDate)
            let hasPendingTime = p.contains(.captureTime)
            let hasPendingTimezone = p.contains(.timezone)

            // The writer needs both date and time to write DateTimeOriginal. When only one is
            // being changed, supplement the other from currentMetadata so neither is lost.
            var supplement = MetadataPatch()
            if hasPendingTime, !hasPendingDate, let cd = photo.currentMetadata.captureDate {
                supplement.set(.captureDate, text: cd)
            }
            if hasPendingDate, !hasPendingTime {
                supplement.set(.captureTime, text: photo.currentMetadata.captureTime)
            }

            // Resolve the offset against the full capture instant, not just the date.
            let effectiveDate = hasPendingDate ? p.text(.captureDate) : (supplement.text(.captureDate) ?? photo.currentMetadata.captureDate)
            let effectiveTime = hasPendingTime ? p.text(.captureTime) : (supplement.text(.captureTime) ?? photo.currentMetadata.captureTime)
            let effectiveTimezone = (hasPendingTimezone ? p.text(.timezone) : nil) ?? photo.currentMetadata.timezone

            let utcOffset = DateTimeKit.utcOffsetFor(date: effectiveDate, time: effectiveTime, zone: effectiveTimezone)

            var merged = p.merging(supplement)
            if hasPendingDate || hasPendingTime || hasPendingTimezone {
                merged.set(.utcOffset, text: utcOffset)
            }
            changes[photo.id] = merged
        }
        return ApplyPayload(changes: changes)
    }

    /// Group per-photo updates by identical payload so the common case is a
    /// single store call.
    public static func groupUpdates(_ updates: [(id: String, changes: MetadataPatch)]) -> [(ids: [String], changes: MetadataPatch)] {
        var order: [String] = []
        var groups: [String: (ids: [String], changes: MetadataPatch)] = [:]
        for u in updates {
            let key = u.changes.groupingKey
            if var g = groups[key] {
                g.ids.append(u.id)
                groups[key] = g
            } else {
                groups[key] = ([u.id], u.changes)
                order.append(key)
            }
        }
        return order.map { groups[$0]! }
    }
}
