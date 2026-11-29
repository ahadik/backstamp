import SwiftUI
import AppKit
import BackstampCore

/// Day-grouped photo grid with selection, drag-to-reorder, GPX tiles, and the
/// empty states. Tile frames are reported in the "photoManager" coordinate
/// space so the drag controller can hit-test them.
struct PhotoGridView: View {
    @Environment(AppModel.self) private var model
    @State private var lastClickedId: String?

    private var session: SessionStore { model.session }
    private var ui: UIStore { model.ui }
    private var drag: DragController { model.drag }

    private var tilePx: CGFloat {
        max(200, floor((ui.panelWidth - CGFloat(ui.gridColumns - 1) * Theme.gridGap) / CGFloat(ui.gridColumns)))
    }

    private var visiblePhotos: [Photo] { Selectors.filterPhotos(session.photos, filters: ui.photoFilters, workingTimezone: ui.workingTimezone) }
    private var blocks: [DayBlock] { Selectors.groupPhotosByDay(visiblePhotos, workingTimezone: ui.workingTimezone) }

    private func dayKey(of photoId: String, in blocks: [DayBlock]) -> String {
        blocks.first { $0.photos.contains { $0.id == photoId } }?.dateKey ?? Selectors.noDateKey
    }

    private func gapTarget(tileId: String, zone: DropZone, orderedIds: [String], blocks: [DayBlock]) -> GapTarget {
        let idx = orderedIds.firstIndex(of: tileId) ?? 0
        let day = dayKey(of: tileId, in: blocks)
        if zone == .gapBefore {
            let prev = idx > 0 ? orderedIds[idx - 1] : nil
            return GapTarget(beforeId: prev.flatMap { dayKey(of: $0, in: blocks) == day ? $0 : nil }, afterId: tileId, dayKey: day)
        }
        let next = idx < orderedIds.count - 1 ? orderedIds[idx + 1] : nil
        return GapTarget(beforeId: tileId, afterId: next.flatMap { dayKey(of: $0, in: blocks) == day ? $0 : nil }, dayKey: day)
    }

    private func handleTileClick(_ photoId: String, _ flags: NSEvent.ModifierFlags, orderedIds: [String]) {
        // Save any half-typed inspector edit against the outgoing selection first.
        model.commitInspectorEdits()
        if flags.contains(.shift), let last = lastClickedId {
            session.selectRange(from: last, to: photoId, orderedIds: orderedIds)
        } else if flags.contains(.command) || flags.contains(.control) {
            session.toggleSelect(photoId)
        } else {
            session.selectSingle(photoId)
        }
        lastClickedId = photoId
    }

