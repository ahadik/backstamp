import SwiftUI
import MapKit
import BackstampCore

enum MapStyle { case main, inspector, preview }

// MARK: Annotations

final class PhotoPinAnnotation: NSObject, MKAnnotation {
    let photoId: String
    dynamic var coordinate: CLLocationCoordinate2D
    init(photoId: String, coordinate: CLLocationCoordinate2D) { self.photoId = photoId; self.coordinate = coordinate }
}

/// A group of nearby photo pins, computed per zoom level with a 50px grid
/// radius up to zoom 14.
final class ClusterPointAnnotation: NSObject, MKAnnotation {
    let count: Int
    dynamic var coordinate: CLLocationCoordinate2D
    init(count: Int, coordinate: CLLocationCoordinate2D) { self.count = count; self.coordinate = coordinate }
}

final class SelectedPinAnnotation: NSObject, MKAnnotation {
    let photoId: String
    dynamic var coordinate: CLLocationCoordinate2D
    init(photoId: String, coordinate: CLLocationCoordinate2D) { self.photoId = photoId; self.coordinate = coordinate }
}

final class ScrubAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    var snapped: Bool
    init(coordinate: CLLocationCoordinate2D, snapped: Bool) { self.coordinate = coordinate; self.snapped = snapped }
}

final class MarkerAnnotation: NSObject, MKAnnotation {
    let key: String
    let draggable: Bool
    dynamic var coordinate: CLLocationCoordinate2D
    init(key: String, coordinate: CLLocationCoordinate2D, draggable: Bool) { self.key = key; self.coordinate = coordinate; self.draggable = draggable }
}

final class GpxPolyline: MKPolyline {
    var gpxId = ""
    var color: NSColor = .systemGreen
    var width: CGFloat = 2
    var alpha: CGFloat = 0.8
}

/// Circle images for pins, clusters, and the scrub indicator.
enum PinImages {
    static func circle(radius: CGFloat, fill: NSColor, stroke: NSColor, strokeWidth: CGFloat, label: String? = nil) -> NSImage {
        let size = (radius + strokeWidth) * 2 + 2
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: strokeWidth + 1, dy: strokeWidth + 1)
            let path = NSBezierPath(ovalIn: inset)
            fill.setFill(); path.fill()
            if strokeWidth > 0 { stroke.setStroke(); path.lineWidth = strokeWidth; path.stroke() }
            if let label {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white]
                let s = NSAttributedString(string: label, attributes: attrs)
                let ts = s.size()
                s.draw(at: NSPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2))
            }
            return true
        }
        return img
    }
}

/// Imperative camera control for a map, shared between the SwiftUI view and its
/// representable. Zoom levels use the web-map convention (512px tiles).
@MainActor
final class MapController {
    weak var mapView: MKMapView?
    var isReady = false

    static let usBounds: [CLLocationCoordinate2D] = [CLLocationCoordinate2D(latitude: 24, longitude: -125), CLLocationCoordinate2D(latitude: 50, longitude: -66)]
    static let globeCenter = CLLocationCoordinate2D(latitude: 20, longitude: 0)

