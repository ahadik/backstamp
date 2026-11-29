import AppKit
import MapKit
import BackstampCore

/// Static route renderings via MKMapSnapshotter (the GPX tile thumbnail and the
/// import confirmation preview).
enum MapSnapshots {
    static let previewRouteColors: [NSColor] = ["#4264fb", "#f74e4e", "#31b855", "#f7a941", "#a05cf7", "#1fb6c1"].map { NSColor(hex: $0) }

    static func mapRect(for tracks: [[TrackPoint]]) -> MKMapRect? {
        var rect = MKMapRect.null
        for t in tracks {
            for p in t {
                let pt = MKMapPoint(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lng))
                rect = rect.union(MKMapRect(origin: pt, size: MKMapSize(width: 0, height: 0)))
            }
        }
        return rect.isNull ? nil : rect
    }

    /// Render all tracks onto a map snapshot of the given point size. `padding`
    /// is in points around the route bounds.
    static func routeImage(tracks: [[TrackPoint]], size: CGSize, scale: CGFloat, colors: [NSColor], lineWidth: CGFloat, padding: CGFloat, appearance: NSAppearance?) async -> NSImage? {
        let drawable = tracks.filter { $0.count >= 2 }
        guard var rect = mapRect(for: drawable) else { return nil }
        // Pad the rect so the route sits inside the inset by `padding` points.
        let usableW = max(size.width - 2 * padding, 1), usableH = max(size.height - 2 * padding, 1)
        let scaleX = rect.size.width / usableW, scaleY = rect.size.height / usableH
        let unitsPerPoint = max(scaleX, scaleY, 1e-3)
        let fullW = unitsPerPoint * size.width, fullH = unitsPerPoint * size.height
        rect = MKMapRect(x: rect.midX - fullW / 2, y: rect.midY - fullH / 2, width: fullW, height: fullH)

        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = size
        options.showsBuildings = false
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
        config.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = config
        if let appearance { options.appearance = appearance }

        let snapshot: MKMapSnapshotter.Snapshot
        do {
            snapshot = try await MKMapSnapshotter(options: options).start()
        } catch {
            FileHandle.standardError.write(Data("[mapSnapshot] \(error)\n".utf8))
            return nil
        }

        let image = NSImage(size: size, flipped: false) { _ in
            snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            for (i, track) in drawable.enumerated() {
                let path = NSBezierPath()
                path.lineWidth = lineWidth
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                for (j, p) in track.enumerated() {
                    var pt = snapshot.point(for: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lng))
                    pt.y = size.height - pt.y // snapshot points are top-left origin
                    if j == 0 { path.move(to: pt) } else { path.line(to: pt) }
                }
                colors[i % colors.count].setStroke()
                path.stroke()
            }
            return true
        }
        return image
    }

    static func jpegData(_ image: NSImage, quality: CGFloat) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}