    var body: some View {
        let blocks = self.blocks
        let orderedIds = Selectors.flatOrderedIds(blocks)
        let tile = tilePx
        let visible = visiblePhotos
        let columns = [GridItem(.adaptive(minimum: tile), spacing: Theme.gridGap)]

        // The scroll view runs under the translucent toolbar (so the bar takes
        // on the grid's colour, as in Photos); its content is inset by the
        // toolbar height read from the safe area before it is ignored.
        GeometryReader { geo in
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if session.photos.isEmpty {
                        emptyState("No photos imported", "Click \"Import Photos\" to get started")
                    } else if visible.isEmpty {
                        emptyState("No photos match the current filters", "Adjust or clear the filters in the top bar")
                    } else {
                        ForEach(Array(blocks.enumerated()), id: \.element.dateKey) { index, block in
                            VStack(alignment: .leading, spacing: 0) {
                                DayBlockHeader(label: block.label, count: block.photos.count)
                                LazyVGrid(columns: columns, spacing: Theme.gridGap) {
                                    ForEach(block.photos) { photo in
                                        tileView(photo, tile: tile, orderedIds: orderedIds, blocks: blocks)
                                    }
                                }
                            }
                            .padding(.bottom, index == blocks.count - 1 ? 0 : Theme.Space.s6)
                        }
                        if !session.gpxFiles.isEmpty {
                            gpxSection
                                .id("gpx-section")
                        }
                    }
                }
                .padding(.top, Theme.Space.s4)
                .padding(.bottom, ui.mapPanelHeight + Theme.Space.s4)
                .padding(.horizontal, Theme.Space.s8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentMargins(.top, geo.safeAreaInsets.top, for: .scrollContent)
            .contentMargins(.top, geo.safeAreaInsets.top, for: .scrollIndicators)
            .ignoresSafeArea(edges: .top)
            .task(id: geo.safeAreaInsets.top) { ui.toolbarInset = geo.safeAreaInsets.top }
            .onChange(of: !session.selectedGpxIds.isEmpty) { _, selected in
                if selected { withAnimation { proxy.scrollTo("gpx-section", anchor: nil) } }
            }
        }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 0 { ui.panelWidth = width }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // Clicking empty grid space deselects, unless the click was only there to
            // leave an inspector field (in which case it just commits the edit).
            if AppModel.textEntryHasFocus() {
                model.commitInspectorEdits()
                return
            }
            session.deselectAll()
        }
        .onChange(of: ui.photoFilters) { _, _ in pruneSelection(visiblePhotos) }
        .onChange(of: session.photos) { _, _ in pruneSelection(visiblePhotos) }
    }

    /// Drop photos a filter just hid from the selection — otherwise inspector
    /// edits would keep applying to photos the user can no longer see.
    private func pruneSelection(_ visible: [Photo]) {
        guard ui.photoFilters.isActive else { return }
        let ids = Set(visible.map(\.id))
        let kept = session.selectedIds.filter { ids.contains($0) }
        if kept.count != session.selectedIds.count { session.selectAll(Array(kept)) }
    }

    @ViewBuilder
    private func tileView(_ photo: Photo, tile: CGFloat, orderedIds: [String], blocks: [DayBlock]) -> some View {
        let selectedIds = session.selectedIds
        PhotoTileView(
            photo: photo,
            tilePx: tile,
            isSelected: selectedIds.contains(photo.id),
            isDragging: drag.draggingIds.contains(photo.id),
            dropZone: drag.overTileId == photo.id ? drag.overZone : nil,
            onClick: { flags in handleTileClick(photo.id, flags, orderedIds: orderedIds) })
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("photoManager")) } action: { frame in
            drag.updateFrame(photo.id, frame)
        }
        .onDisappear { drag.removeFrame(photo.id) }
        .gesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named("photoManager"))
                .onChanged { value in
                    drag.dragChanged(photoId: photo.id, start: value.startLocation, location: value.location,
                                     selectedIds: selectedIds, ghostPath: tile > 400 ? photo.thumbnailLarge : photo.thumbnailSmall)
                }
                .onEnded { value in
                    guard let result = drag.dragEnded(location: value.location) else { return }
                    let target: DropTarget = result.zone == .onPhoto
                        ? .photo(photoId: result.tileId)
                        : .gap(gapTarget(tileId: result.tileId, zone: result.zone, orderedIds: orderedIds, blocks: blocks))
                    model.handleDrop(draggingIds: result.ids, target: target, metaKey: NSEvent.modifierFlags.contains(.command))
                })
    }

    private var gpxSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            Text("GPX Files".uppercased()).font(Theme.sectionLabel).kerning(0.5).foregroundStyle(Theme.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 180), spacing: Theme.Space.s3, alignment: .leading)], alignment: .leading, spacing: Theme.Space.s3) {
                ForEach(session.gpxFiles) { gpx in
                    GpxTileView(
                        gpx: gpx,
                        isSelected: session.selectedGpxIds.contains(gpx.id),
                        onSelect: { flags in
                            model.commitInspectorEdits()
                            session.selectGpx(gpx.id, mode: flags.contains(.shift) ? .shift : (flags.contains(.command) || flags.contains(.control) ? .cmd : .single))
                        },
                        onRemove: { model.removeGpx(id: gpx.id) })
                }
            }
        }
        .padding(.top, Theme.Space.s4).padding(.horizontal, Theme.Space.s4).padding(.bottom, Theme.Space.s8)
    }

    private func emptyState(_ title: String, _ hint: String) -> some View {
        VStack(spacing: Theme.Space.s2) {
            Text(title).font(Theme.control)
            Text(hint).font(Theme.xs)
        }
        .foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 112)
    }
}

/// Day heading: label on the left, photo count on the right, divider below.
struct DayBlockHeader: View {
    let label: String
    let count: Int

    var body: some View {
        VStack(spacing: Theme.Space.s2) {
            HStack {
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(count) photo\(count != 1 ? "s" : "")").font(Theme.sm).foregroundStyle(Theme.textSecondary)
            }
            Theme.border.frame(height: 1)
        }
        .padding(.top, Theme.Space.s4).padding(.bottom, Theme.Space.s2)
    }
}
