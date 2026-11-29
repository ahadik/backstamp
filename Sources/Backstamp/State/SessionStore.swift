import Foundation
import Observation
import BackstampCore

struct MetadataSnapshotEntry {
    var id: String
    var currentMetadata: Metadata
    var pendingChanges: MetadataPatch?
}

enum SelectMode { case single, shift, cmd }

/// Photos, selection, pending changes, undo history, GPX — the port of
/// SessionContext's reducer, one method per action.
@MainActor
@Observable
final class SessionStore {
    var photos: [Photo] = []
    var selectedIds: Set<String> = []
    var gpxFiles: [GpxFile] = []
    var selectedGpxIds: Set<String> = []
    var applyInProgress = false
    var canRollback = false
    var metadataHistory: [[MetadataSnapshotEntry]] = []

    func photo(_ id: String) -> Photo? { photos.first { $0.id == id } }
    var selectedPhotos: [Photo] { photos.filter { selectedIds.contains($0.id) } }
    var hasPending: Bool { photos.contains { $0.pendingChanges != nil } }

    /// Merge an edit into a photo. The stored offset is derived here, at the single
    /// point every edit passes through.
    private func applyEdit(_ photo: Photo, _ edit: MetadataPatch) -> Photo {
        let changes = DateTimeKit.withDerivedOffset(current: photo.currentMetadata, changes: edit)
        var p = photo
        p.pendingChanges = (photo.pendingChanges ?? MetadataPatch()).merging(changes)
        p.currentMetadata = photo.currentMetadata.applying(changes)
        return p
    }

    /// Photos arriving from the store carry whatever offset was persisted, which
    /// predates the central derivation for edits saved without one.
    private func normalizeRestoredOffsets(_ photos: [Photo]) -> [Photo] {
        photos.map { p in
            guard let pending = p.pendingChanges else { return p }
            let changes = DateTimeKit.withDerivedOffset(current: p.currentMetadata, changes: pending)
            if changes == pending { return p }
            var out = p
            out.pendingChanges = changes
            out.currentMetadata.utcOffset = changes.text(.utcOffset)
            return out
        }
    }

    private func pushHistory(for ids: Set<String>) {
        let snapshot = photos.filter { ids.contains($0.id) }.map {
            MetadataSnapshotEntry(id: $0.id, currentMetadata: $0.currentMetadata, pendingChanges: $0.pendingChanges)
        }
        metadataHistory.append(snapshot)
        if metadataHistory.count > 50 { metadataHistory.removeFirst() }
    }

    // MARK: Import

    func importPhotoProgress(_ photo: Photo) {
        photos.append(photo)
    }

    // MARK: Selection

    func selectSingle(_ id: String) {
        selectedIds = [id]
        selectedGpxIds = []
    }

    func toggleSelect(_ id: String) {
        if selectedIds.contains(id) { selectedIds.remove(id) } else { selectedIds.insert(id) }
        selectedGpxIds = []
    }

    func selectRange(from fromId: String, to toId: String, orderedIds: [String]) {
        guard let a = orderedIds.firstIndex(of: fromId), let b = orderedIds.firstIndex(of: toId) else { return }
        for i in min(a, b)...max(a, b) { selectedIds.insert(orderedIds[i]) }
        selectedGpxIds = []
    }

    /// With ids, selects exactly that set — used when filters limit the visible
    /// photos so hidden ones are never selected invisibly.
    func selectAll(_ ids: [String]? = nil) {
        selectedIds = Set(ids ?? photos.map(\.id))
        selectedGpxIds = []
    }

    func deselectAll() {
        selectedIds = []
    }

    /// Mirrors photo selection: plain click picks one track (and clicking the lone
    /// selected track deselects it), ⌘ toggles, ⇧ extends over the GPX list order.
    func selectGpx(_ id: String, mode: SelectMode = .single) {
        var ids = selectedGpxIds
        switch mode {
        case .single:
            let wasOnly = ids.count == 1 && ids.contains(id)
            ids = wasOnly ? [] : [id]
        case .cmd:
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        case .shift:
            let order = gpxFiles.map(\.id)
            let clicked = order.firstIndex(of: id)
            let last = order.lastIndex { ids.contains($0) }
            if let clicked, let last {
                for i in min(last, clicked)...max(last, clicked) { ids.insert(order[i]) }
            } else {
                ids.insert(id)
            }
        }
        selectedGpxIds = ids
        selectedIds = []
    }

    // MARK: Pending edits

