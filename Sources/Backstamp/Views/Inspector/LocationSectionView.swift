import SwiftUI
import MapKit
import BackstampCore

/// A location suggestion from MapKit search; coordinates resolve when chosen.
struct GeocodingFeature: Identifiable {
    let id = UUID()
    var label: String
    var completion: MKLocalSearchCompletion
}

/// Location search via Apple's MapKit search (no API key required).
@MainActor
final class LocationSearch: NSObject, MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    private var continuation: CheckedContinuation<[MKLocalSearchCompletion], Never>?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    func suggestions(for query: String) async -> [GeocodingFeature] {
        if query.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
        let results = await appleCompletions(query)
        return results.prefix(5).map { c in
            GeocodingFeature(label: c.subtitle.isEmpty ? c.title : "\(c.title), \(c.subtitle)", completion: c)
        }
    }

    private func appleCompletions(_ query: String) async -> [MKLocalSearchCompletion] {
        continuation?.resume(returning: [])
        continuation = nil
        return await withCheckedContinuation { cont in
            continuation = cont
            completer.queryFragment = query
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        Task { @MainActor in
            continuation?.resume(returning: results)
            continuation = nil
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            continuation?.resume(returning: [])
            continuation = nil
        }
    }

    /// Coordinates for a chosen suggestion.
    func resolve(_ feature: GeocodingFeature) async -> (lat: Double, lng: Double)? {
        let search = MKLocalSearch(request: MKLocalSearch.Request(completion: feature.completion))
        guard let response = try? await search.start(), let item = response.mapItems.first else { return nil }
        let c = item.placemark.coordinate
        return (c.latitude, c.longitude)
    }
}

/// Mini map with a draggable marker, location search, timezone suggestions, and
/// GPX auto-tagging for the selection.
struct LocationSectionView: View {
    @Environment(AppModel.self) private var model
    let selectedPhotos: [Photo]

    @State private var controller = MapController()
    @State private var search = LocationSearch()
    @State private var searchQuery = ""
    @State private var suggestions: [GeocodingFeature] = []
    @State private var suggestionsOpen = false
    @State private var searchTask: Task<Void, Never>?
    @State private var resolvedTz: String?
    @State private var resolvedTzByPhoto: [String: String] = [:]
    @State private var dialog: ConfirmDialogSpec?
    @FocusState private var searchFocused: Bool

    private var session: SessionStore { model.session }
    private var ui: UIStore { model.ui }
    private var selectedIds: [String] { selectedPhotos.map(\.id) }
    private var selectedIdsKey: String { selectedIds.joined(separator: ",") }

    private var gpsLat: Derived<Double> { InspectorUtils.deriveFieldValue(selectedPhotos) { $0.gpsLat } }
    private var gpsLng: Derived<Double> { InspectorUtils.deriveFieldValue(selectedPhotos) { $0.gpsLng } }
    private var timezone: Derived<String> { InspectorUtils.deriveFieldValue(selectedPhotos) { $0.timezone } }
    private var hasCoords: Bool { gpsLat.value != nil && gpsLng.value != nil }
    private var multipleCoords: Bool { gpsLat.isMultiple || gpsLng.isMultiple }
    private var coordsKey: String { "\(gpsLat)|\(gpsLng)|\(selectedIdsKey)" }

    private func dispatchCoords(lat: Double, lng: Double) {
        model.setPending(ids: selectedIds, changes: .coords(lat: lat, lng: lng), context: "Failed to save location edits")
        Task { resolvedTz = await model.resolveTimezone(lat: lat, lng: lng) }
    }

    private func applyScrub(_ plan: ScrubPlan, _ snap: ScrubSnap) {
        model.setPendingBatch(plan.updates, context: "Failed to save location edits")
        Task { resolvedTz = await model.resolveTimezone(lat: snap.lat, lng: snap.lng) }
    }

    /// Map clicks — free drops and GPX track snaps — share the picker flow with the
    /// main map: silent for one clean photo, confirmed otherwise.
    private func handlePick(_ snap: ScrubSnap) {
        if selectedPhotos.isEmpty { return }
        let gpx = session.gpxFiles.first { $0.id == snap.gpxId }
        let plan = TrackScrub.planScrubApply(selectedPhotos, snap: snap, gpxTimezone: gpx?.timezone)
        if let confirm = plan.confirm {
            dialog = ConfirmDialogSpec(
                title: confirm.fromTrack ? "Set from GPX Track" : "Set Location",
                message: TrackScrub.confirmMessage(confirm),
                confirmLabel: "Set",
                onConfirm: { applyScrub(plan, snap); dialog = nil },
                onCancel: { dialog = nil })
        } else {
            applyScrub(plan, snap)
        }
    }