    func region(center: CLLocationCoordinate2D, zoom: Double) -> MKCoordinateRegion {
        let size = mapView?.bounds.size ?? CGSize(width: 800, height: 400)
        let w = max(size.width, 1), h = max(size.height, 1)
        let lonDelta = min(360, Double(w) * 360 / (512 * pow(2, zoom)))
        let latDelta = min(170, lonDelta * Double(h / w) * cos(center.latitude * .pi / 180))
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: max(latDelta, 0.0001), longitudeDelta: max(lonDelta, 0.0001)))
    }

    func currentZoom() -> Double {
        guard let mapView else { return 1 }
        let w = max(Double(mapView.bounds.width), 1)
        let lonDelta = max(mapView.region.span.longitudeDelta, 1e-9)
        return log2(360 * w / (512 * lonDelta))
    }

    func flyTo(center: CLLocationCoordinate2D, zoom: Double, animated: Bool = true) {
        mapView?.setRegion(region(center: center, zoom: zoom), animated: animated)
    }

    func easeTo(center: CLLocationCoordinate2D) {
        mapView?.setCenter(center, animated: true)
    }

    func globe(animated: Bool = true) {
        flyTo(center: MapController.globeCenter, zoom: 1, animated: animated)
    }

    static func mapRect(_ coords: [CLLocationCoordinate2D]) -> MKMapRect? {
        var rect = MKMapRect.null
        for c in coords {
            let p = MKMapPoint(c)
            rect = rect.union(MKMapRect(origin: p, size: MKMapSize(width: 0, height: 0)))
        }
        return rect.isNull ? nil : rect
    }

    func fitCoordinates(_ coords: [CLLocationCoordinate2D], padding: CGFloat, maxZoom: Double?, animated: Bool = true) {
        guard let mapView, let rect = MapController.mapRect(coords) else { return }
        if coords.count == 1 || (rect.size.width == 0 && rect.size.height == 0) {
            flyTo(center: coords[0], zoom: maxZoom ?? 14, animated: animated)
            return
        }
        let insets = NSEdgeInsets(top: padding, left: padding, bottom: padding, right: padding)
        let fitted = mapView.mapRectThatFits(rect, edgePadding: insets)
        let regionFit = MKCoordinateRegion(fitted)
        let w = max(Double(mapView.bounds.width), 1)
        let zoom = log2(360 * w / (512 * max(regionFit.span.longitudeDelta, 1e-9)))
        if let maxZoom, zoom > maxZoom {
            flyTo(center: regionFit.center, zoom: maxZoom, animated: animated)
        } else {
            mapView.setVisibleMapRect(rect, edgePadding: insets, animated: animated)
        }
    }

    func fitUSBounds(animated: Bool = true) {
        fitCoordinates(MapController.usBounds, padding: 20, maxZoom: nil, animated: animated)
    }

    static func coordinates(of photos: [Photo]) -> [CLLocationCoordinate2D] {
        photos.compactMap { p in
            guard let lat = p.currentMetadata.gpsLat, let lng = p.currentMetadata.gpsLng else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
    }

    /// US bounds when nothing is located, zoom 10 for one pin, else fit all pins.
    func fitToPhotos(_ photos: [Photo], animated: Bool = true) {
        let coords = MapController.coordinates(of: photos)
        if coords.isEmpty { fitUSBounds(animated: animated); return }
        if coords.count == 1 { flyTo(center: coords[0], zoom: 10, animated: animated); return }
        fitCoordinates(coords, padding: 60, maxZoom: 14, animated: animated)
    }

    func fitGpx(_ gpxFiles: [GpxFile]) {
        let coords = gpxFiles.flatMap { $0.trackPoints.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) } }
        guard !coords.isEmpty else { return }
        fitCoordinates(coords, padding: 60, maxZoom: 14)
    }

    /// True when every located photo already sits inside the current viewport.
    func allWithinView(_ photos: [Photo]) -> Bool {
        guard let mapView else { return false }
        let coords = MapController.coordinates(of: photos)
        guard !coords.isEmpty else { return false }
        let visible = mapView.visibleMapRect
        return coords.allSatisfy { visible.contains(MKMapPoint($0)) }
    }

    /// Center of the located photos' bounding box, or nil when none have coords.
    func centerOf(_ photos: [Photo]) -> CLLocationCoordinate2D? {
        guard let rect = MapController.mapRect(MapController.coordinates(of: photos)) else { return nil }
        return MKMapPoint(x: rect.midX, y: rect.midY).coordinate
    }
}

