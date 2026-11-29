import SwiftUI
import Observation
import BackstampCore

enum DropZone { case gapBefore, onPhoto, gapAfter }

/// The in-grid drag state machine: a drag starts once the cursor moves 5px, a
/// ghost copy of the tile follows the cursor, and the tile under the cursor is
/// split into left gap / on-photo / right gap zones at 20% / 80% of its width.
@MainActor
@Observable
final class DragController {
    var draggingIds: [String] = []
    var overTileId: String?
    var overZone: DropZone?
    var ghostFrame: CGRect?
    var ghostPath: String?

    @ObservationIgnored var tileFrames: [String: CGRect] = [:]
    @ObservationIgnored private var dragOffset = CGPoint.zero
    @ObservationIgnored private var ignoreCurrentDrag = false
    @ObservationIgnored private var active = false

    var isDragging: Bool { active }

    func updateFrame(_ id: String, _ rect: CGRect) { tileFrames[id] = rect }
    func removeFrame(_ id: String) { tileFrames.removeValue(forKey: id) }

    /// Called from a tile's drag gesture (minimum distance 5px already applied).
    func dragChanged(photoId: String, start: CGPoint, location: CGPoint, selectedIds: Set<String>, ghostPath: String) {
        if !active {
            if ignoreCurrentDrag { return }
            // Shift-clicks are multi-select, control-clicks are context menus; neither drags.
            let flags = NSEvent.modifierFlags
            if flags.contains(.shift) || flags.contains(.control) {
                ignoreCurrentDrag = true
                return
            }
            active = true
            draggingIds = selectedIds.contains(photoId) ? Array(selectedIds) : [photoId]
            let frame = tileFrames[photoId] ?? CGRect(origin: start, size: CGSize(width: 100, height: 100))
            dragOffset = CGPoint(x: start.x - frame.minX, y: start.y - frame.minY)
            ghostFrame = CGRect(origin: CGPoint(x: location.x - dragOffset.x, y: location.y - dragOffset.y), size: frame.size)
            self.ghostPath = ghostPath
            overTileId = nil
            overZone = nil
        }
        if let g = ghostFrame {
            ghostFrame = CGRect(origin: CGPoint(x: location.x - dragOffset.x, y: location.y - dragOffset.y), size: g.size)
        }
        updateOver(location)
    }

    private func updateOver(_ location: CGPoint) {
        guard let (id, rect) = tileFrames.first(where: { $0.value.contains(location) }) else {
            overTileId = nil
            overZone = nil
            return
        }
        let relX = (location.x - rect.minX) / max(rect.width, 1)
        overTileId = id
        overZone = relX < 0.2 ? .gapBefore : (relX > 0.8 ? .gapAfter : .onPhoto)
    }

    /// Finish the drag. Returns the ids and the tile/zone under the cursor, if any.
    func dragEnded(location: CGPoint) -> (ids: [String], tileId: String, zone: DropZone)? {
        defer {
            active = false
            ignoreCurrentDrag = false
            draggingIds = []
            overTileId = nil
            overZone = nil
            ghostFrame = nil
            ghostPath = nil
        }
        guard active else { return nil }
        updateOver(location)
        guard let tileId = overTileId, let zone = overZone else { return nil }
        let ids = draggingIds
        // Skip if dropping a single photo onto itself
        if zone == .onPhoto, ids.count == 1, ids[0] == tileId { return nil }
        if ids.isEmpty { return nil }
        return (ids, tileId, zone)
    }
}
