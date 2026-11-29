import SwiftUI
import AppKit
import Observation
import BackstampCore

struct ApplyError: Hashable, Identifiable {
    var photoId: String
    var filePath: String
    var error: String
    var id: String { photoId }
}

enum ApplyPhase: Equatable {
    case idle
    case applying(done: Int, total: Int, errors: [ApplyError])
    case undoing(done: Int, total: Int)
    case complete(errors: [ApplyError])
    case cancelled

    var isIdle: Bool { self == .idle }
}

/// Progress of a long-running import or refresh job, as the progress sheet shows it.
struct JobState: Equatable {
    var isOpen = false
    var done = 0
    var total = 0
    var skipped = 0
    var isComplete = false
    /// Cancel requested; the backend is finishing the in-flight file and cleaning up.
    var isCancelling = false
    /// Job ended because the user cancelled it.
    var isCancelled = false
    var errors: [String] = []
    static let idle = JobState()
}

/// One entry per GPX drop gesture. The dialog opens immediately in "processing"
/// state and is updated in place once parsing and match-counting finish.
enum PendingGpxImport: Identifiable {
    case processing(id: Int, fileCount: Int)
    case ready(id: Int, gpxFiles: [GpxFile], tracks: [[TrackPoint]], matchCount: Int, totalCount: Int, preview: NSImage?)

    var id: Int {
        switch self {
        case .processing(let id, _): return id
        case .ready(let id, _, _, _, _, _): return id
        }
    }
}

struct PendingSidecarSearch {
    var rawsWithoutXmp: [String]
    var allRawPaths: [String]
    var sidecarMap: [String: String]
    var gpxPaths: [String]
}

/// Everything captured at drop time, held while the drop settings dialog is
/// open so the drop can be applied on Accept or discarded entirely on Cancel.
struct PendingDrop {
    var draggingIds: [String]
    var draggingPhotos: [Photo]
    var target: DropTarget
    var targetPhoto: Photo?
    var neighborBefore: Photo?
    var neighborAfter: Photo?
}

/// The application: the backend plus the three stores, and the orchestration of
/// imports, applies, dialogs and keyboard shortcuts on top of them.
@MainActor
@Observable
final class AppModel {
    nonisolated(unsafe) static var shared: AppModel!

    let backend: Backend?
    var startupError: String?
    let session = SessionStore()
    let ui = UIStore()
    let corpus = CorpusStore()
    let drag = DragController()

    var sessionLoading = true
    var applyPhase: ApplyPhase = .idle
    var rollbackError: String?
    var isRollingBack = false

    // Import / refresh
    var importState = JobState.idle
    var refreshState = JobState.idle
    var dropOverlayLabel: String?
    var pendingGpxImports: [PendingGpxImport] = []
    var gpxImportError: String?
    var pendingSidecarSearch: PendingSidecarSearch?
    var sidecarMissingNotice: [String]?
    private var gpxBatchId = 0

    // Drag-and-drop inheritance
    var pendingDrop: PendingDrop?
    var cloneSettings = DropSettings.default
    var gapSettings = DropSettings.default

    // Preview (Space)
    var previewOpen = false
    var previewIndex = 0

    // Dev log
    var devEntries: [DevLogEntry] = []
    var devLogOpen = false

    // Timezone reconciler bookkeeping
    @ObservationIgnored private var tzInFlight = Set<String>()
    @ObservationIgnored private var tzUnresolvable = Set<String>()