/// MKMapView subclass that reports hover for the track scrubber and appearance changes.
final class ScrubMapView: MKMapView {
    var onMouseMoved: ((NSPoint) -> Void)?
    var onMouseExited: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onLayout: (() -> Void)?
    private var tracking: NSTrackingArea?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onLayout?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMoved?(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

/// An MKMapView configured for one of the app's three maps. Pins, highlight
/// pins, GPX lines, markers and the scrub indicator are reconciled on update;
/// camera moves go through the `MapController`.
struct MapViewRepresentable: NSViewRepresentable {
    var controller: MapController
    var style: MapStyle
    var photos: [Photo] = []
    var selectedPhotos: [Photo] = []
    var gpxFiles: [GpxFile] = []
    var routeColors: [String: NSColor]? = nil
    var lineWidth: CGFloat = 2
    var lineOpacity: CGFloat = 0.8
    var draggableMarker: CLLocationCoordinate2D? = nil
    var staticMarkers: [String: CLLocationCoordinate2D] = [:]
    var scrubEnabled = false
    var onPick: ((ScrubSnap) -> Void)? = nil
    var onMarkerDragged: ((CLLocationCoordinate2D) -> Void)? = nil
    var onReady: (() -> Void)? = nil

    static let snapRadiusPx: CGFloat = 20

    func makeNSView(context: Context) -> ScrubMapView {
        let map = ScrubMapView(frame: .zero)
        map.delegate = context.coordinator
        context.coordinator.parent = self
        controller.mapView = map

        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: style == .inspector ? .default : .muted)
        if style != .inspector { config.pointOfInterestFilter = .excludingAll }
        map.preferredConfiguration = config
        map.showsZoomControls = false
        map.showsCompass = false
        map.showsScale = false
        map.showsPitchControl = false
        map.isPitchEnabled = false
        map.isRotateEnabled = false

        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleClick(_:)))
        click.delaysPrimaryMouseButtonEvents = false
        click.numberOfClicksRequired = 1
        map.addGestureRecognizer(click)

        map.onMouseMoved = { [weak coordinator = context.coordinator] point in coordinator?.mouseMoved(point) }
        map.onMouseExited = { [weak coordinator = context.coordinator] in coordinator?.hideScrub() }
        map.onAppearanceChanged = { [weak coordinator = context.coordinator] in coordinator?.appearanceChanged() }
        map.onLayout = { [weak coordinator = context.coordinator, weak map] in
            if let map { coordinator?.syncIfPending(map) }
        }

        let tooltip = NSTextField(labelWithString: "")
        tooltip.font = NSFont.systemFont(ofSize: 12)
        tooltip.textColor = Theme.textNS
        tooltip.isHidden = true
        tooltip.wantsLayer = true
        tooltip.layer?.cornerRadius = Theme.Radius.sm
        tooltip.layer?.borderWidth = 1
        tooltip.drawsBackground = false
        map.addSubview(tooltip)
        context.coordinator.tooltip = tooltip

