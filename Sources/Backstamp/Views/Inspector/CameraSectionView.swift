import SwiftUI
import BackstampCore

/// Make, Model, Lens, Film Vendor and Film Type combo boxes backed by the corpus.
struct CameraSectionView: View {
    @Environment(AppModel.self) private var model
    let selectedPhotos: [Photo]
    @State private var dialog: ConfirmDialogSpec?

    private var corpus: CorpusStore { model.corpus }
    private var selectedIds: [String] { selectedPhotos.map(\.id) }

    private func applyChanges(_ changes: MetadataPatch, ids: [String]) {
        model.setPending(ids: ids, changes: changes, context: "Failed to save camera edits")
    }

    private func maybeConfirm<T: Hashable>(_ changes: MetadataPatch, current: Derived<T>, _ getter: @escaping (Metadata) -> T?) {
        if current.isMultiple {
            let ids = selectedIds
            dialog = overwriteConfirm(count: InspectorUtils.distinctCount(selectedPhotos, getter),
                                      onConfirm: { applyChanges(changes, ids: ids); dialog = nil },
                                      onCancel: { dialog = nil })
        } else {
            applyChanges(changes, ids: selectedIds)
        }
    }

    private func recordUse(_ category: CorpusCategory, _ value: String, vendor: String? = nil) {
        corpus.recordUse(category: category, value: value, vendor: vendor)
        let backend = model.backend
        Task.detached { try? backend?.recordCorpusUse(category: category.rawValue, value: value, vendor: vendor) }
    }

    private func add(_ category: CorpusCategory, _ value: String, vendor: String? = nil, context: String) {
        corpus.addEntry(category: category, value: value, vendor: vendor)
        let backend = model.backend
        model.perform(context) { try backend?.addCorpusEntry(category: category.rawValue, value: value, vendor: vendor) }
    }

    private func remove(_ category: CorpusCategory, _ value: String, vendor: String? = nil, context: String) {
        corpus.removeEntry(category: category, value: value, vendor: vendor)
        let backend = model.backend
        model.perform(context) { try backend?.removeCorpusEntry(category: category.rawValue, value: value, vendor: vendor) }
    }

