import SwiftUI
import BackstampCore

/// The window toolbar is split like Apple Photos: the segment above the grid
/// belongs to the grid, the segment above the inspector belongs to the
/// inspector, and each column extends under its segment so the bar takes on
/// the column's colour. `GridToolbarHost` and `InspectorToolbarHost` are
/// zero-size views (apart from the rollback banner) that contribute their
/// column's toolbar items, and the dialogs and sheets for those actions.

/// Grid column: title with the photo count beneath it, Import Photos, Import
/// Folder, Remove Selected, Refresh from Disk; then the filters, the working
/// timezone and the grid size at the trailing end of the segment.
struct GridToolbarHost: View {
    @Environment(AppModel.self) private var model
    @State private var refreshConfirm: ConfirmDialogSpec?
    @State private var filtersExpanded = false
    @State private var timeOpen = false
    @State private var cameraOpen = false

    private var session: SessionStore { model.session }
    private var ui: UIStore { model.ui }

    private var countText: String {
        let photos = session.photos
        if ui.photoFilters.isActive {
            let n = Selectors.filterPhotos(photos, filters: ui.photoFilters, workingTimezone: ui.workingTimezone).count
            return "\(n) of \(photos.count) photos"
        }
        return "\(photos.count) \(photos.count == 1 ? "photo" : "photos")"
    }

    private var workingZoneOffsets: [String: ZoneOffsetLabel?] {
        // No photo in play here, so offsets resolve against today.
        DateTimeKit.resolveZoneOffsets(zones: workingTimezones.map(\.value), dates: [DateTimeKit.todayDate()])
    }

    private var timezoneOptions: [TimezoneOption] {
        var options = workingTimezones
        if !options.contains(where: { $0.value == ui.workingTimezone }) {
            options.append(TimezoneOption(value: ui.workingTimezone, name: ui.workingTimezone))
        }
        return options
    }

    private var timeActive: Bool { ui.photoFilters.dateAfter != nil || ui.photoFilters.dateBefore != nil }
    private var cameraActive: Bool { !(ui.photoFilters.cameras ?? []).isEmpty }

    /// Collapsing the filters clears them, so the collapsed state always means
    /// "nothing filtered".
    private func toggleFilters() {
        timeOpen = false
        cameraOpen = false
        if filtersExpanded { ui.resetPhotoFilters() }
        filtersExpanded.toggle()
    }

    private func confirmRefresh() {
        let n = session.photos.count
        refreshConfirm = ConfirmDialogSpec(
            title: "Refresh Metadata from Disk?",
            message: "Re-read the metadata of all \(n) photo\(n != 1 ? "s" : "") from their files and use it as the new import baseline. Pending edits that have not been applied are discarded and Roll Back history is cleared. Photos are not re-imported and nothing is written to disk.",
            confirmLabel: "Refresh", destructive: true,
            onConfirm: { refreshConfirm = nil; model.startRefresh() },
            onCancel: { refreshConfirm = nil })
    }