    init() {
        let resourceDirs = AppModel.resourceDirectories()
        do {
            // BACKSTAMP_APP_DATA points the app at an alternate data directory (used for testing).
            let dataDir = ProcessInfo.processInfo.environment["BACKSTAMP_APP_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Backend.defaultAppDataDir()
            backend = try Backend(appDataDir: dataDir, resourceDirs: resourceDirs)
        } catch {
            backend = nil
            startupError = ErrorReporter.formatErrorMessage(error)
        }
        AppModel.shared = self
        ErrorReporter.handler = { [weak self] message in self?.ui.error = message }
        DevLog.shared.onChange = { [weak self] entries in self?.devEntries = entries }
        ui.persistSetting = { [weak self] key, value in
            self?.perform(key == "ui.workingTimezone" ? "Failed to save the working timezone preference"
                          : key == "ui.gridColumns" ? "Failed to save the grid layout preference"
                          : "Failed to save the map panel size preference") { [weak self] in
                try self?.backend?.setSetting(key, value)
            }
        }
    }

    /// Where the bundled ExifTool script may live: the app bundle's Resources, a
    /// BACKSTAMP_RESOURCES override, and the repository's Resources/exiftool
    /// folder for dev runs from the source tree.
    static func resourceDirectories() -> [URL] {
        var dirs: [URL] = []
        if let r = Bundle.main.resourceURL { dirs.append(r) }
        if let env = ProcessInfo.processInfo.environment["BACKSTAMP_RESOURCES"] { dirs.append(URL(fileURLWithPath: env)) }
        let source = URL(fileURLWithPath: #filePath)   // <repo>/Sources/Backstamp/App/AppModel.swift
        let repo = source.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        dirs.append(repo.appendingPathComponent("Resources/exiftool"))
        return dirs
    }

    // MARK: Backend helpers ------------------------------------------------------

    /// Run blocking backend work off the main thread; failures surface in the error dialog.
    func perform(_ context: String, _ work: @escaping @Sendable () throws -> Void) {
        Task.detached(priority: .userInitiated) {
            do { try work() } catch { ErrorReporter.report(context, error) }
        }
    }

    func performAsync<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try work() }.value
    }

    /// Queue an edit in the session and persist it to the store.
    func setPending(ids: [String], changes: MetadataPatch, context: String) {
        session.setPending(ids: ids, changes: changes)
        persistPending(ids: ids, changes: changes, context: context)
    }

    func setPendingBatch(_ updates: [(id: String, changes: MetadataPatch)], context: String) {
        session.setPendingBatch(updates)
        persistPendingUpdates(updates, context: context)
    }

    func persistPending(ids: [String], changes: MetadataPatch, context: String) {
        let backend = backend
        perform(context) { try backend?.setPendingChanges(photoIds: ids, changes: changes) }
    }

    /// Changes can differ per photo, so they're grouped by identical payloads to
    /// keep the common case a single store call.
    func persistPendingUpdates(_ updates: [(id: String, changes: MetadataPatch)], context: String) {
        for group in ApplyUtils.groupUpdates(updates) {
            persistPending(ids: group.ids, changes: group.changes, context: context)
        }
    }

    func resolveTimezone(lat: Double, lng: Double) async -> String? {
        guard let backend else { return nil }
        let tz = await Task.detached { backend.resolveTimezone(lat: lat, lng: lng) }.value
        return tz.isEmpty ? nil : tz
    }

    // MARK: Startup -----------------------------------------------------------

    func start() async {
        guard let backend else { sessionLoading = false; return }
        do {
            let loaded = try await performAsync { try backend.loadSession() }
            session.restoreSession(photos: loaded.photos, gpxFiles: loaded.gpxFiles, canRollback: loaded.canRollback)
            ui.restore(workingTimezone: loaded.workingTimezone, gridColumns: loaded.gridColumns, mapPanelHeight: loaded.mapPanelHeight)
        } catch {
            ErrorReporter.report("Failed to restore the previous session", error)
        }
        sessionLoading = false

        Task {
            do { corpus.load(try await performAsync { try backend.loadCorpus() }) }
            catch { ErrorReporter.report("Failed to load saved camera and film lists", error) }
        }
        // Remembered per-drop-kind dialog choices; a missing or unreadable preference
        // silently falls back to defaults.
        Task {
            if let raw = try? await performAsync({ try backend.getSetting("ui.dropSettings.clone") }) { cloneSettings = DropSettings.parse(raw) }
            if let raw = try? await performAsync({ try backend.getSetting("ui.dropSettings.gap") }) { gapSettings = DropSettings.parse(raw) }
        }
    }

