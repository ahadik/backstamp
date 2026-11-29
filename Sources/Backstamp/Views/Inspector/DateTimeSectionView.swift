import SwiftUI
import AppKit
import BackstampCore

/// Date, time, timezone, read-only offset, and the hour increment control.
struct DateTimeSectionView: View {
    @Environment(AppModel.self) private var model
    let selectedPhotos: [Photo]

    @State private var dialog: ConfirmDialogSpec?
    @State private var tzMismatchMode: TzMismatchMode = .adjust
    @State private var tzSearch = ""
    @State private var tzTyped = false
    @State private var tzOpen = false
    @State private var incrementHours = 1
    @State private var localTime = ""
    @State private var datePickerOpen = false
    @State private var dateHovered = false
    @FocusState private var timeFocused: Bool
    @FocusState private var tzFocused: Bool

    enum TzMismatchMode { case adjust, keep }

    private var selectedIds: [String] { selectedPhotos.map(\.id) }
    private let persistContext = "Failed to save date/time edits"

    /// The stored offset is not set here: the session store derives it from the
    /// resulting date, time, and zone for every edit, whatever control made it.
    private func dispatchChanges(_ changes: MetadataPatch) {
        model.setPending(ids: selectedIds, changes: changes, context: persistContext)
    }

    private func maybeConfirm<T: Hashable>(_ current: Derived<T>, _ getter: @escaping (Metadata) -> T?, _ changes: MetadataPatch) {
        if current.isMultiple {
            dialog = overwriteConfirm(count: InspectorUtils.distinctCount(selectedPhotos, getter),
                                      onConfirm: { dispatchChanges(changes); dialog = nil },
                                      onCancel: { dialog = nil })
        } else {
            dispatchChanges(changes)
        }
    }

    // MARK: Date

    private func setDate(_ value: String, current: Derived<String>) {
        var changes = MetadataPatch.text(.captureDate, value)
        if selectedPhotos.allSatisfy({ $0.currentMetadata.captureTime == nil }) {
            changes.set(.captureTime, text: "00:00:00")
        }
        maybeConfirm(current, { $0.captureDate }, changes)
    }

    private func clearDate(current: Derived<String>) {
        if case .value = current {
            maybeConfirm(current, { $0.captureDate }, .text(.captureDate, nil))
        }
    }

    // MARK: Time

    private func commitTime(_ text: String, current: Derived<String>) {
        if let parsed = DateTimeKit.parseTimeInput(text) {
            maybeConfirm(current, { $0.captureTime }, .text(.captureTime, parsed))
        } else {
            maybeConfirm(current, { $0.captureTime }, .text(.captureTime, nil))
        }
    }

    // MARK: Timezone

    private func zoneOffset(for photo: Photo, _ tz: String) -> String? {
        guard let cd = photo.currentMetadata.captureDate else { return nil }
        return DateTimeKit.utcOffsetFor(date: cd, time: photo.currentMetadata.captureTime, zone: tz)
    }

    private func selectTimezone(_ tz: String, current: Derived<String>) {
        tzOpen = false
        tzSearch = ""
        tzTyped = false
        if current.isMultiple {
            let count = InspectorUtils.distinctCount(selectedPhotos) { $0.timezone }
            dialog = overwriteConfirm(count: count, onConfirm: { dialog = nil; beginTimezoneChange(tz) }, onCancel: { dialog = nil })
        } else {
            beginTimezoneChange(tz)
        }
    }