    var body: some View {
        let hasSelected = !session.selectedIds.isEmpty
        let hasPhotos = !session.photos.isEmpty
        let offsets = workingZoneOffsets

        Color.clear.frame(width: 0, height: 0)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Backstamp").font(.headline)
                        Text(countText).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.trailing, Theme.Space.s2)
                    .accessibilityElement(children: .combine)
                }
                ToolbarItemGroup(placement: .navigation) {
                    Button { model.importPhotosFromPicker() } label: { ToolbarText("Import Photos") }
                        .buttonStyle(ToolbarBezelButtonStyle())
                        .help("Import photos (⌘O)")
                    Button { model.importFolderFromPicker() } label: { ToolbarText("Import Folder") }
                        .buttonStyle(ToolbarBezelButtonStyle())
                        .help("Import a folder of photos (⇧⌘O)")
                    Button { model.removeSelected() } label: { ToolbarText("Remove Selected") }
                        .buttonStyle(ToolbarBezelButtonStyle())
                        .disabled(!hasSelected)
                        .help("Remove the selected photos from the session")
                    Button { confirmRefresh() } label: { ToolbarText("Refresh from Disk") }
                        .buttonStyle(ToolbarBezelButtonStyle())
                        .disabled(!hasPhotos || session.applyInProgress || model.refreshState.isOpen)
                        .help("Re-read metadata from the photo files")
                }

                // Without the system title there is no flexible space, so add one:
                // everything after it is right-aligned within the grid's segment.
                ToolbarItem(placement: .automatic) { Spacer() }

                if DevLog.shared.isEnabled, let latest = model.devEntries.last {
                    ToolbarItem(placement: .status) {
                        Button {
                            model.openDevLog()
                        } label: {
                            Image(systemName: latest.level == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(latest.level == .error ? Theme.danger : Theme.warning)
                        }
                        .help("\(model.devEntries.count) dev log \(model.devEntries.count == 1 ? "entry" : "entries")")
                    }
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    if hasPhotos {
                        if filtersExpanded {
                            Button {
                                timeOpen.toggle()
                            } label: {
                                ToolbarText("Time", chevron: true, tint: timeActive ? Theme.accent : nil)
                            }
                            .buttonStyle(ToolbarBezelButtonStyle())
                            .help("Filter by capture date")
                            .popover(isPresented: $timeOpen, arrowEdge: .bottom) { TimeFilterPanel() }
                            Button {
                                cameraOpen.toggle()
                            } label: {
                                ToolbarText("Camera", chevron: true, tint: cameraActive ? Theme.accent : nil)
                            }
                            .buttonStyle(ToolbarBezelButtonStyle())
                            .help("Filter by camera")
                            .popover(isPresented: $cameraOpen, arrowEdge: .bottom) { CameraFilterPanel() }
                        }
                        Button {
                            toggleFilters()
                        } label: {
                            ToolbarText(systemImage: "line.3.horizontal.decrease", tint: filtersExpanded ? Theme.accent : nil)
                        }
                        .buttonStyle(ToolbarBezelButtonStyle())
                        .help(filtersExpanded ? "Deactivate filters" : "Filter photos")
                    }
                    Picker("Working timezone", selection: Binding(get: { ui.workingTimezone }, set: { ui.setWorkingTimezone($0) })) {
                        ForEach(timezoneOptions, id: \.value) { tz in
                            let resolved = offsets[tz.value] ?? nil
                            Text(resolved.map { "\(tz.name) · \(DateTimeKit.formatZoneOffset($0))" } ?? tz.name).tag(tz.value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .help("Working timezone for dates shown in the grid")
                    GridSizeControlView()
                }
            }
            .confirmDialog($refreshConfirm)
            .sheet(isPresented: Binding(get: { model.refreshState.isOpen }, set: { if !$0 { model.dismissRefresh() } })) {
                JobProgressSheet(variant: .refresh, state: model.refreshState, onCancel: { model.cancelRefresh() }, onDismiss: { model.dismissRefresh() })
            }
    }
}

/// Inspector column: Undo ▾, Clear Session and Apply in the toolbar segment
/// above the inspector, plus the rollback error banner at the top of the column.
struct InspectorToolbarHost: View {
    @Environment(AppModel.self) private var model
    @State private var dialog: ConfirmDialogSpec?

    private var session: SessionStore { model.session }

    private var resetIds: [String] {
        session.selectedIds.isEmpty ? session.photos.map(\.id) : Array(session.selectedIds)
    }

    private func confirmReset() {
        let ids = resetIds
        let n = ids.count
        dialog = ConfirmDialogSpec(
            title: "Reset \(n) photo\(n != 1 ? "s" : "")?",
            message: "Reset \(n) photo\(n != 1 ? "s" : "") to the metadata present at import? This discards pending edits in the session but writes nothing to disk. If changes were already applied to disk this session, you can then Apply to write the import values back.",
            confirmLabel: "Reset", destructive: true,
            onConfirm: { dialog = nil; Task { await model.resetPhotos(ids: ids) } },
            onCancel: { dialog = nil })
    }

    private func confirmClear() {
        dialog = ConfirmDialogSpec(
            title: "Clear Session?",
            message: "This will remove all imported photos, GPX files, and pending changes. Photos already written to disk via Apply are not affected.",
            confirmLabel: "Clear Session", destructive: true,
            onConfirm: { dialog = nil; Task { await model.clearSession() } },
            onCancel: { dialog = nil })
    }

    var body: some View {
        let hasPending = session.hasPending
        let hasSelected = !session.selectedIds.isEmpty
        let hasPhotos = !session.photos.isEmpty
        let busy = model.applyBusy
        let canUndoEdit = !session.metadataHistory.isEmpty

        Group {
            if let error = model.rollbackError {
                HStack {
                    Text(error).font(Theme.sm).foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") { model.rollbackError = nil }
                        .controlSize(.small)
                }
                .padding(.horizontal, Theme.Space.s2).padding(.vertical, Theme.Space.s1)
                .background(Theme.danger, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                .padding(.horizontal, Theme.Space.s3).padding(.vertical, Theme.Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) { Spacer() }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Undo Last Edit") { session.undoLastEdit() }
                        .disabled(!canUndoEdit || busy)
                    Button(model.isRollingBack ? "Rolling Back…" : "Roll Back to Last Apply") {
                        Task { await model.rollback() }
                    }
                    .disabled(!session.canRollback || model.isRollingBack)
                    Divider()
                    Button("Reset \(hasSelected ? "Selected" : "All") to Import Values…") { confirmReset() }
                        .disabled(!hasPhotos)
                } label: {
                    ToolbarText("Undo", chevron: true)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(ToolbarBezelButtonStyle())
                .disabled((!session.canRollback && !hasPhotos && !canUndoEdit) || busy || model.isRollingBack)
                .help("Undo the last edit, roll back the last Apply, or reset photos to their import metadata")

                Button { confirmClear() } label: { ToolbarText("Clear Session") }
                    .buttonStyle(ToolbarBezelButtonStyle())
                    .disabled(!hasPhotos && session.gpxFiles.isEmpty)
                    .help("Remove all imported photos, GPX files, and pending changes")

                Button { model.apply() } label: { ToolbarText("Apply", tint: .white) }
                    .buttonStyle(ToolbarBezelButtonStyle(prominent: true))
                    .disabled(!hasPending || busy)
                    .help("Write pending changes to the photo files")
            }
        }
        .confirmDialog($dialog)
    }
}

/// Label for a toolbar button. SwiftUI gives toolbar button text the secondary
/// label color (the tone macOS uses for toolbar icons), which makes words read
/// as disabled; this uses the standard control text color instead, and the
/// standard disabled color when the button is disabled.
struct ToolbarText: View {
    var title: String? = nil
    var systemImage: String? = nil
    var chevron = false
    var tint: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, chevron: Bool = false, tint: Color? = nil) {
        self.title = title; self.chevron = chevron; self.tint = tint
    }

    init(systemImage: String, tint: Color? = nil) {
        self.systemImage = systemImage; self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .medium)) }
            if let title { Text(title) }
            if chevron { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
        }
        .foregroundStyle(!isEnabled ? Color(nsColor: .disabledControlTextColor) : (tint ?? Color(nsColor: .controlTextColor)))
    }
}