    func reloadSession() async throws -> SessionLoadResult {
        guard let backend else { throw DatabaseError("backend unavailable") }
        return try await performAsync { try backend.loadSession() }
    }

    // MARK: Timezone reconciler ---------------------------------------------------

    /// Keeps a photo's timezone consistent with its location: a photo edited this
    /// session that ends up with coordinates and a date but no zone gets the zone
    /// resolved from its coordinates. Pristine imports and photos that already
    /// carry a zone are left alone.
    func reconcileTimezones() {
        for photo in session.photos {
            let m = photo.currentMetadata
            guard photo.pendingChanges != nil, m.timezone == nil, let _ = m.captureDate,
                  let lat = m.gpsLat, let lng = m.gpsLng else { continue }
            let key = "\(photo.id)|\(lat)|\(lng)"
            if tzInFlight.contains(key) || tzUnresolvable.contains(key) { continue }
            tzInFlight.insert(key)
            let id = photo.id
            Task {
                let tz = await resolveTimezone(lat: lat, lng: lng)
                tzInFlight.remove(key)
                guard let tz else { tzUnresolvable.insert(key); return }
                // The photo may have moved on while we waited: only fill a still-empty slot.
                guard let latest = session.photo(id) else { return }
                let lm = latest.currentMetadata
                if lm.timezone != nil || lm.gpsLat != lat || lm.gpsLng != lng { return }
                setPending(ids: [id], changes: .text(.timezone, tz), context: "Failed to save timezone edits")
            }
        }
    }

    // MARK: Apply / rollback / reset / clear ------------------------------------

    var applyBusy: Bool { session.applyInProgress || !applyPhase.isIdle }

    func apply() {
        guard let backend else { return }
        let payload = ApplyUtils.buildApplyPayload(session.photos)
        if payload.changes.isEmpty { return }
        session.applyStart()
        applyPhase = .applying(done: 0, total: payload.changes.count, errors: [])
        let canRollback = session.canRollback
        let model = self
        Task.detached {
            do {
                try backend.applyChanges(payload) { event in
                    Task { @MainActor in model.handleApplyEvent(event) }
                }
            } catch {
                FileHandle.standardError.write(Data("[TopBar] applyChanges failed: \(error)\n".utf8))
                await MainActor.run {
                    model.session.applyComplete(updatedPhotos: [], canRollback: canRollback)
                    model.applyPhase = .idle
                }
            }
        }
    }

    private func handleApplyEvent(_ event: ApplyEvent) {
        switch event {
        case .progress(let done, _, let photoId, let filePath, let success, let error):
            guard case .applying(_, let total, var errors) = applyPhase else { return }
            if !success { errors.append(ApplyError(photoId: photoId, filePath: filePath, error: error ?? "Unknown error")) }
            applyPhase = .applying(done: done, total: total, errors: errors)
        case .undoProgress(let done, let total):
            applyPhase = .undoing(done: done, total: total)
        case .complete(let failed):
            Task {
                do {
                    let loaded = try await reloadSession()
                    session.applyComplete(updatedPhotos: loaded.photos, canRollback: loaded.canRollback)
                } catch {
                    ErrorReporter.report("Failed to refresh photos after applying changes", error)
                    session.applyComplete(updatedPhotos: [], canRollback: true)
                }
                applyPhase = .complete(errors: failed.map { ApplyError(photoId: $0.photoId, filePath: $0.filePath, error: $0.error) })
            }
        case .cancelled:
            session.applyComplete(updatedPhotos: [], canRollback: session.canRollback)
            applyPhase = .cancelled
        }
    }