        // Start on the globe, like the web version, until the owner fits the camera.
        map.setRegion(controller.region(center: MapController.globeCenter, zoom: 1), animated: false)
        context.coordinator.sync(map)
        return map
    }

    func updateNSView(_ map: ScrubMapView, context: Context) {
        context.coordinator.parent = self
        controller.mapView = map
        context.coordinator.sync(map)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: MapViewRepresentable
        var tooltip: NSTextField?
        private var photoAnnotations: [MKAnnotation] = []
        private var photoCoords: [(id: String, coord: CLLocationCoordinate2D)] = []
        private var clusterSig = ""
        static let clusterRadiusPx: Double = 50
        static let clusterMaxZoom: Double = 14
        private var selectedAnnotations: [String: SelectedPinAnnotation] = [:]
        private var markerAnnotations: [String: MarkerAnnotation] = [:]
        private var polylines: [String: GpxPolyline] = [:]
        private var scrubAnnotation: ScrubAnnotation?
        private var snap: ScrubSnap?
        private var readyFired = false
        private var photosSig = "", selectedSig = "", gpxSig = "", markersSig = ""
        private var pendingSync = false

        init(parent: MapViewRepresentable) { self.parent = parent }

        private var isDark: Bool { parent.controller.mapView?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

        // MARK: Sync

        /// Annotations added before the map has a size and a window end up hidden by
        /// MapKit's collision pass, so syncing waits for a real layout.
        func syncIfPending(_ map: MKMapView) {
            guard pendingSync, map.window != nil, map.bounds.width > 0, map.bounds.height > 0 else { return }
            pendingSync = false
            sync(map)
        }

        func sync(_ map: MKMapView) {
            guard map.window != nil, map.bounds.width > 0, map.bounds.height > 0 else {
                pendingSync = true
                return
            }
            let pSig = parent.photos.map { "\($0.id):\($0.currentMetadata.gpsLat ?? .nan),\($0.currentMetadata.gpsLng ?? .nan)" }.joined(separator: "|")
            if pSig != photosSig {
                photosSig = pSig
                photoCoords = parent.photos.compactMap { p in
                    guard let lat = p.currentMetadata.gpsLat, let lng = p.currentMetadata.gpsLng else { return nil }
                    return (p.id, CLLocationCoordinate2D(latitude: lat, longitude: lng))
                }
                clusterSig = ""
                rebuildClusters(map)
            }

            let sSig = parent.selectedPhotos.map { "\($0.id):\($0.currentMetadata.gpsLat ?? .nan),\($0.currentMetadata.gpsLng ?? .nan)" }.joined(separator: "|")
            if sSig != selectedSig {
                selectedSig = sSig
                map.removeAnnotations(Array(selectedAnnotations.values))
                selectedAnnotations = [:]
                for p in parent.selectedPhotos {
                    guard let lat = p.currentMetadata.gpsLat, let lng = p.currentMetadata.gpsLng else { continue }
                    selectedAnnotations[p.id] = SelectedPinAnnotation(photoId: p.id, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng))
                }
                map.addAnnotations(Array(selectedAnnotations.values))
            }

            let gSig = parent.gpxFiles.map { "\($0.id):\($0.trackPoints.count)" }.joined(separator: "|") + "#\(parent.routeColors?.count ?? 0)"
            if gSig != gpxSig {
                gpxSig = gSig
                rebuildPolylines(map)
            }

            var mSig = parent.draggableMarker.map { "drag:\($0.latitude),\($0.longitude)" } ?? "nodrag"
            for (k, c) in parent.staticMarkers.sorted(by: { $0.key < $1.key }) { mSig += "|\(k):\(c.latitude),\(c.longitude)" }
            if mSig != markersSig {
                markersSig = mSig
                syncMarkers(map)
            }

            if !parent.scrubEnabled { hideScrub() }
        }

        /// Grid clustering in screen space: pins within the same 50px cell merge
        /// into one cluster at the mean position; past zoom 14 every pin shows.
        func rebuildClusters(_ map: MKMapView) {
            let w = max(Double(map.bounds.width), 1)
            let zoom = log2(360 * w / (512 * max(map.region.span.longitudeDelta, 1e-9)))
            var annotations: [MKAnnotation] = []
            var sig = ""
            if zoom > Coordinator.clusterMaxZoom || photoCoords.count < 2 {
                annotations = photoCoords.map { PhotoPinAnnotation(photoId: $0.id, coordinate: $0.coord) }
                sig = "all:\(photoCoords.count)"
            } else {
                // Map points per pixel at this zoom; cells are clusterRadius wide.
                let worldPx = 512 * pow(2, zoom)
                let unitsPerPx = MKMapSize.world.width / worldPx
                let cell = Coordinator.clusterRadiusPx * unitsPerPx
                var buckets: [String: (sumX: Double, sumY: Double, ids: [String])] = [:]
                var order: [String] = []
                for p in photoCoords {
                    let mp = MKMapPoint(p.coord)
                    let key = "\(Int(floor(mp.x / cell))):\(Int(floor(mp.y / cell)))"
                    if buckets[key] == nil { order.append(key) }
                    buckets[key, default: (0, 0, [])].sumX += mp.x
                    buckets[key]!.sumY += mp.y
                    buckets[key]!.ids.append(p.id)
                }
                for key in order {
                    let b = buckets[key]!
                    if b.ids.count == 1 {
                        let p = photoCoords.first { $0.id == b.ids[0] }!
                        annotations.append(PhotoPinAnnotation(photoId: p.id, coordinate: p.coord))
                    } else {
                        let n = Double(b.ids.count)
                        annotations.append(ClusterPointAnnotation(count: b.ids.count, coordinate: MKMapPoint(x: b.sumX / n, y: b.sumY / n).coordinate))
                    }
                    sig += "\(key)=\(b.ids.count);"
                }
            }
            if sig == clusterSig { return }
            clusterSig = sig
            map.removeAnnotations(photoAnnotations)
            photoAnnotations = annotations
            map.addAnnotations(annotations)
        }

        private func rebuildPolylines(_ map: MKMapView) {
            map.removeOverlays(Array(polylines.values))
            polylines = [:]
            for (i, gpx) in parent.gpxFiles.enumerated() {
                guard gpx.trackPoints.count >= 1 else { continue }
                var coords = gpx.trackPoints.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }
                let line = GpxPolyline(coordinates: &coords, count: coords.count)
                line.gpxId = gpx.id
                line.color = parent.routeColors?[gpx.id] ?? (parent.style == .preview ? Theme.routeColorNS(index: i) : Theme.gpxLineNS)
                line.width = parent.lineWidth
                line.alpha = parent.lineOpacity
                polylines[gpx.id] = line
            }
            map.addOverlays(Array(polylines.values), level: .aboveRoads)
        }

        private func syncMarkers(_ map: MKMapView) {
            map.removeAnnotations(Array(markerAnnotations.values))
            markerAnnotations = [:]
            if let c = parent.draggableMarker {
                markerAnnotations["__drag"] = MarkerAnnotation(key: "__drag", coordinate: c, draggable: true)
            }
            for (k, c) in parent.staticMarkers {
                markerAnnotations[k] = MarkerAnnotation(key: k, coordinate: c, draggable: false)
            }
            map.addAnnotations(Array(markerAnnotations.values))
        }

        func appearanceChanged() {
            guard let map = parent.controller.mapView else { return }
            rebuildPolylines(map)
            // Pin colors are appearance-dependent; drop cached views.
            map.removeAnnotations(Array(selectedAnnotations.values))
            map.addAnnotations(Array(selectedAnnotations.values))
            if let s = scrubAnnotation { map.removeAnnotation(s); map.addAnnotation(s) }
        }

        // MARK: Scrub

        func mouseMoved(_ point: NSPoint) {
            guard parent.scrubEnabled, let map = parent.controller.mapView else { hideScrub(); return }
            let cursor = map.convert(point, toCoordinateFrom: map)
            var next: ScrubSnap? = nil
            let tracks = parent.gpxFiles.map { (id: $0.id, points: $0.trackPoints) }
            if let near = TrackScrub.nearestPointOnTracks(tracks, cursorLat: cursor.latitude, cursorLng: cursor.longitude) {
                // Uniform circular threshold in screen px, zoom-independent.
                let px = map.convert(CLLocationCoordinate2D(latitude: near.lat, longitude: near.lng), toPointTo: map)
                let dx = px.x - point.x, dy = px.y - point.y
                if dx * dx + dy * dy <= MapViewRepresentable.snapRadiusPx * MapViewRepresentable.snapRadiusPx { next = near }
            }
            if next == nil {
                // Free drop: the indicator sits exactly under the cursor.
                next = ScrubSnap(gpxId: nil, lat: cursor.latitude, lng: cursor.longitude, timestampUtcSecs: nil)
            }
            snap = next
            let coord = CLLocationCoordinate2D(latitude: next!.lat, longitude: next!.lng)
            let snapped = next!.gpxId != nil
            if let existing = scrubAnnotation {
                if existing.snapped != snapped {
                    map.removeAnnotation(existing)
                    existing.snapped = snapped
                    map.addAnnotation(existing)
                }
                existing.coordinate = coord
            } else {
                let a = ScrubAnnotation(coordinate: coord, snapped: snapped)
                scrubAnnotation = a
                map.addAnnotation(a)
            }
            if snapped {
                let gpx = parent.gpxFiles.first { $0.id == next!.gpxId }
                tooltip?.stringValue = next!.timestampUtcSecs.map { DateTimeKit.formatSnapTime(utcSecs: $0, timezone: gpx?.timezone) } ?? "Location only"
                tooltip?.isHidden = false
                placeTooltip()
                NSCursor.pointingHand.set()
            } else {
                tooltip?.isHidden = true
                NSCursor.crosshair.set()
            }
        }

        func hideScrub() {
            snap = nil
            tooltip?.isHidden = true
            if let a = scrubAnnotation, let map = parent.controller.mapView {
                map.removeAnnotation(a)
                scrubAnnotation = nil
                NSCursor.arrow.set()
            }
        }

        private func placeTooltip() {
            guard let tooltip, !tooltip.isHidden, let snap, let map = parent.controller.mapView else { return }
            let px = map.convert(CLLocationCoordinate2D(latitude: snap.lat, longitude: snap.lng), toPointTo: map)
            tooltip.sizeToFit()
            var frame = tooltip.frame
            frame.size.width += 16
            frame.size.height += 4
            frame.origin = NSPoint(x: px.x - frame.width / 2, y: map.isFlipped ? px.y - 14 - frame.height : px.y + 14)
            tooltip.frame = frame
            tooltip.alignment = .center
            tooltip.layer?.backgroundColor = Theme.glassBgNS.cgColor
            tooltip.layer?.borderColor = Theme.glassBorderNS.cgColor
        }

        @objc func handleClick(_ recognizer: NSClickGestureRecognizer) {
            guard recognizer.state == .ended, parent.scrubEnabled, let snap else { return }
            parent.onPick?(snap)
        }

        // MARK: MKMapViewDelegate

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            placeTooltip()
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            rebuildClusters(mapView)
        }

        func mapViewDidFinishLoadingMap(_ mapView: MKMapView) {
            if !readyFired {
                readyFired = true
                parent.controller.isReady = true
                parent.onReady?()
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let line = overlay as? GpxPolyline {
                let r = MKPolylineRenderer(polyline: line)
                r.strokeColor = line.color.withAlphaComponent(line.alpha)
                r.lineWidth = line.width
                r.lineJoin = .round
                r.lineCap = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let dark = isDark
            if let pin = annotation as? PhotoPinAnnotation {
                let id = "photo-pin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: pin, reuseIdentifier: id)
                view.annotation = pin
                view.image = PinImages.circle(radius: 6, fill: Theme.accentNS, stroke: .white, strokeWidth: 1.5)
                view.displayPriority = .required
                view.collisionMode = .none
                view.canShowCallout = false
                return view
            }
            if let cluster = annotation as? ClusterPointAnnotation {
                let id = "cluster-\(cluster.count)"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: cluster, reuseIdentifier: id)
                view.annotation = cluster
                let count = cluster.count
                let radius: CGFloat = count >= 30 ? 28 : (count >= 10 ? 22 : 16)
                let label = count >= 1000 ? "\(count / 1000)k" : "\(count)"
                view.image = PinImages.circle(radius: radius, fill: Theme.accentNS.withAlphaComponent(0.85), stroke: .clear, strokeWidth: 0, label: label)
                view.displayPriority = .required
                view.collisionMode = .none
                view.canShowCallout = false
                return view
            }
            if let sel = annotation as? SelectedPinAnnotation {
                let id = "selected-pin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: sel, reuseIdentifier: id)
                view.annotation = sel
                view.image = PinImages.circle(radius: 8, fill: dark ? Theme.info(3) : Theme.info(4), stroke: .white, strokeWidth: 2)
                view.displayPriority = .required
                view.collisionMode = .none
                view.zPriority = .max
                view.canShowCallout = false
                return view
            }
            if let scrub = annotation as? ScrubAnnotation {
                let id = scrub.snapped ? "scrub-snapped" : "scrub-free"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: scrub, reuseIdentifier: id)
                view.annotation = scrub
                let color = dark ? Theme.brandPrimary(1) : Theme.brandPrimary(4)
                view.image = PinImages.circle(radius: scrub.snapped ? 7 : 4, fill: color, stroke: .white, strokeWidth: scrub.snapped ? 2 : 1.5)
                view.displayPriority = .required
                view.zPriority = .max
                view.isEnabled = false
                return view
            }
            if let marker = annotation as? MarkerAnnotation {
                let id = marker.draggable ? "marker-drag" : "marker-static"
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView) ?? MKMarkerAnnotationView(annotation: marker, reuseIdentifier: id)
                view.annotation = marker
                view.isDraggable = marker.draggable
                view.markerTintColor = marker.draggable ? Theme.info(4) : Theme.accentNS
                view.glyphImage = nil
                view.displayPriority = .required
                view.canShowCallout = false
                return view
            }
            return nil
        }

        func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
            if newState == .ending, let a = view.annotation as? MarkerAnnotation, a.draggable {
                view.dragState = .none
                parent.onMarkerDragged?(a.coordinate)
            } else if newState == .canceling {
                view.dragState = .none
            }
        }
    }
}

