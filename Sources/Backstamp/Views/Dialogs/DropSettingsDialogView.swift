import SwiftUI
import BackstampCore

/// Shows exactly what each group would change on a drop and lets the user toggle
/// each group or choose Copy Left / Interpolate Between / Copy Right.
struct DropSettingsDialogView: View {
    let drop: PendingDrop
    let initialSettings: DropSettings
    let onResolve: (DropSettings?) -> Void

    @State private var settings: DropSettings

    init(drop: PendingDrop, initialSettings: DropSettings, onResolve: @escaping (DropSettings?) -> Void) {
        self.drop = drop
        self.initialSettings = initialSettings
        self.onResolve = onResolve
        _settings = State(initialValue: DropSettingsDialogView.snapToAvailable(initialSettings, drop))
    }

    private var isClone: Bool { drop.target.isPhoto }

    /// Snaps a remembered gapMode away from a side whose neighbor doesn't exist
    /// (edge-of-block gaps), so the dialog never shows a disabled option selected.
    static func snapToAvailable(_ settings: DropSettings, _ drop: PendingDrop) -> DropSettings {
        if drop.target.isPhoto { return settings }
        var out = settings
        for group in InheritGroup.allCases {
            var s = out[group]
            if s.gapMode == .before, drop.neighborBefore == nil {
                s.gapMode = group == .camera ? .after : .interpolate
            } else if s.gapMode == .after, drop.neighborAfter == nil {
                s.gapMode = group == .camera ? .before : .interpolate
            }
            out[group] = s
        }
        return out
    }

    /// Preview always shows what each group WOULD set; the enabled checkbox
    /// controls whether it applies.
    private var previewChanges: [String: MetadataPatch] {
        var all = settings
        for g in InheritGroup.allCases { all[g].enabled = true }
        return Inheritance.computeInheritance(
            draggingPhotos: drop.draggingPhotos, target: drop.target, targetPhoto: drop.targetPhoto,
            neighborBefore: drop.neighborBefore, neighborAfter: drop.neighborAfter, settings: all)
    }

    static func format(_ group: InheritGroup, _ c: MetadataPatch?) -> String? {
        guard let c else { return nil }
        switch group {
        case .timestamp:
            let parts = [c.text(.captureDate), c.text(.captureTime)].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        case .location:
            guard let lat = c.number(.gpsLat), let lng = c.number(.gpsLng) else { return nil }
            return String(format: "%.5f, %.5f", lat, lng)
        case .camera:
            var parts: [String] = []
            let cam = [c.text(.cameraMake), c.text(.cameraModel)].compactMap { $0 }.joined(separator: " ")
            if !cam.isEmpty { parts.append(cam) }
            if let lens = c.text(.lens) { parts.append(lens) }
            let film = [c.text(.filmVendor), c.text(.filmType)].compactMap { $0 }.joined(separator: " ")
            if !film.isEmpty { parts.append(film) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    private func preview(for group: InheritGroup) -> String {
        let photos = drop.draggingPhotos
        if photos.isEmpty { return "—" }
        let changes = previewChanges
        let first = DropSettingsDialogView.format(group, changes[photos[0].id])
        let last = DropSettingsDialogView.format(group, changes[photos[photos.count - 1].id])
        if first == nil && last == nil { return "Nothing to inherit" }
        if photos.count == 1 || first == last { return first ?? last ?? "—" }
        return "\(first ?? "—") → \(last ?? "—")"
    }

    @ViewBuilder
    private func row(_ group: InheritGroup) -> some View {
        let setting = settings[group]
        let available = isClone
            ? Inheritance.hasGroupData(drop.targetPhoto, group)
            : Inheritance.hasGroupData(drop.neighborBefore, group) || Inheritance.hasGroupData(drop.neighborAfter, group)
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            if !available {
                Toggle(isOn: .constant(false)) { Text(group.label).font(.system(size: 12, weight: .semibold)) }
                    .toggleStyle(.checkbox)
                    .disabled(true)
                Text("Nothing to inherit").font(Theme.xs).italic().foregroundStyle(Theme.textSecondary).opacity(0.7)
            } else {
                Toggle(isOn: Binding(get: { settings[group].enabled }, set: { settings[group].enabled = $0 })) {
                    Text(group.label).font(.system(size: 12, weight: .semibold))
                }
                .toggleStyle(.checkbox)

                if !isClone, choiceMatters(group) {
                    Picker("\(group.label) source", selection: Binding(get: { settings[group].gapMode }, set: { settings[group].gapMode = $0 })) {
                        Text("Copy Left").tag(GapMode.before).disabled(drop.neighborBefore == nil)
                        if group != .camera {
                            Text("Interpolate Between").tag(GapMode.interpolate)
                        }
                        Text("Copy Right").tag(GapMode.after).disabled(drop.neighborAfter == nil)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(!setting.enabled)
                    .fixedSize()
                }

                Text(setting.enabled ? preview(for: group) : "Don't inherit")
                    .font(Theme.xs)
                    .italic(!setting.enabled)
                    .foregroundStyle(Theme.textSecondary)
                    .opacity(setting.enabled ? 1 : 0.5)
                    .fixedSize(horizontal: false, vertical: true)

                if !isClone, group == .timestamp, setting.gapMode == .interpolate, drop.neighborBefore == nil || drop.neighborAfter == nil {
                    Text("One neighbor is missing — times are offset from the neighbor by 1 minute per photo.")
                        .font(.system(size: 10)).italic().foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.horizontal, Theme.Space.s3).padding(.vertical, Theme.Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.glassBg, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.glassBorder))
    }

    /// Hide the source selector when every option would produce the same result.
    private func choiceMatters(_ group: InheritGroup) -> Bool {
        let before = drop.neighborBefore, after = drop.neighborAfter
        if Inheritance.hasGroupData(before, group), Inheritance.hasGroupData(after, group) {
            return group.fields.contains { before!.currentMetadata[$0] != after!.currentMetadata[$0] }
        }
        return group == .timestamp
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(0.5)
            .foregroundStyle(Theme.textSecondary)
            .padding(.top, Theme.Space.s3).padding(.bottom, Theme.Space.s2)
    }

    var body: some View {
        let count = drop.draggingPhotos.count
        VStack(alignment: .leading, spacing: 0) {
            Text(isClone ? "Clone settings from photo" : "Inherit settings from neighbors")
                .font(.headline)
                .frame(maxWidth: .infinity)
            Text("\(count == 1 ? "1 photo" : "\(count) photos") will \(isClone ? "adopt the target photo's values" : "take values from the photos on either side").")
                .font(Theme.xs).foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.Space.s1).padding(.bottom, Theme.Space.s4)
            if isClone {
                VStack(spacing: Theme.Space.s2) {
                    ForEach(InheritGroup.allCases, id: \.self) { row($0) }
                }
            } else {
                sectionLabel("Interpolate")
                VStack(spacing: Theme.Space.s2) {
                    row(.timestamp)
                    row(.location)
                }
                sectionLabel("Copy")
                row(.camera)
            }
            Text("In the future, hold ⌘ while dropping to adopt these settings automatically.")
                .font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.Space.s4)
            HStack {
                Spacer()
                Button("Cancel") { onResolve(nil) }.keyboardShortcut(.cancelAction)
                Button("Accept") { onResolve(settings) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(.top, Theme.Space.s3)
        }
        .padding(Theme.Space.s5)
        .frame(width: 460)
    }
}