    func cancelApply() {
        if case .applying(let done, _, _) = applyPhase {
            applyPhase = .undoing(done: 0, total: done)
        }
        let backend = backend
        perform("Failed to cancel the apply operation") { backend?.applyCancel() }
    }

    func dismissApply() { applyPhase = .idle }

    func rollback() async {
        guard let backend else { return }
        isRollingBack = true
        rollbackError = nil
        applyPhase = .undoing(done: 0, total: 0)
        do {
            let result = try await performAsync { try backend.rollback() }
            let loaded = try await reloadSession()
            session.rollbackComplete(restoredPhotos: loaded.photos, canRollback: result.canRollback)
            if !result.failedFiles.isEmpty {
                rollbackError = "Roll Back failed for \(result.failedFiles.count) file(s)."
                applyPhase = .idle
            } else {
                applyPhase = .complete(errors: [])
            }
        } catch {
            rollbackError = ErrorReporter.formatErrorMessage(error)
            applyPhase = .idle
        }
        isRollingBack = false
    }

    func clearSession() async {
        guard let backend else { return }
        do {
            try await performAsync { try backend.clearSession() }
            session.clearSession()
            ui.restore(workingTimezone: "America/Los_Angeles", gridColumns: 5, mapPanelHeight: 200)
        } catch {
            rollbackError = ErrorReporter.formatErrorMessage(error)
        }
    }

    func resetPhotos(ids: [String]) async {
        guard let backend else { return }
        do {
            _ = try await performAsync { try backend.resetPhotos(ids) }
            // Reload so pendingChanges reflects the store's disk-aware recompute.
            let loaded = try await reloadSession()
            session.resetPhotos(updatedPhotos: loaded.photos)
        } catch {
            rollbackError = ErrorReporter.formatErrorMessage(error)
        }
    }

    func removeSelected() {
        let ids = Array(session.selectedIds)
        if ids.isEmpty { return }
        let backend = backend
        perform("Failed to remove photos") { try backend?.removePhotos(ids) }
        session.removePhotos(ids: ids)
    }

    func removePhoto(id: String) {
        session.removePhotos(ids: [id])
        let backend = backend
        perform("Failed to remove the photo") { try backend?.removePhotos([id]) }
    }

    // MARK: Refresh from disk -------------------------------------------------------

    func startRefresh() {
        guard let backend else { return }
        let model = self
        Task.detached {
            do {
                try backend.refreshPhotos { event in
                    Task { @MainActor in model.handleRefreshEvent(event) }
                }
            } catch {
                ErrorReporter.report("Failed to refresh metadata from disk", error)
            }
        }
    }

    private func handleRefreshEvent(_ event: RefreshEvent) {
        switch event {
        case .start(let total):
            refreshState = JobState(isOpen: true, total: total)
        case .progress(let done, let total, let error):
            refreshState.done = done
            refreshState.total = total
            if let error { refreshState.errors.append(error) }
        case .complete(_, _, let cancelled):
            Task {
                do {
                    let loaded = try await reloadSession()
                    session.refreshPhotos(loaded.photos, canRollback: loaded.canRollback)
                } catch {
                    ErrorReporter.report("Failed to reload photos after refreshing metadata", error)
                }
                refreshState.isComplete = true
                refreshState.isCancelling = false
                refreshState.isCancelled = cancelled
            }
        }
    }

    func cancelRefresh() {
        refreshState.isCancelling = true
        backend?.refreshCancel()
    }

    func dismissRefresh() { refreshState = .idle }

    // MARK: Import ------------------------------------------------------------------

    func importPhotosFromPicker() {
        let paths = FilePickers.pickImportFiles()
        if paths.isEmpty { return }
        Task { await handleFinderDrop(paths) }
    }

    func importFolderFromPicker() {
        let paths = FilePickers.pickImportFolders()
        if paths.isEmpty { return }
        Task { await handleFinderDrop(paths) }
    }