    func setPending(ids: [String], changes: MetadataPatch) {
        let set = Set(ids)
        pushHistory(for: set)
        photos = photos.map { set.contains($0.id) ? applyEdit($0, changes) : $0 }
    }

    func setPendingBatch(_ updates: [(id: String, changes: MetadataPatch)]) {
        let map = Dictionary(updates.map { ($0.id, $0.changes) }, uniquingKeysWith: { _, b in b })
        pushHistory(for: Set(map.keys))
        photos = photos.map { p in
            if let c = map[p.id] { return applyEdit(p, c) }
            return p
        }
    }

    func clearPending(ids: [String]) {
        let set = Set(ids)
        photos = photos.map { p in
            guard set.contains(p.id) else { return p }
            var out = p
            out.pendingChanges = nil
            out.currentMetadata = p.originalMetadata
            return out
        }
    }

    // MARK: Apply / rollback / reset

    func applyStart() { applyInProgress = true }

    func applyComplete(updatedPhotos: [Photo], canRollback: Bool) {
        let byId = Dictionary(uniqueKeysWithValues: updatedPhotos.map { ($0.id, $0) })
        photos = photos.map { byId[$0.id] ?? $0 }
        applyInProgress = false
        self.canRollback = canRollback
    }

    func rollbackComplete(restoredPhotos: [Photo], canRollback: Bool) {
        let byId = Dictionary(uniqueKeysWithValues: restoredPhotos.map { ($0.id, $0) })
        photos = photos.map { byId[$0.id] ?? $0 }
        self.canRollback = canRollback
        metadataHistory = []
    }

    /// Reset is a session-only revert to import values. The store recomputes
    /// pendingChanges against actual disk state, so the reloaded rows are adopted
    /// verbatim.
    func resetPhotos(updatedPhotos: [Photo]) {
        let byId = Dictionary(uniqueKeysWithValues: updatedPhotos.map { ($0.id, $0) })
        photos = photos.map { byId[$0.id] ?? $0 }
    }

    func removePhotos(ids: [String]) {
        let set = Set(ids)
        photos.removeAll { set.contains($0.id) }
        selectedIds = selectedIds.filter { !set.contains($0) }
    }

    func markMissing(ids: [String]) {
        let set = Set(ids)
        photos = photos.map { p in
            guard set.contains(p.id) else { return p }
            var out = p
            out.fileStatus = .missing
            return out
        }
    }

    // MARK: GPX

    func addGpx(_ gpx: GpxFile) {
        if gpxFiles.contains(where: { $0.id == gpx.id }) { return }
        gpxFiles.append(gpx)
    }

    func removeGpx(id: String) {
        gpxFiles.removeAll { $0.id == id }
        selectedGpxIds.remove(id)
    }

    func updateGpxThumbnail(id: String, path: String) {
        gpxFiles = gpxFiles.map { g in
            guard g.id == id else { return g }
            var out = g
            out.thumbnailPath = path
            return out
        }
    }

    // MARK: Ordering & session

    func reorderPhotos(orderedIds: [String]) {
        let byId = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        photos = orderedIds.compactMap { byId[$0] }
    }

    func restoreSession(photos: [Photo], gpxFiles: [GpxFile], canRollback: Bool) {
        self.photos = normalizeRestoredOffsets(photos)
        self.gpxFiles = gpxFiles
        self.canRollback = canRollback
        selectedIds = []
        selectedGpxIds = []
        metadataHistory = []
    }

    /// The store re-read every photo from disk and rebuilt the baseline, so the
    /// reloaded rows replace ours verbatim. The selection survives for photos
    /// that still exist.
    func refreshPhotos(_ photos: [Photo], canRollback: Bool) {
        let ids = Set(photos.map(\.id))
        self.photos = photos
        selectedIds = selectedIds.filter { ids.contains($0) }
        self.canRollback = canRollback
        metadataHistory = []
    }

    func clearSession() {
        photos = []
        selectedIds = []
        gpxFiles = []
        selectedGpxIds = []
        applyInProgress = false
        canRollback = false
        metadataHistory = []
    }

    func undoLastEdit() {
        guard let snapshot = metadataHistory.popLast() else { return }
        let byId = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        photos = photos.map { p in
            guard let saved = byId[p.id] else { return p }
            var out = p
            out.currentMetadata = saved.currentMetadata
            out.pendingChanges = Metadata.diff(original: p.originalMetadata, current: saved.currentMetadata)
            return out
        }
    }
}
