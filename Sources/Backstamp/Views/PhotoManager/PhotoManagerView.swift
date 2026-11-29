import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BackstampCore

/// The left pane: grid, Finder drop overlay, drag ghost, and the
/// import-related dialogs.
struct PhotoManagerView: View {
    @Environment(AppModel.self) private var model

    private var session: SessionStore { model.session }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            GridToolbarHost()
            if model.dropOverlayLabel == nil {
                PhotoGridView()
            }
            // Fade the grid out behind and below the floating map so the photos
            // around it don't compete with it. Sits above the grid, below the map.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(
                    stops: [
                        .init(color: Theme.bg.opacity(0), location: 0),
                        .init(color: Theme.bg.opacity(0.85), location: 0.45),
                        .init(color: Theme.bg, location: 1)],
                    startPoint: .top, endPoint: .bottom)
                    .frame(height: model.ui.mapPanelHeight + Theme.Space.s3 + 120)
            }
            .allowsHitTesting(false)
            // The system toolbar background is hidden (RootView), so this strip
            // is the bar over the grid: the grid's own colour, blurring whatever
            // scrolls under it, as in Photos.
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Theme.bg.opacity(0.72))
                .frame(height: model.ui.toolbarInset)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            if let label = model.dropOverlayLabel {
                DropImportOverlay(label: label)
            }
            if let frame = model.drag.ghostFrame, let path = model.drag.ghostPath {
                ThumbnailImage(path: path, contentMode: .fill)
                    .frame(width: frame.width, height: frame.height)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
                    .opacity(0.75)
                    .position(x: frame.midX, y: frame.midY)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "photoManager")
        .onDrop(of: [.fileURL], delegate: FinderDropDelegate(model: model))
        .sheet(isPresented: Binding(get: { model.importState.isOpen }, set: { if !$0 { model.dismissImport() } })) {
            JobProgressSheet(variant: .importPhotos, state: model.importState, onCancel: { model.cancelImport() }, onDismiss: { model.dismissImport() })
        }
        .sheet(isPresented: Binding(get: { model.pendingDrop != nil }, set: { if !$0 { model.resolvePendingDrop(nil) } })) {
            if let drop = model.pendingDrop {
                DropSettingsDialogView(
                    drop: drop,
                    initialSettings: drop.target.isPhoto ? model.cloneSettings : model.gapSettings,
                    onResolve: { model.resolvePendingDrop($0) })
            }
        }
        .confirmDialog(gpxImportDialog)
        .confirmDialog(secondaryDialog)
    }

    /// The front of the GPX import queue: a processing spinner, then the
    /// auto-tag confirmation (or an "imported" notice when nothing overlaps).
    private var gpxImportDialog: Binding<ConfirmDialogSpec?> {
        Binding(get: {
            guard let item = model.pendingGpxImports.first else { return nil }
            switch item {
            case .processing(let id, let fileCount):
                let many = fileCount != 1
                return ConfirmDialogSpec(
                    id: "gpx-\(id)",
                    title: "Importing GPX",
                    message: Text("Importing \(many ? "\(fileCount) GPX files" : "GPX file")…"),
                    busy: true,
                    content: AnyView(RoutePreviewImage(image: nil)))
            case .ready(let id, let gpxFiles, _, let matchCount, _, let preview):
                let single = gpxFiles.count == 1
                let trackPhrase = single ? "this GPX track" : "these \(gpxFiles.count) GPX tracks"
                let message = matchCount == 0
                    ? "\(single ? "GPX file" : "\(gpxFiles.count) GPX files") imported successfully. No photos have timestamps that fall within \(single ? "this track's time range" : "these tracks' time ranges")."
                    : "\(matchCount) photo\(matchCount == 1 ? "" : "s") have timestamps that overlap with \(trackPhrase). Auto-tag their locations now?"
                return ConfirmDialogSpec(
                    id: "gpx-\(id)",
                    title: matchCount == 0 ? "GPX Imported" : "Auto-Tag Locations from GPX?",
                    message: Text(message),
                    confirmLabel: "Yes",
                    cancelLabel: matchCount == 0 ? "Cancel" : "No",
                    infoOnly: matchCount == 0,
                    content: AnyView(RoutePreviewImage(image: preview)),
                    onConfirm: { model.resolveGpxImport(item, autoTag: true) },
                    onCancel: { model.resolveGpxImport(item, autoTag: false) })
            }
        }, set: { newValue in
            if newValue == nil, let item = model.pendingGpxImports.first, case .ready = item {
                model.resolveGpxImport(item, autoTag: false)
            }
        })
    }

    /// GPX import errors and the sidecar prompts, in priority order.
    private var secondaryDialog: Binding<ConfirmDialogSpec?> {
        Binding(get: {
            if let error = model.gpxImportError {
                return ConfirmDialogSpec(id: "gpx-error", title: "GPX Import Failed", message: Text(error), infoOnly: true,
                                         onCancel: { model.gpxImportError = nil })
            }
            if let pending = model.pendingSidecarSearch {
                let n = pending.rawsWithoutXmp.count
                return ConfirmDialogSpec(
                    id: "sidecar-search",
                    title: "Search for XMP Sidecars?",
                    message: Text("\(n) RAW file\(n == 1 ? " was" : "s were") dropped without an XMP sidecar. Search for sidecar files in the same folder\(n == 1 ? "" : "s")?"),
                    confirmLabel: "Search",
                    cancelLabel: "Import Without Sidecar",
                    onConfirm: { model.resolveSidecarSearch(search: true) },
                    onCancel: { model.resolveSidecarSearch(search: false) })
            }
            if let missing = model.sidecarMissingNotice {
                let n = missing.count
                return ConfirmDialogSpec(
                    id: "sidecar-missing",
                    title: "XMP Sidecar Not Found",
                    message: Text("No XMP sidecar was found for \(n) file\(n == 1 ? "" : "s"). These files will be imported with their embedded camera metadata only. To include edits or additional metadata, write the EXIF data to disk using your photo management software (e.g. Lightroom, Capture One) before importing."),
                    infoOnly: true,
                    onCancel: { model.sidecarMissingNotice = nil })
            }
            return nil
        }, set: { newValue in
            if newValue == nil {
                if model.gpxImportError != nil { model.gpxImportError = nil }
                else if model.pendingSidecarSearch != nil { model.resolveSidecarSearch(search: false) }
                else if model.sidecarMissingNotice != nil { model.sidecarMissingNotice = nil }
            }
        })
    }
}