    /// Overlay wording based on what's being dragged: photos, GPX tracks, folders, or a mix.
    static func dropOverlayLabel(for paths: [String]) -> String {
        var hasPhoto = false, hasGpx = false, hasFolder = false
        for path in paths {
            let name = (path as NSString).lastPathComponent
            guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { hasFolder = true; continue }
            let ext = name[name.index(after: dot)...].lowercased()
            if supportedPhotoExtensions.contains(ext) || ext == "xmp" { hasPhoto = true }
            else if gpxExtensions.contains(ext) { hasGpx = true }
        }
        if hasFolder && !hasPhoto && !hasGpx { return paths.count == 1 ? "Drop folder to import" : "Drop folders to import" }
        if hasGpx && !hasPhoto && !hasFolder { return paths.count == 1 ? "Drop GPX file to import" : "Drop GPX files to import" }
        if hasPhoto && !hasGpx && !hasFolder { return "Drop photos to import" }
        return "Drop files to import"
    }

    func handleFinderDrop(_ rawInputPaths: [String]) async {
        guard let backend else { return }
        let paths: [String]
        do {
            paths = try await performAsync { backend.expandImportPaths(rawInputPaths) }
        } catch {
            ErrorReporter.report("Failed to read dropped folders", error)
            return
        }

        var rawPaths: [String] = [], regular: [String] = [], xmpPaths: [String] = [], gpxPaths: [String] = []
        for path in paths {
            let ext = fileExtension(of: path)
            if rawPhotoExtensions.contains(ext) { rawPaths.append(path) }
            else if supportedPhotoExtensions.contains(ext) { regular.append(path) }
            else if ext == "xmp" { xmpPaths.append(path) }
            else if gpxExtensions.contains(ext) { gpxPaths.append(path) }
        }

        // Build sidecar map from XMP files dropped alongside RAW files, matched on
        // the full path minus extension (directory-aware, case-insensitive).
        func stem(_ p: String) -> String { ((p as NSString).deletingPathExtension).lowercased() }
        var xmpByStem: [String: String] = [:]
        for xmp in xmpPaths { xmpByStem[stem(xmp)] = xmp }
        var sidecarMap: [String: String] = [:]
        var rawsWithoutXmp: [String] = []
        for raw in rawPaths {
            if let m = xmpByStem[stem(raw)] { sidecarMap[raw] = m } else { rawsWithoutXmp.append(raw) }
        }
        let allRawPaths = regular + rawPaths

        if !rawsWithoutXmp.isEmpty {
            pendingSidecarSearch = PendingSidecarSearch(rawsWithoutXmp: rawsWithoutXmp, allRawPaths: allRawPaths, sidecarMap: sidecarMap, gpxPaths: gpxPaths)
        } else {
            startImport(paths: allRawPaths, sidecarMap: sidecarMap)
            await handleGpxDrop(gpxPaths)
        }
    }

    func startImport(paths: [String], sidecarMap: [String: String]) {
        guard !paths.isEmpty, let backend else { return }
        backend.importPhotos(paths: paths, sidecarMap: sidecarMap) { [weak self] event in
            Task { @MainActor in self?.handleImportEvent(event) }
        }
    }

    private func handleImportEvent(_ event: ImportEvent) {
        switch event {
        case .start(let total):
            if total == 0 { return }
            importState = JobState(isOpen: true, total: total)
        case .progress(let done, let total, let photo, let error):
            if let photo { session.importPhotoProgress(photo) }
            importState.done = done
            importState.total = total
            if let error { importState.errors.append(error) }
        case .complete(_, let skipped, let cancelled, let removedIds):
            if cancelled, !removedIds.isEmpty { session.removePhotos(ids: removedIds) }
            importState.isComplete = true
            importState.isCancelling = false
            importState.isCancelled = cancelled
            importState.skipped = skipped
        }
    }

    func cancelImport() {
        importState.isCancelling = true
        backend?.importCancel()
    }

    func dismissImport() { importState = .idle }

