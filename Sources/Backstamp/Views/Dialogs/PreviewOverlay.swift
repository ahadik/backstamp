import SwiftUI
import AppKit
import BackstampCore

/// Quick Look-style preview of the current selection. Space toggles it; with
/// several photos selected the arrow keys step through them. A GPX selection
/// previews as a large interactive map showing every selected route.
struct PreviewOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let photos = model.previewPhotos
        let gpxFiles = model.previewGpxFiles
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.75)
                    .contentShape(Rectangle())
                    .onTapGesture { model.previewOpen = false }
                if !photos.isEmpty {
                    let index = Selectors.clampIndex(model.previewIndex, length: photos.count)
                    PhotoPreviewView(photos: photos, index: index, viewport: geo.size) { delta in
                        model.previewIndex = Selectors.clampIndex(index + delta, length: photos.count)
                    }
                } else if !gpxFiles.isEmpty {
                    GpxPreviewView(gpxFiles: gpxFiles, viewport: geo.size)
                        .id(gpxFiles.map(\.id).joined(separator: ","))
                }
            }
        }
        .onChange(of: photos.isEmpty && gpxFiles.isEmpty) { _, nothing in
            // The selection can change under an open preview; close once there is nothing left to show.
            if nothing { model.previewOpen = false }
        }
    }
}

struct PhotoPreviewView: View {
    let photos: [Photo]
    let index: Int
    let viewport: CGSize
    let onStep: (Int) -> Void
    @State private var largeReady: Set<String> = []

    private var photo: Photo { photos[index] }

    private var aspect: CGFloat? {
        ImageCache.shared.pixelSize(photo.thumbnailSmall).map { $0.height > 0 ? $0.width / $0.height : 1.5 }
    }

    var body: some View {
        let isMissing = photo.fileStatus == .missing
        let ratio = isMissing ? 1.5 : (aspect ?? 1.5)
        let width = isMissing ? min(0.92 * viewport.width, 480) : min(0.92 * viewport.width, 0.84 * viewport.height * ratio)
        let height = width / ratio
        ZStack {
            VStack(spacing: Theme.Space.s3) {
                ZStack {
                    Color(nsColor: Theme.neutral(7))
                    if isMissing {
                        VStack(spacing: Theme.Space.s1) {
                            Text("?").font(Theme.lg)
                            Text("File not found").font(Theme.sm)
                        }
                        .foregroundStyle(Color(nsColor: Theme.neutral(2)))
                    } else {
                        ThumbnailImage(path: photo.thumbnailSmall, contentMode: .fit)
                        LargePreviewImage(path: photo.thumbnailLarge)
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
                .shadow(color: .black.opacity(0.55), radius: 30, y: 16)
                .opacity(!isMissing && aspect == nil ? 0 : 1)
                HStack(spacing: Theme.Space.s4) {
                    Text(photo.fileName).lineLimit(1).truncationMode(.tail).frame(maxWidth: 0.6 * viewport.width)
                    if photos.count > 1 {
                        Text("\(index + 1) of \(photos.count)").foregroundStyle(.white.opacity(0.6))
                    }
                }
                .font(Theme.sm)
                .foregroundStyle(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
            }
            if photos.count > 1 {
                HStack {
                    navButton("chevron.left", disabled: index == 0) { onStep(-1) }
                    Spacer()
                    navButton("chevron.right", disabled: index == photos.count - 1) { onStep(1) }
                }
                .padding(.horizontal, Theme.Space.s4)
            }
        }
        .task(id: photo.id) {
            // Warm the neighbours so arrowing through the selection is immediate.
            for delta in [1, -1, 2, -2] {
                let i = index + delta
                if photos.indices.contains(i), photos[i].fileStatus == .ok {
                    ImageCache.shared.image(for: photos[i].thumbnailLarge) { _ in }
                }
            }
            if ImageCache.shared.cached(photo.thumbnailSmall) == nil {
                let p = photo.thumbnailSmall
                _ = await withCheckedContinuation { (cont: CheckedContinuation<NSImage?, Never>) in
                    ImageCache.shared.image(for: p) { cont.resume(returning: $0) }
                }
                largeReady.insert(photo.id) // trigger a re-render now the aspect is known
            }
        }
    }

    private func navButton(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color(nsColor: Theme.neutral(7)).opacity(0.65), in: Circle())
        .overlay(Circle().stroke(.white.opacity(0.18)))
        .opacity(disabled ? 0.25 : 1)
        .disabled(disabled)
    }
}

/// The large thumbnail fades in over the small one once decoded.
struct LargePreviewImage: View {
    let path: String
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: image != nil)
        .task(id: path) {
            image = ImageCache.shared.cached(path)
            if image != nil { return }
            let p = path
            let loaded: NSImage? = await withCheckedContinuation { cont in
                ImageCache.shared.image(for: p) { cont.resume(returning: $0) }
            }
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// Large interactive map of the selected routes, each in its own color.
struct GpxPreviewView: View {
    let gpxFiles: [GpxFile]
    let viewport: CGSize
    @State private var controller = MapController()

    var body: some View {
        VStack(spacing: Theme.Space.s3) {
            MapViewRepresentable(
                controller: controller,
                style: .preview,
                gpxFiles: gpxFiles,
                lineWidth: 3,
                lineOpacity: 0.9,
                onReady: { controller.fitGpx(gpxFiles) })
                .frame(width: 0.92 * viewport.width, height: 0.84 * viewport.height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
                .shadow(color: .black.opacity(0.55), radius: 30, y: 16)
            HStack(spacing: Theme.Space.s4) {
                ForEach(Array(gpxFiles.enumerated()), id: \.element.id) { i, gpx in
                    HStack(spacing: Theme.Space.s2) {
                        Circle().fill(Color(nsColor: Theme.routeColorNS(index: i))).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.black.opacity(0.4)))
                        Text(gpx.fileName).lineLimit(1).truncationMode(.tail)
                    }
                }
            }
            .font(Theme.sm)
            .foregroundStyle(.white.opacity(0.85))
            .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        }
    }
}
