import SwiftUI
import BackstampCore

/// Grid size: − makes tiles smaller (more columns), + makes them larger.
struct GridSizeControlView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ui = model.ui
        let nextLarger = ui.gridColumns - 1
        let nextSmaller = ui.gridColumns + 1
        let nextSmallerTilePx = floor((ui.panelWidth - CGFloat(nextSmaller - 1) * Theme.gridGap) / CGFloat(nextSmaller))
        let canGrow = ui.gridColumns > 2
        let canShrink = nextSmallerTilePx >= 200
        HStack(spacing: 0) {
            Button { ui.setGridColumns(nextSmaller) } label: { ToolbarText(systemImage: "minus") }
                .disabled(!canShrink)
                .help("Smaller tiles")
            Button { ui.setGridColumns(nextLarger) } label: { ToolbarText(systemImage: "plus") }
                .disabled(!canGrow)
                .help("Larger tiles")
        }
        .buttonStyle(ToolbarBezelButtonStyle())
        .fixedSize()
    }
}

/// Capture-date filter popover. Unset bounds display the session's first/last
/// photo dates, so the panel opens showing the full range rather than empty inputs.
struct TimeFilterPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ui = model.ui
        let session = model.session
        let timeActive = ui.photoFilters.dateAfter != nil || ui.photoFilters.dateBefore != nil
        let range = Selectors.photoDateRange(session.photos, workingTimezone: ui.workingTimezone)
        let minDate = range.flatMap { DayDate.date(from: $0.min) }
        let maxDate = range.flatMap { DayDate.date(from: $0.max) }
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            VStack(alignment: .leading, spacing: 4) {
                Text("On or after").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                DatePicker("On or after", selection: Binding(
                    get: { DayDate.date(from: ui.photoFilters.dateAfter ?? range?.min ?? "") ?? Date() },
                    set: { ui.setPhotoFilters(dateAfter: .some(DayDate.string(from: $0))) }),
                    in: (minDate ?? .distantPast)...(DayDate.date(from: ui.photoFilters.dateBefore ?? "") ?? maxDate ?? .distantFuture),
                    displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("On or before").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                DatePicker("On or before", selection: Binding(
                    get: { DayDate.date(from: ui.photoFilters.dateBefore ?? range?.max ?? "") ?? Date() },
                    set: { ui.setPhotoFilters(dateBefore: .some(DayDate.string(from: $0))) }),
                    in: (DayDate.date(from: ui.photoFilters.dateAfter ?? "") ?? minDate ?? .distantPast)...(maxDate ?? .distantFuture),
                    displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
            }
            Divider()
            HStack {
                Spacer()
                Button("Reset") { ui.setPhotoFilters(dateAfter: .some(nil), dateBefore: .some(nil)) }
                    .disabled(!timeActive)
            }
        }
        .padding(Theme.Space.s3)
        .frame(width: 240)
    }
}

/// Camera filter popover. Options always derive from the full photo set, so a
/// value can't disappear from the panel just because another filter currently
/// hides its photos.
struct CameraFilterPanel: View {
    @Environment(AppModel.self) private var model

    private var selectedCameras: Set<String> { Set(model.ui.photoFilters.cameras ?? []) }

    private func toggleCamera(_ key: String) {
        var next = selectedCameras
        if next.contains(key) { next.remove(key) } else { next.insert(key) }
        // An emptied list means "no camera filter", not "hide everything".
        model.ui.setPhotoFilters(cameras: .some(next.isEmpty ? nil : Array(next)))
    }

    var body: some View {
        let options = Selectors.cameraOptions(from: model.session.photos)
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(options) { option in
                        Toggle(isOn: Binding(get: { selectedCameras.contains(option.key) }, set: { _ in toggleCamera(option.key) })) {
                            HStack {
                                Text(option.label).font(Theme.control).lineLimit(1).truncationMode(.tail)
                                Spacer()
                                Text("\(option.count)").font(Theme.xs).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, Theme.Space.s1)
                    }
                }
            }
            .frame(maxHeight: 260)
            Divider()
            HStack {
                Spacer()
                Button("Reset") { model.ui.setPhotoFilters(cameras: .some(nil)) }
                    .disabled(selectedCameras.isEmpty)
            }
        }
        .padding(Theme.Space.s3)
        .frame(width: 260)
    }
}

/// "YYYY-MM-DD" ⇄ Date at noon UTC, for date pickers that edit day keys.
enum DayDate {
    static func date(from key: String) -> Date? {
        guard let d = DateTimeKit.parseDate(key) else { return nil }
        var c = DateComponents()
        c.year = d.year; c.month = d.month; c.day = d.day; c.hour = 12
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = DateTimeKit.utc
        return cal.date(from: c)
    }

    static func string(from date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = DateTimeKit.utc
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
}