    /// A photo disagrees with the chosen zone when it carries an offset and the
    /// zone resolves to a different one at that photo's capture instant. Photos
    /// with no offset have nothing to disagree with and are relabelled silently.
    private func beginTimezoneChange(_ tz: String) {
        let photos = selectedPhotos
        let mismatched = photos.filter { p in
            guard let off = p.currentMetadata.utcOffset, let next = zoneOffset(for: p, tz) else { return false }
            return DateTimeKit.offsetToMinutes(next) != DateTimeKit.offsetToMinutes(off)
        }
        if mismatched.isEmpty {
            applyTimezone(photos, tz, mode: .keep)
            return
        }
        func uniqueLabel(_ values: [String?]) -> String? {
            let set = Set(values)
            guard set.count == 1, let first = set.first, let only = first else { return nil }
            return DateTimeKit.formatUtcOffset(only)
        }
        let zoneLabel = uniqueLabel(mismatched.map { zoneOffset(for: $0, tz) })
        let currentLabel = uniqueLabel(mismatched.map { $0.currentMetadata.utcOffset })
        var sampleCurrent: String? = nil
        var sampleAdjusted: String? = nil
        if mismatched.count == 1 {
            let m = mismatched[0].currentMetadata
            if let cd = m.captureDate, let ct = m.captureTime, let off = m.utcOffset,
               let shifted = DateTimeKit.wallClockInZone(date: cd, time: ct, utcOffset: off, zone: tz) {
                sampleCurrent = DateTimeKit.formatTimeDisplay(ct)
                sampleAdjusted = DateTimeKit.formatTimeDisplay(shifted.time)
            }
        }
        let tzName = workingTimezones.first { $0.value == tz }?.name ?? tz
        let n = mismatched.count
        let times = n == 1 ? "time" : "times"
        let message: Text
        if let zoneLabel, let currentLabel {
            let who: Text = n == 1
                ? (Text("this photo records ") + Text(currentLabel).bold())
                : (Text("\(n)").bold() + Text(" photos record ") + Text(currentLabel).bold())
            message = Text(tzName).bold() + Text(" is ") + Text(zoneLabel).bold() + Text(" at the time of capture, but ") + who + Text(". Do you want to adjust the capture \(times) by this offset?")
        } else {
            message = Text(tzName).bold() + Text(" has a different UTC offset than ") + Text("\(n)").bold() + Text(" \(n == 1 ? "photo" : "photos") currently record. Do you want to adjust the capture \(times) by this offset?")
        }
        tzMismatchMode = .adjust
        var adjustLabel = "Adjust capture \(times)"
        if let sampleCurrent, let sampleAdjusted { adjustLabel += " (from \(sampleCurrent) to \(sampleAdjusted))" }
        dialog = ConfirmDialogSpec(
            title: "Timezone Changes UTC Offset",
            message: message,
            content: AnyView(TzModePicker(adjustLabel: adjustLabel, keepLabel: "Keep capture \(times)", onChange: { tzMismatchMode = $0 })),
            onConfirm: { applyTimezone(photos, tz, mode: tzMismatchMode); dialog = nil },
            onCancel: { dialog = nil })
    }

    /// Set the zone on every selected photo, refreshing each photo's offset to the
    /// zone's value at its capture instant. "adjust" re-expresses the wall clock in
    /// the new zone so the moment of capture is preserved; "keep" leaves the wall
    /// clock alone.
    private func applyTimezone(_ photos: [Photo], _ tz: String, mode: TzMismatchMode) {
        var updates: [(id: String, changes: MetadataPatch)] = []
        for photo in photos {
            let m = photo.currentMetadata
            let next = zoneOffset(for: photo, tz)
            var changes = MetadataPatch()
            changes.set(.timezone, text: tz)
            changes.set(.utcOffset, text: next)
            if mode == .adjust, let next, let cd = m.captureDate, let ct = m.captureTime, let off = m.utcOffset,
               DateTimeKit.offsetToMinutes(off) != DateTimeKit.offsetToMinutes(next),
               let shifted = DateTimeKit.wallClockInZone(date: cd, time: ct, utcOffset: off, zone: tz) {
                changes.set(.captureDate, text: shifted.date)
                changes.set(.captureTime, text: shifted.time)
            }
            updates.append((photo.id, changes))
        }
        model.setPendingBatch(updates, context: persistContext)
    }

    private func increment(_ direction: Int) {
        for photo in selectedPhotos {
            let m = photo.currentMetadata
            guard let cd = m.captureDate, let ct = m.captureTime,
                  let shifted = DateTimeKit.shiftWallClock(date: cd, time: ct, zone: m.timezone, hours: direction * incrementHours) else { continue }
            var changes = MetadataPatch()
            changes.set(.captureDate, text: shifted.date)
            changes.set(.captureTime, text: shifted.time)
            model.setPending(ids: [photo.id], changes: changes, context: persistContext)
        }
    }

    // MARK: Body