/// Push-button bezel for toolbar items. The toolbar ignores `.bordered`, drawing
/// only a faint pill that barely separates from the bar, so this draws the
/// bezel itself: a translucent fill and hairline edge that stand out in both
/// appearances, lighter on hover and darker while pressed. Disabled buttons
/// keep the bezel and dim only their label, as standard push buttons do. The
/// outer padding gives neighbouring items a gutter, since toolbar groups pack
/// items edge to edge.
struct ToolbarBezelButtonStyle: ButtonStyle {
    /// Accent-filled while enabled (the window's default action); the plain
    /// bezel while disabled.
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Bezel(configuration: configuration, prominent: prominent)
    }

    private struct Bezel: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovered = false

        private var fill: Color {
            if prominent && isEnabled {
                return Theme.accent.opacity(configuration.isPressed ? 0.8 : hovered ? 0.9 : 1)
            }
            let base: Double = configuration.isPressed ? 0.24 : hovered && isEnabled ? 0.19 : 0.13
            return Color.primary.opacity(base)
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            let accent = prominent && isEnabled
            configuration.label
                .font(.system(size: 13, weight: accent ? .medium : .regular))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(shape.fill(fill)
                    .overlay(shape.strokeBorder(Color.primary.opacity(accent ? 0 : 0.14), lineWidth: 1)))
                .contentShape(shape)
                .onHover { hovered = $0 }
                .padding(.horizontal, 3)
        }
    }
}