    /// Resolve the "Search for XMP sidecars?" prompt.
    func resolveSidecarSearch(search: Bool) {
        guard let pending = pendingSidecarSearch, let backend else { return }
        pendingSidecarSearch = nil
        Task {
            var map = pending.sidecarMap
            if search {
                do {
                    let result = try await performAsync { backend.findXmpSidecars(pending.rawsWithoutXmp) }
                    map.merge(result.found) { _, b in b }
                    if !result.missing.isEmpty { sidecarMissingNotice = result.missing }
                } catch {
                    ErrorReporter.report("Failed to search for XMP sidecars", error)
                    return
                }
            }
            startImport(paths: pending.allRawPaths, sidecarMap: map)
            await handleGpxDrop(pending.gpxPaths)
        }
    }

    // MARK: GPX ---------------------------------------------------------------------

    func handleGpxDrop(_ paths: [String]) async {
        guard !paths.isEmpty, let backend else { return }
        gpxBatchId += 1
        let batchId = gpxBatchId
        pendingGpxImports.append(.processing(id: batchId, fileCount: paths.count))

        var imported: [GpxFile] = []
        var errors: [String] = []
        for path in paths {
            do {
                var gpx = try await performAsync { try backend.importGpx(path: path) }
                gpx.thumbnailPath = nil
                session.addGpx(gpx)
                if !gpx.trackPoints.isEmpty { Task { await saveGpxThumbnail(gpx) } }
                imported.append(gpx)
            } catch {
                errors.append("\((path as NSString).lastPathComponent): \(ErrorReporter.formatErrorMessage(error))")
            }
        }
        if !errors.isEmpty { gpxImportError = errors.joined(separator: "\n") }
        if imported.isEmpty {
            pendingGpxImports.removeAll { $0.id == batchId }
            return
        }

        // Prefetch the combined-routes preview while the processing dialog is up.
        let tracks = GpxMatching.tracks(from: imported)
        let preview = await MapSnapshots.routeImage(
            tracks: imported.map(\.trackPoints), size: CGSize(width: 400, height: 200), scale: 2,
            colors: MapSnapshots.previewRouteColors, lineWidth: 3, padding: 30, appearance: nil)
        let counts = GpxMatching.countMatches(session.photos, tracks: tracks)
        pendingGpxImports = pendingGpxImports.map { item in
            guard item.id == batchId else { return item }
            return .ready(id: batchId, gpxFiles: imported, tracks: tracks, matchCount: counts.matching, totalCount: counts.total, preview: preview)
        }
    }

    /// Render the route thumbnail for a GPX tile and store it next to the photo thumbnails.
    private func saveGpxThumbnail(_ gpx: GpxFile) async {
        guard let backend else { return }
        guard let image = await MapSnapshots.routeImage(
            tracks: [gpx.trackPoints], size: CGSize(width: 400, height: 200), scale: 1,
            colors: [NSColor(hex: "#3bb2d0")], lineWidth: 2, padding: 20, appearance: NSAppearance(named: .darkAqua)),
              let data = MapSnapshots.jpegData(image, quality: 0.9) else { return }
        do {
            let path = try await performAsync { try backend.saveGpxThumbnail(id: gpx.id, data: data) }
            ImageCache.shared.invalidate(path)
            session.updateGpxThumbnail(id: gpx.id, path: path)
        } catch {
            FileHandle.standardError.write(Data("[fetchAndSaveGpxThumbnail] \(error)\n".utf8))
        }
    }

    func resolveGpxImport(_ item: PendingGpxImport, autoTag: Bool) {
        guard case .ready(_, let gpxFiles, let tracks, _, _, _) = item else { return }
        if autoTag {
            let updates = GpxMatching.autoTagUpdates(session.photos, tracks: tracks)
            if !updates.isEmpty { setPendingBatch(updates, context: "Failed to save location edits") }
        }
        if let first = gpxFiles.first { session.selectGpx(first.id, mode: .single) }
        pendingGpxImports.removeAll { $0.id == item.id }
    }