    private func useTimezone(_ tz: String) {
        model.setPending(ids: selectedIds, changes: .text(.timezone, tz), context: "Failed to save timezone edits")
    }

    private func runSearch(_ q: String) {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            let results = await search.suggestions(for: q)
            if Task.isCancelled { return }
            suggestions = results
            suggestionsOpen = !results.isEmpty
        }
    }

    private func select(_ feature: GeocodingFeature) {
        suggestionsOpen = false
        searchQuery = feature.label
        Task {
            if let c = await search.resolve(feature) { dispatchCoords(lat: c.lat, lng: c.lng) }
        }
    }

    /// Reset search state when the selection changes; resolve timezone(s) for the coordinates present.
    private func selectionChanged() {
        searchQuery = ""
        suggestions = []
        suggestionsOpen = false
        resolvedTz = nil
        resolvedTzByPhoto = [:]
        if let lat = gpsLat.value, let lng = gpsLng.value {
            Task { resolvedTz = await model.resolveTimezone(lat: lat, lng: lng) }
        } else if multipleCoords {
            let located = selectedPhotos.filter(\.hasLocation)
            Task {
                var map: [String: String] = [:]
                for p in located {
                    if let tz = await model.resolveTimezone(lat: p.currentMetadata.gpsLat!, lng: p.currentMetadata.gpsLng!) { map[p.id] = tz }
                }
                resolvedTzByPhoto = map
            }
        }
    }

    private func updateCamera() {
        guard controller.isReady else { return }
        if multipleCoords {
            let coords = MapController.coordinates(of: selectedPhotos)
            if !coords.isEmpty { controller.fitCoordinates(coords, padding: 40, maxZoom: 14) }
        } else if let lat = gpsLat.value, let lng = gpsLng.value {
            controller.flyTo(center: CLLocationCoordinate2D(latitude: lat, longitude: lng), zoom: max(controller.currentZoom(), 10))
        }
    }

    var body: some View {
        let isEmpty = selectedPhotos.isEmpty
        let gpxTracks = GpxMatching.tracks(from: session.gpxFiles)
        let timezones = Set(selectedPhotos.compactMap { $0.currentMetadata.timezone })
        let anyOverlaps = GpxMatching.anyPhotoOverlaps(selectedPhotos, tracks: gpxTracks)
        let gpxButtonEnabled = anyOverlaps && timezones.count == 1 && selectedPhotos.allSatisfy { $0.currentMetadata.timezone != nil }
        let tz = timezone
        let tzMismatch = resolvedTz != nil && tz.value != nil && resolvedTz != tz.value
        let tzSuggest = resolvedTz != nil && tz.isNone
        let bulkValues = Array(resolvedTzByPhoto.values)
        let bulkResolvedTz: String? = (multipleCoords && !bulkValues.isEmpty && Set(bulkValues).count == 1) ? bulkValues[0] : nil
        let tzBulkSuggest = bulkResolvedTz != nil && selectedPhotos.contains { $0.currentMetadata.timezone != bulkResolvedTz }
        let tzBulkHasExisting = selectedPhotos.contains { $0.currentMetadata.timezone != nil }
        let multiMarkers: [String: CLLocationCoordinate2D] = multipleCoords
            ? Dictionary(uniqueKeysWithValues: selectedPhotos.filter(\.hasLocation).map { ($0.id, CLLocationCoordinate2D(latitude: $0.currentMetadata.gpsLat!, longitude: $0.currentMetadata.gpsLng!)) })
            : [:]
        let draggable: CLLocationCoordinate2D? = (!multipleCoords && hasCoords) ? CLLocationCoordinate2D(latitude: gpsLat.value!, longitude: gpsLng.value!) : nil

        InspectorSection(title: "Location") {
            if isEmpty {
                Text("No photos selected").font(Theme.control).foregroundStyle(Theme.textSecondary).padding(.vertical, Theme.Space.s1)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    TextField("Search location…", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.control)
                        .autocorrectionDisabled()
                        .focused($searchFocused)
                        .onChange(of: searchQuery) { _, q in if searchFocused { runSearch(q) } }
                        .onSubmit {
                            if let first = suggestions.first { select(first) }
                            searchFocused = false
                        }
                        .onChange(of: searchFocused) { _, f in
                            if f { suggestionsOpen = !suggestions.isEmpty } else { suggestionsOpen = false }
                        }
                        .popover(isPresented: $suggestionsOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(suggestions) { f in
                                    Button { select(f) } label: {
                                        Text(f.label).font(Theme.sm).lineLimit(1).truncationMode(.tail)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, Theme.Space.s2).padding(.vertical, 7)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(width: 280)
                        }

                    MapViewRepresentable(
                        controller: controller,
                        style: .inspector,
                        gpxFiles: session.gpxFiles,
                        draggableMarker: draggable,
                        staticMarkers: multiMarkers,
                        scrubEnabled: !selectedPhotos.isEmpty,
                        onPick: handlePick,
                        onMarkerDragged: { dispatchCoords(lat: $0.latitude, lng: $0.longitude) },
                        onReady: {
                            if let lat = gpsLat.value, let lng = gpsLng.value {
                                controller.flyTo(center: CLLocationCoordinate2D(latitude: lat, longitude: lng), zoom: 12, animated: false)
                            } else if multipleCoords {
                                updateCamera()
                            } else {
                                controller.globe(animated: false)
                            }
                        })
                        .frame(height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.border))

                    if multipleCoords {
                        Text("Multiple locations — click map or search to set one").font(Theme.sm).foregroundStyle(Theme.textSecondary)
                    } else if let lat = gpsLat.value, let lng = gpsLng.value {
                        Text(String(format: "%.4f°%@ %.4f°%@", abs(lat), lat >= 0 ? "N" : "S", abs(lng), lng >= 0 ? "E" : "W"))
                            .font(Theme.sm).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    } else {
                        Text("Not set").font(Theme.sm).foregroundStyle(Theme.textSecondary)
                    }

                    if tzSuggest, let resolvedTz {
                        tzWarning(Text("No timezone set. Location suggests ") + Text(resolvedTz).bold() + Text("."), resolvedTz)
                    }
                    if tzMismatch, let resolvedTz, let current = tz.value {
                        tzWarning(Text("⚠ Location suggests ") + Text(resolvedTz).bold() + Text(" but timezone is set to ") + Text(current).bold() + Text("."), resolvedTz)
                    }
                    if tzBulkSuggest, let bulkResolvedTz {
                        tzWarning(Text(tzBulkHasExisting ? "⚠ " : "") + Text("All locations map to ") + Text(bulkResolvedTz).bold()
                                  + Text(tzBulkHasExisting ? ", but some timezones are set differently." : ". No timezone set."), bulkResolvedTz)
                    }

                    if anyOverlaps {
                        Theme.border.frame(height: 1).padding(.top, Theme.Space.s1)
                        HStack {
                            Spacer()
                            Button("Locate Photos on GPX") {
                                let count = GpxMatching.countMatches(selectedPhotos, tracks: gpxTracks).matching
                                let photos = selectedPhotos
                                dialog = ConfirmDialogSpec(
                                    title: "Auto-Tag from GPX?",
                                    message: "\(count) selected photo\(count == 1 ? " has a timestamp that overlaps" : "s have timestamps that overlap") with imported GPX tracks. Auto-tag \(count == 1 ? "its location" : "their locations")?",
                                    confirmLabel: "Yes", cancelLabel: "No",
                                    onConfirm: {
                                        let updates = GpxMatching.autoTagUpdates(photos, tracks: gpxTracks)
                                        if !updates.isEmpty { model.setPendingBatch(updates, context: "Failed to save location edits") }
                                        dialog = nil
                                    },
                                    onCancel: { dialog = nil })
                            }
                            .disabled(!gpxButtonEnabled)
                            .help(gpxButtonEnabled ? "" : "All selected photos must have the same timezone set")
                        }
                    }
                }
            }
        }
        .confirmDialog($dialog)
        .onAppear { selectionChanged() }
        .onChange(of: selectedIdsKey) { _, _ in selectionChanged() }
        .onChange(of: coordsKey) { _, _ in updateCamera() }
    }

    private func tzWarning(_ message: Text, _ tz: String) -> some View {
        VStack(alignment: .trailing, spacing: Theme.Space.s2) {
            message.font(Theme.sm).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            Button("Use \(tz)") { useTimezone(tz) }
        }
    }
}
