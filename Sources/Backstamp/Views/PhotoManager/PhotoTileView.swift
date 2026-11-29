import SwiftUI
import AppKit
import BackstampCore

/// One photo in the grid: thumbnail, missing-file state, location pin,
/// pending-change dot, selection outline and checkmark, drag/drop indicators.
struct PhotoTileView: View {
    @Environment(AppModel.self) private var model
    let photo: Photo
    let tilePx: CGFloat
    let isSelected: Bool
    let isDragging: Bool
    let dropZone: DropZone?
    let onClick: (NSEvent.ModifierFlags) -> Void

    private var src: String { tilePx > 400 ? photo.thumbnailLarge : photo.thumbnailSmall }

    var body: some View {
        ZStack {
            ZStack {
                if photo.fileStatus == .missing {
                    Theme.surface
                    Color.black.opacity(0.45)
                    VStack(spacing: Theme.Space.s1) {
                        Text("?").font(Theme.lg).foregroundStyle(.white)
                        Text("File not found").font(Theme.xs).foregroundStyle(.white)
                    }
                    VStack {
                        Spacer()
                        Button("✕") { model.removePhoto(id: photo.id) }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.danger)
                            .controlSize(.small)
                            .help("Remove from session")
                            .padding(.bottom, Theme.Space.s1)
                    }
                } else {
                    ThumbnailImage(path: src, contentMode: .fill)
                }
                if photo.hasLocation {
                    Text("📍").font(.system(size: 12))
                        .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 4).padding(.trailing, 18)
                        .allowsHitTesting(false)
                }
                if photo.pendingChanges != nil {
                    Circle().fill(Theme.accent)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Theme.bg, lineWidth: 1.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(6)
                        .allowsHitTesting(false)
                }
                if isSelected {
                    Color(red: 0, green: 122 / 255, blue: 1).opacity(0.15).allowsHitTesting(false)
                    Text("✓").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Theme.accent, in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(6)
                        .allowsHitTesting(false)
                }
                if dropZone == .onPhoto {
                    Color.black.opacity(0.35).allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.md).strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
            .opacity(isDragging ? 0.4 : 1)

            if dropZone == .gapBefore { GapIndicator().frame(maxWidth: .infinity, alignment: .leading).offset(x: -5.5) }
            if dropZone == .gapAfter { GapIndicator().frame(maxWidth: .infinity, alignment: .trailing).offset(x: 5.5) }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { onClick(NSEvent.modifierFlags) }
        .contextMenu {
            Button("Open Image") { NSWorkspace.shared.open(URL(fileURLWithPath: photo.filePath)) }
                .disabled(photo.fileStatus == .missing)
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: photo.filePath)]) }
                .disabled(photo.fileStatus == .missing)
        }
    }
}

/// Blue insertion bar with dots at both ends, drawn in the gap beside a tile.
struct GapIndicator: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3)
            VStack {
                Circle().fill(Theme.accent).frame(width: 7, height: 7).offset(y: -3)
                Spacer()
                Circle().fill(Theme.accent).frame(width: 7, height: 7).offset(y: 3)
            }
        }
        .frame(width: 7)
        .allowsHitTesting(false)
    }
}

/// GPX file tile with the route thumbnail, filename, time range, and a hover remove button.
struct GpxTileView: View {
    let gpx: GpxFile
    let isSelected: Bool
    let onSelect: (NSEvent.ModifierFlags) -> Void
    let onRemove: () -> Void
    @State private var hovered = false

    static func timeRange(_ points: [TrackPoint], timezone: String) -> String? {
        guard let first = points.first, let last = points.last else { return nil }
        let tz = TimeZone(identifier: timezone) ?? DateTimeKit.utc
        let start = Date(timeIntervalSince1970: Double(first.timestamp))
        let end = Date(timeIntervalSince1970: Double(last.timestamp))
        let timeFmt = DateFormatter(); timeFmt.locale = DateTimeKit.displayLocale; timeFmt.timeZone = tz; timeFmt.dateFormat = "h:mm a"
        let dateFmt = DateFormatter(); dateFmt.locale = DateTimeKit.displayLocale; dateFmt.timeZone = tz; dateFmt.dateFormat = "MMM d"
        let abbr = tz.abbreviation(for: start) ?? ""
        let sd = dateFmt.string(from: start), ed = dateFmt.string(from: end)
        let st = timeFmt.string(from: start), et = timeFmt.string(from: end)
        if sd == ed { return "\(sd)  \(st)–\(et) \(abbr)" }
        return "\(sd) \(st) – \(ed) \(et) \(abbr)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let path = gpx.thumbnailPath {
                    ThumbnailImage(path: path, contentMode: .fill)
                } else {
                    Theme.glassBg
                    Text("〰").font(.system(size: 28)).foregroundStyle(Theme.textSecondary)
                }
            }
            .aspectRatio(2, contentMode: .fit)
            .clipped()
            Text(gpx.fileName)
                .font(Theme.xs).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, Theme.Space.s2).padding(.top, Theme.Space.s1)
            if let range = GpxTileView.timeRange(gpx.trackPoints, timezone: gpx.timezone ?? "UTC") {
                Text(range).font(.system(size: 10)).foregroundStyle(Theme.textSecondary).opacity(0.8)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, Theme.Space.s2).padding(.top, 2).padding(.bottom, Theme.Space.s1)
            } else {
                Spacer().frame(height: Theme.Space.s1)
            }
        }
        .frame(width: 180)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(isSelected ? Theme.accent : Theme.border, lineWidth: isSelected ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if hovered {
                Button { onRemove() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.danger)
                .controlSize(.mini)
                .clipShape(Circle())
                .padding(Theme.Space.s1)
                .help("Remove GPX file")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect(NSEvent.modifierFlags) }
        .onHover { hovered = $0 }
    }
}