    var body: some View {
        let captureDate = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.captureDate }
        let captureTime = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.captureTime }
        let timezone = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.timezone }
        let recordedOffset = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.utcOffset }
        let captureDates = DateTimeKit.distinctCaptureDates(selectedPhotos)
        // The field keeps the current zone until the user types; only typed text filters.
        let filtered = filteredTimezones(search: tzTyped ? tzSearch : "")
        var zones = filtered.map(\.value)
        if let tz = timezone.value { zones.append(tz) }
        let zoneOffsets = DateTimeKit.resolveZoneOffsets(zones: zones, dates: captureDates)
        let zoneLabel: (String, String) -> String = { value, name in
            if let resolved = zoneOffsets[value] ?? nil { return "\(name) · \(DateTimeKit.formatZoneOffset(resolved))" }
            return name
        }
        let offsetsHidden = !captureDates.isEmpty && filtered.contains { (zoneOffsets[$0.value] ?? nil) == nil }
        let incrementEnabled = !selectedPhotos.isEmpty && selectedPhotos.allSatisfy { $0.currentMetadata.captureDate != nil && $0.currentMetadata.captureTime != nil }
        let tzOption = timezone.value.flatMap { tz in workingTimezones.first { $0.value == tz } }
        let tzDisplay = timezone.value.map { zoneLabel($0, tzOption?.name ?? $0) } ?? ""

        var offsetLabel = "—"
        var offsetSource: String? = nil
        if timezone.isMultiple {
            offsetLabel = "Multiple Values"
        } else if let tz = timezone.value {
            offsetLabel = (zoneOffsets[tz] ?? nil)?.offset ?? (captureDates.isEmpty ? "—" : "Varies")
            offsetSource = "from selected timezone"
        } else if recordedOffset.isMultiple {
            offsetLabel = "Multiple Values"
        } else if let off = recordedOffset.value {
            offsetLabel = DateTimeKit.formatUtcOffset(off) ?? off
            offsetSource = "from camera"
        }

        return InspectorSection(title: "Date & Time") {
            if selectedPhotos.isEmpty {
                Text("No photos selected").font(Theme.control).foregroundStyle(Theme.textSecondary).padding(.vertical, Theme.Space.s2)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.s2) {
                    row("Date") { dateField(captureDate) }
                    row("Time") {
                        TextField(captureTime.isMultiple ? "Multiple Values" : "--",
                                  text: Binding(get: { timeFocused ? localTime : (captureTime.value.map(DateTimeKit.formatTimeDisplay) ?? "") },
                                                set: { localTime = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .font(Theme.control)
                            .focused($timeFocused)
                            .onSubmit { timeFocused = false }
                            .onChange(of: timeFocused) { _, focused in
                                if focused {
                                    localTime = captureTime.value.map(DateTimeKit.formatTimeDisplay) ?? ""
                                } else {
                                    commitTime(localTime, current: captureTime)
                                }
                            }
                    }
                    HStack(alignment: .top, spacing: Theme.Space.s2) {
                        Text("Timezone").font(Theme.sm).foregroundStyle(Theme.textSecondary).frame(width: 60, alignment: .leading).padding(.top, 5)
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            TextField(timezone.isMultiple ? "Multiple Values" : "Not set",
                                      text: Binding(get: { tzOpen ? tzSearch : tzDisplay },
                                                    set: { if $0 != tzSearch { tzTyped = true }; tzSearch = $0 }))
                                .textFieldStyle(.roundedBorder)
                                .font(Theme.control)
                                .foregroundStyle(timezone.isMultiple ? Theme.warning : Theme.text)
                                .focused($tzFocused)
                                .onSubmit {
                                    if tzOpen, tzTyped, let first = filtered.first { selectTimezone(first.value, current: timezone) }
                                    tzFocused = false
                                }
                                .onChange(of: tzFocused) { _, focused in
                                    if focused {
                                        tzSearch = tzDisplay
                                        tzTyped = false
                                        tzOpen = true
                                        selectAllInFocusedField()
                                    } else {
                                        tzOpen = false
                                        tzSearch = ""
                                        tzTyped = false
                                    }
                                }
                                .popover(isPresented: $tzOpen, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                                    timezoneList(filtered, timezone: timezone, zoneLabel: zoneLabel, offsetsHidden: offsetsHidden)
                                }
                            if timezone.isMultiple, !tzOpen {
                                Text("Selection contains multiple timezones").font(Theme.xs).foregroundStyle(Theme.warning)
                            }
                        }
                    }
                    row("Offset") {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s2) {
                            Text(offsetLabel).font(Theme.control)
                            if let offsetSource { Text(offsetSource).font(Theme.xs).foregroundStyle(Theme.textSecondary) }
                        }
                        .padding(.horizontal, Theme.Space.s2)
                    }
                    Theme.border.frame(height: 1).padding(.top, Theme.Space.s1)
                    HStack(spacing: Theme.Space.s1) {
                        Button { increment(-1) } label: { Image(systemName: "minus") }
                            .disabled(!incrementEnabled)
                            .help(incrementEnabled ? "" : "Set date and time first")
                        TextField("", value: $incrementHours, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.center)
                            .frame(width: 48)
                            .disabled(!incrementEnabled)
                            .onChange(of: incrementHours) { _, v in if v < 1 { incrementHours = 1 } }
                        Text("hrs").font(Theme.sm).foregroundStyle(Theme.textSecondary)
                        Button { increment(1) } label: { Image(systemName: "plus") }
                            .disabled(!incrementEnabled)
                            .help(incrementEnabled ? "" : "Set date and time first")
                    }
                    .padding(.top, Theme.Space.s1)
                }
            }
        }
        .confirmDialog($dialog)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: Theme.Space.s2) {
            Text(label).font(Theme.sm).foregroundStyle(Theme.textSecondary).frame(width: 60, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func dateField(_ captureDate: Derived<String>) -> some View {
        if let value = captureDate.value, let date = DayDate.date(from: value) {
            HStack(spacing: 4) {
                DatePicker("Date", selection: Binding(get: { date }, set: { setDate(DayDate.string(from: $0), current: captureDate) }), displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .font(Theme.control)
                Button { clearDate(current: captureDate) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.textSecondary)
                    .help("Clear date")
                    .opacity(dateHovered ? 1 : 0)
            }
            .onHover { dateHovered = $0 }
        } else {
            Button {
                datePickerOpen = true
            } label: {
                Text(captureDate.isMultiple ? "Multiple Values" : "--/--/----")
                    .font(Theme.control)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)
            .popover(isPresented: $datePickerOpen, arrowEdge: .bottom) {
                DatePicker("Date", selection: Binding(get: { Date() }, set: { datePickerOpen = false; setDate(DayDate.string(from: $0), current: captureDate) }), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding(Theme.Space.s2)
            }
        }
    }

    private func timezoneList(_ filtered: [TimezoneOption], timezone: Derived<String>, zoneLabel: @escaping (String, String) -> String, offsetsHidden: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(filtered, id: \.value) { tz in
                    Button { selectTimezone(tz.value, current: timezone); tzFocused = false } label: {
                        Text(zoneLabel(tz.value, tz.name)).font(Theme.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Theme.Space.s2).padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if filtered.isEmpty {
                    Text("No timezones match").font(Theme.sm).foregroundStyle(Theme.textSecondary).padding(Theme.Space.s2)
                }
                if offsetsHidden, !filtered.isEmpty {
                    Divider()
                    Text("Some offsets hidden — selection spans a daylight saving change")
                        .font(Theme.xs).foregroundStyle(Theme.textSecondary).padding(Theme.Space.s2)
                }
            }
        }
        .frame(width: 280)
        .frame(maxHeight: 200)
    }
}

/// Adjust / Keep radio group for the timezone mismatch dialog.
struct TzModePicker: View {
    let adjustLabel: String
    let keepLabel: String
    let onChange: (DateTimeSectionView.TzMismatchMode) -> Void
    @State private var mode: DateTimeSectionView.TzMismatchMode = .adjust

    var body: some View {
        Picker("Mode", selection: $mode) {
            Text(adjustLabel).tag(DateTimeSectionView.TzMismatchMode.adjust)
            Text(keepLabel).tag(DateTimeSectionView.TzMismatchMode.keep)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .font(Theme.xs)
        .onChange(of: mode) { _, m in onChange(m) }
    }
}