    func removeGpx(id: String) {
        let backend = backend
        perform("Failed to remove the GPX file") { try backend?.removeGpx(id: id) }
        session.removeGpx(id: id)
    }

    // MARK: Drag-and-drop inheritance ------------------------------------------------

    private var allOrderedIds: [String] {
        Selectors.flatOrderedIds(Selectors.groupPhotosByDay(session.photos, workingTimezone: ui.workingTimezone))
    }

    /// Handle a completed in-grid drag. No Date drops only clear date/time (no
    /// dialog); ⌘-drops apply the remembered settings; everything else asks.
    func handleDrop(draggingIds: [String], target: DropTarget, metaKey: Bool) {
        let draggingPhotos = draggingIds.compactMap { session.photo($0) }
        var targetPhoto: Photo? = nil
        var before: Photo? = nil
        var after: Photo? = nil
        switch target {
        case .photo(let id): targetPhoto = session.photo(id)
        case .gap(let gap):
            before = gap.beforeId.flatMap { session.photo($0) }
            after = gap.afterId.flatMap { session.photo($0) }
        }
        let drop = PendingDrop(draggingIds: draggingIds, draggingPhotos: draggingPhotos, target: target, targetPhoto: targetPhoto, neighborBefore: before, neighborAfter: after)
        let isNoDate: Bool
        if case .gap(let gap) = target, gap.dayKey == Selectors.noDateKey { isNoDate = true } else { isNoDate = false }
        if isNoDate || metaKey {
            applyDrop(drop, settings: target.isPhoto ? cloneSettings : gapSettings)
            return
        }
        pendingDrop = drop
    }

    /// Resolve the drop settings dialog: nil means cancelled (the drop never happened).
    func resolvePendingDrop(_ settings: DropSettings?) {
        guard let drop = pendingDrop else { return }
        pendingDrop = nil
        guard let settings else { return }
        let kind = drop.target.isPhoto ? "clone" : "gap"
        if drop.target.isPhoto { cloneSettings = settings } else { gapSettings = settings }
        let backend = backend
        let json = settings.serialized()
        perform("Failed to save the drop preferences") { try backend?.setSetting("ui.dropSettings.\(kind)", json) }
        applyDrop(drop, settings: settings)
    }

    /// Commits a drop: writes the inherited metadata and reorders the grid.
    func applyDrop(_ drop: PendingDrop, settings: DropSettings) {
        let changes = Inheritance.computeInheritance(
            draggingPhotos: drop.draggingPhotos, target: drop.target, targetPhoto: drop.targetPhoto,
            neighborBefore: drop.neighborBefore, neighborAfter: drop.neighborAfter, settings: settings)
        let updates = drop.draggingIds.compactMap { id in changes[id].map { (id: id, changes: $0) } }
        if !updates.isEmpty {
            for u in updates { persistPending(ids: [u.id], changes: u.changes, context: "Failed to save photo edits") }
            session.setPendingBatch(updates)
        }

        // Reordering splices into the full order so photos hidden by a filter keep
        // their positions instead of being dropped from the session.
        let dragging = Set(drop.draggingIds)
        let without = allOrderedIds.filter { !dragging.contains($0) }
        var insertIdx: Int
        switch drop.target {
        case .photo(let id):
            insertIdx = without.firstIndex(of: id).map { $0 + 1 } ?? without.count
        case .gap(let gap):
            if let after = gap.afterId {
                insertIdx = without.firstIndex(of: after) ?? without.count
            } else if let before = gap.beforeId {
                insertIdx = without.firstIndex(of: before).map { $0 + 1 } ?? without.count
            } else {
                insertIdx = without.count
            }
        }
        let newOrder = Array(without[..<insertIdx]) + drop.draggingIds + Array(without[insertIdx...])
        session.reorderPhotos(orderedIds: newOrder)
        let backend = backend
        perform("Failed to save the new photo order") { try backend?.reorderPhotos(newOrder) }
    }