/// 2:1 route preview shown in the GPX import dialog; pulses while loading.
struct RoutePreviewImage: View {
    let image: NSImage?
    @State private var pulse = false

    var body: some View {
        ZStack {
            Theme.bg
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .aspectRatio(2, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .opacity(image == nil ? (pulse ? 0.5 : 1) : 1)
        .onAppear {
            if image == nil {
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulse = true }
            }
        }
    }
}

/// Dashed accent border with a centered label while a Finder drag is over the grid.
struct DropImportOverlay: View {
    let label: String

    var body: some View {
        ZStack {
            Color(red: 0, green: 122 / 255, blue: 1).opacity(0.08)
            Text(label)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, Theme.Space.s6).padding(.vertical, Theme.Space.s4)
                .background(Theme.glassBg, in: RoundedRectangle(cornerRadius: Theme.Radius.xl))
        }
        .overlay(Rectangle().strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [8, 6])))
        .allowsHitTesting(false)
    }
}

/// Routes Finder drags into the import pipeline and drives the drop overlay.
struct FinderDropDelegate: DropDelegate {
    let model: AppModel

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    static func loadPaths(_ info: DropInfo, completion: @escaping @MainActor ([String]) -> Void) {
        let providers = info.itemProviders(for: [.fileURL])
        if providers.isEmpty { Task { @MainActor in completion([]) }; return }
        let group = DispatchGroup()
        let lock = NSLock()
        var paths: [(Int, String)] = []
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    lock.lock(); paths.append((i, url.path)); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let sorted = paths.sorted { $0.0 < $1.0 }.map(\.1)
            Task { @MainActor in completion(sorted) }
        }
    }

    func dropEntered(info: DropInfo) {
        model.dropOverlayLabel = "Drop files to import"
        let model = model
        FinderDropDelegate.loadPaths(info) { paths in
            if model.dropOverlayLabel != nil, !paths.isEmpty {
                model.dropOverlayLabel = AppModel.dropOverlayLabel(for: paths)
            }
        }
    }

    func dropExited(info: DropInfo) {
        model.dropOverlayLabel = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        model.dropOverlayLabel = nil
        let model = model
        FinderDropDelegate.loadPaths(info) { paths in
            guard !paths.isEmpty else { return }
            Task { await model.handleFinderDrop(paths) }
        }
        return true
    }
}