    var body: some View {
        let cameraMake = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.cameraMake }
        let cameraModel = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.cameraModel }
        let lens = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.lens }
        let filmVendor = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.filmVendor }
        let filmType = InspectorUtils.deriveFieldValue(selectedPhotos) { $0.filmType }

        // Model is enabled only when a single, known make is selected.
        let activeMake = cameraMake.value
        let modelOptions = CorpusStore.sorted(activeMake.map { make in
            corpus.state.cameraModelOptions.filter { $0.vendor == nil || $0.vendor!.lowercased() == make.lowercased() }
        } ?? [])
        let activeVendor = filmVendor.value
        let typeOptions = CorpusStore.sorted(activeVendor.map { vendor in
            corpus.state.filmTypes.filter { ($0.vendor ?? "").lowercased() == vendor.lowercased() }
        } ?? [])

        InspectorSection(title: "Camera Details") {
            if selectedPhotos.isEmpty {
                Text("No photos selected").font(Theme.control).foregroundStyle(Theme.textSecondary).padding(.vertical, Theme.Space.s2)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.s3) {
                    HStack(alignment: .top, spacing: Theme.Space.s2) {
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            subLabel("Make")
                            ComboBoxField(
                                label: "", value: cameraMake,
                                entries: CorpusStore.sorted(corpus.state.cameraMakeOptions),
                                placeholder: cameraMake.isMultiple ? "Multiple Values" : "Make",
                                onSelect: { value in
                                    // Clearing/changing make also clears model since model depends on make.
                                    var c = MetadataPatch(); c.set(.cameraMake, text: value.isEmpty ? nil : value); c.set(.cameraModel, text: nil)
                                    maybeConfirm(c, current: cameraMake) { $0.cameraMake }
                                    recordUse(.cameraMake, value)
                                },
                                onAddEntry: { add(.cameraMake, $0, context: "Failed to save equipment list changes") },
                                onRemoveEntry: { remove(.cameraMake, $0, context: "Failed to save equipment list changes") })
                        }
                        .frame(width: 118)
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            subLabel("Model")
                            ComboBoxField(
                                label: "", value: activeMake != nil ? cameraModel : .none,
                                entries: modelOptions,
                                placeholder: activeMake == nil ? "Select make first" : (cameraModel.isMultiple ? "Multiple Values" : "Model"),
                                disabled: activeMake == nil,
                                onSelect: { value in
                                    maybeConfirm(.text(.cameraModel, value.isEmpty ? nil : value), current: cameraModel) { $0.cameraModel }
                                    if let activeMake { recordUse(.cameraModel, value, vendor: activeMake) }
                                },
                                onAddEntry: { if let activeMake { add(.cameraModel, $0, vendor: activeMake, context: "Failed to save equipment list changes") } },
                                onRemoveEntry: { if let activeMake { remove(.cameraModel, $0, vendor: activeMake, context: "Failed to save equipment list changes") } })
                        }
                    }
                    ComboBoxField(
                        label: "Lens", value: lens,
                        entries: CorpusStore.sorted(corpus.state.lensOptions),
                        onSelect: { value in
                            maybeConfirm(.text(.lens, value), current: lens) { $0.lens }
                            recordUse(.lens, value)
                        },
                        onAddEntry: { add(.lens, $0, context: "Failed to save equipment list changes") },
                        onRemoveEntry: { remove(.lens, $0, context: "Failed to save equipment list changes") })
                    HStack(alignment: .top, spacing: Theme.Space.s2) {
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            subLabel("Film Vendor")
                            ComboBoxField(
                                label: "", value: filmVendor,
                                entries: CorpusStore.sorted(corpus.state.filmVendors),
                                placeholder: filmVendor.isMultiple ? "Multiple Values" : "Vendor",
                                onSelect: { value in
                                    // Clearing vendor also clears type since type depends on vendor.
                                    var c = MetadataPatch(); c.set(.filmVendor, text: value.isEmpty ? nil : value); c.set(.filmType, text: nil)
                                    maybeConfirm(c, current: filmVendor) { $0.filmVendor }
                                    recordUse(.filmVendor, value)
                                },
                                onAddEntry: { add(.filmVendor, $0, context: "Failed to save film list changes") },
                                onRemoveEntry: { value in
                                    // Cascade: remove all types for this vendor, then remove the vendor.
                                    for t in corpus.state.filmTypes where (t.vendor ?? "").lowercased() == value.lowercased() {
                                        remove(.filmType, t.value, vendor: value, context: "Failed to save film list changes")
                                    }
                                    remove(.filmVendor, value, context: "Failed to save film list changes")
                                })
                        }
                        .frame(width: 118)
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            subLabel("Film Type")
                            ComboBoxField(
                                label: "", value: activeVendor != nil ? filmType : .none,
                                entries: typeOptions,
                                placeholder: activeVendor == nil ? "Select vendor first" : (filmType.isMultiple ? "Multiple Values" : "Type"),
                                disabled: activeVendor == nil,
                                onSelect: { value in
                                    // Always include current vendor so the write layer has both fields.
                                    var c = MetadataPatch(); c.set(.filmVendor, text: activeVendor); c.set(.filmType, text: value.isEmpty ? nil : value)
                                    maybeConfirm(c, current: filmType) { $0.filmType }
                                    if let activeVendor { recordUse(.filmType, value, vendor: activeVendor) }
                                },
                                onAddEntry: { if let activeVendor { add(.filmType, $0, vendor: activeVendor, context: "Failed to save film list changes") } },
                                onRemoveEntry: { if let activeVendor { remove(.filmType, $0, vendor: activeVendor, context: "Failed to save film list changes") } })
                        }
                    }
                }
            }
        }
        .confirmDialog($dialog)
    }

    private func subLabel(_ text: String) -> some View {
        Text(text.uppercased()).font(Theme.xs).kerning(0.4).foregroundStyle(Theme.textSecondary)
    }
}
