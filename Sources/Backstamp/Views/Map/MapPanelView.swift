import SwiftUI
import MapKit
import BackstampCore

/// Full-width bottom map: photo clusters, selected-photo highlights, GPX routes,
/// the track scrubber, and a drag handle along the top edge to resize.
struct MapPanelView: View {
    @Environment(AppModel.self) private var model
    @State private var controller = MapController()
    @State private var resizing = false
    @State private var resizeStartHeight: CGFloat = 0
    @State private var scrubConfirm: ConfirmDialogSpec?
    @State private var suppressFitUntil = Date.distantPast
    @State private var hadData = false

    private var session: SessionStore { model.session }
    private var ui: UIStore { model.ui }

    private var hasSelection: Bool { !session.selectedIds.isEmpty }
    private var visiblePhotos: [Photo] { Selectors.filterPhotos(session.photos, filters: ui.photoFilters, workingTimezone: ui.workingTimezone) }
    private var focusPhotos: [Photo] { hasSelection ? session.photos.filter { session.selectedIds.contains($0.id) } : visiblePhotos }
    private var selectedForMap: [Photo] { hasSelection ? focusPhotos : [] }

    /// Changes only when the set of pins to fit actually changes.
    private var fitKey: String {
        (hasSelection ? session.selectedIds.sorted().joined(separator: ",") : "*") + "|" +
        focusPhotos.filter { $0.currentMetadata.gpsLat != nil }
            .map { "\($0.id):\($0.currentMetadata.gpsLat!),\($0.currentMetadata.gpsLng ?? 0)" }.joined(separator: "|")
    }

    private var selectedGpxKey: String { session.selectedGpxIds.sorted().joined(separator: ",") }

    private func applyScrub(_ updates: [(id: String, changes: MetadataPatch)]) {
        suppressFitUntil = Date().addingTimeInterval(1)
        model.setPendingBatch(updates, context: "Failed to save map edits")
    }

    private func handlePick(_ snap: ScrubSnap) {
        let selected = session.selectedPhotos
        if selected.isEmpty { return }
        let gpx = session.gpxFiles.first { $0.id == snap.gpxId }
        let plan = TrackScrub.planScrubApply(selected, snap: snap, gpxTimezone: gpx?.timezone)
        if let confirm = plan.confirm {
            scrubConfirm = ConfirmDialogSpec(
                title: confirm.fromTrack ? "Set from GPX Track" : "Set Location",
                message: TrackScrub.confirmMessage(confirm),
                confirmLabel: "Set",
                onConfirm: { applyScrub(plan.updates); scrubConfirm = nil },
                onCancel: { scrubConfirm = nil })
        } else {
            applyScrub(plan.updates)
        }
    }

    private func refit() {
        guard controller.isReady, hasSelection, Date() >= suppressFitUntil else { return }
        let focus = focusPhotos
        guard focus.contains(where: { $0.hasLocation }) else { return }
        // When every selected pin is already on screen, keep the zoom and just pan.
        if controller.allWithinView(focus) {
            if let c = controller.centerOf(focus) { controller.easeTo(center: c) }
        } else {
            controller.fitToPhotos(focus)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            MapViewRepresentable(
                controller: controller,
                style: .main,
                photos: visiblePhotos,
                selectedPhotos: selectedForMap,
                gpxFiles: session.gpxFiles,
                scrubEnabled: hasSelection,
                onPick: handlePick,
                onReady: { controller.fitToPhotos(focusPhotos, animated: false) })
            if resizing {
                Theme.surface.opacity(0.8).allowsHitTesting(false)
            }
            // Invisible hit zone at the top edge for drag-to-resize
            Color.clear
                .frame(height: 12)
                .contentShape(Rectangle())
                .onHover { inside in if inside { NSCursor.resizeUpDown.set() } else if !resizing { NSCursor.arrow.set() } }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if !resizing {
                                resizing = true
                                resizeStartHeight = ui.mapPanelHeight
                            }
                            ui.setMapPanelHeight(resizeStartHeight - value.translation.height)
                        }
                        .onEnded { _ in
                            resizing = false
                            NSCursor.arrow.set()
                        })
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xl))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.xl).stroke(Theme.glassBorder))
        .shadow(color: .black.opacity(0.2), radius: 50, y: 4)
        .confirmDialog($scrubConfirm)
        .onChange(of: fitKey) { _, _ in refit() }
        .onChange(of: selectedGpxKey) { _, _ in
            guard controller.isReady, !session.selectedGpxIds.isEmpty else { return }
            controller.fitGpx(session.gpxFiles.filter { session.selectedGpxIds.contains($0.id) })
        }
        .onChange(of: session.photos.isEmpty && session.gpxFiles.isEmpty) { _, empty in
            // Reset to the globe view when the session is cleared.
            if empty, hadData { controller.globe() }
            hadData = !empty
        }
        .onAppear { hadData = !(session.photos.isEmpty && session.gpxFiles.isEmpty) }
    }
}