    // MARK: Preview & keyboard ------------------------------------------------------

    var previewPhotos: [Photo] {
        Selectors.selectedPhotosInGridOrder(session.photos, selectedIds: session.selectedIds, filters: ui.photoFilters, workingTimezone: ui.workingTimezone)
    }

    var previewGpxFiles: [GpxFile] {
        if !previewPhotos.isEmpty { return [] }
        if session.selectedGpxIds.isEmpty { return [] }
        return session.gpxFiles.filter { session.selectedGpxIds.contains($0.id) }
    }

    var canPreview: Bool { !previewPhotos.isEmpty || !previewGpxFiles.isEmpty }

    /// Visible photo ids in grid order, for ⌘A and ⇧-ranges.
    var visibleOrderedIds: [String] {
        let visible = Selectors.filterPhotos(session.photos, filters: ui.photoFilters, workingTimezone: ui.workingTimezone)
        return Selectors.flatOrderedIds(Selectors.groupPhotosByDay(visible, workingTimezone: ui.workingTimezone))
    }

    /// Commit whatever the user is mid-typing in a field by ending editing;
    /// every inspector input saves on blur.
    func commitInspectorEdits() {
        if let window = NSApp.keyWindow, window.firstResponder is NSTextView {
            window.makeFirstResponder(nil)
        }
    }

    static func textEntryHasFocus() -> Bool {
        guard let window = NSApp.keyWindow else { return false }
        return window.firstResponder is NSTextView || window.firstResponder is NSTextField
    }

    /// Document-level key handling: Space toggles the preview, arrows step it,
    /// ⌘A selects the visible photos, Escape deselects. Returns true when consumed.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        let debug = ProcessInfo.processInfo.environment["BACKSTAMP_MAPDEBUG"] != nil
        if debug {
            FileHandle.standardError.write(Data("[key] code=\(event.keyCode) chars=\(event.charactersIgnoringModifiers ?? "") window=\(event.window != nil) main=\(event.window?.isMainWindow ?? false) sheet=\(event.window?.attachedSheet != nil) firstResponder=\(String(describing: event.window?.firstResponder.map { type(of: $0) })) textEntry=\(AppModel.textEntryHasFocus())\n".utf8))
        }
        guard !sessionLoading, let window = event.window, window.isMainWindow else { return false }
        // Sheets and alerts are their own windows and get their own key handling.
        if window.attachedSheet != nil || pendingDrop != nil { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let textEntry = AppModel.textEntryHasFocus()
        let chars = event.charactersIgnoringModifiers ?? ""

        if flags.isDisjoint(with: [.command, .control, .option]), !textEntry {
            if chars == " " {
                if previewOpen { previewOpen = false; return true }
                if canPreview { previewIndex = 0; previewOpen = true; return true }
                return false
            }
            if previewOpen {
                if event.keyCode == 53 { previewOpen = false; return true } // Escape
                let count = previewPhotos.count
                if count > 1 {
                    let delta: Int
                    switch event.keyCode {
                    case 123, 126: delta = -1 // left, up
                    case 124, 125: delta = 1  // right, down
                    default: delta = 0
                    }
                    if delta != 0 {
                        previewIndex = Selectors.clampIndex(previewIndex + delta, length: count)
                        return true
                    }
                }
                return false
            }
        }

        // Inside an inspector field ⌘A means "select all text", like Escape there
        // means "close this control" rather than "deselect photos".
        if textEntry { return false }
        if flags.contains(.command) || flags.contains(.control), chars.lowercased() == "a" {
            session.selectAll(visibleOrderedIds)
            return true
        }
        if event.keyCode == 53, flags.isEmpty {
            session.deselectAll()
            return true
        }
        return false
    }

    func openDevLog() { devLogOpen = true }
}
