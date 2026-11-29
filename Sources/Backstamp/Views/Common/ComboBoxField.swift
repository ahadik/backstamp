import SwiftUI
import AppKit
import BackstampCore

/// Searchable corpus-backed combo box: a text field that opens a filtered list,
/// with an "Add “…”" option for new values and a remove action per custom entry.
struct ComboBoxField: View {
    var label: String
    var value: Derived<String>
    var entries: [CorpusEntry]
    var placeholder: String? = nil
    var disabled = false
    var onSelect: (String) -> Void
    var onAddEntry: (String) -> Void
    var onRemoveEntry: (String) -> Void

    @State private var open = false
    @State private var search = ""
    /// False until the user edits the text: the field keeps showing the current
    /// value on focus, and only typed text filters the list.
    @State private var typed = false
    @State private var removeConfirm: String?
    @FocusState private var focused: Bool

    private static func normalize(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.lowercased().trimmingCharacters(in: .whitespaces)
    }

    private var displayValue: String { value.value ?? "" }
    private var inputPlaceholder: String { value.isMultiple ? "Multiple Values" : (placeholder ?? label) }
    private var effectiveSearch: String { typed ? search : "" }
    private var searchKey: String { ComboBoxField.normalize(effectiveSearch) }
    private var filtered: [CorpusEntry] {
        effectiveSearch.trimmingCharacters(in: .whitespaces).isEmpty ? entries : entries.filter { ComboBoxField.normalize($0.value).contains(searchKey) }
    }
    private var exactMatch: Bool { entries.contains { ComboBoxField.normalize($0.value) == searchKey } }
    private var showAddOption: Bool { !effectiveSearch.trimmingCharacters(in: .whitespaces).isEmpty && !exactMatch }
    private var valueNotInCorpus: Bool {
        guard let v = value.value else { return false }
        return !entries.contains { ComboBoxField.normalize($0.value) == ComboBoxField.normalize(v) }
    }

    private func openList() {
        if disabled { return }
        open = true
        search = displayValue
        typed = false
        focused = true
    }

    private func close() {
        open = false
        search = ""
        typed = false
    }

    private func select(_ v: String) {
        close()
        onSelect(v)
    }

    private func add() {
        let trimmed = search.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return }
        onAddEntry(trimmed)
        onSelect(trimmed)
        close()
    }

    private func addExisting() {
        guard let v = value.value else { return }
        onAddEntry(v)
        close()
    }

    /// Enter commits what the search resolves to: an exact match, else the first
    /// match, else a new entry.
    private func submit() {
        if open, typed, !search.trimmingCharacters(in: .whitespaces).isEmpty {
            if let exact = filtered.first(where: { ComboBoxField.normalize($0.value) == searchKey }) { select(exact.value) }
            else if let first = filtered.first { select(first.value) }
            else if showAddOption { add() }
        }
        focused = false
        close()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s1) {
            if !label.isEmpty {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 4) {
                TextField(inputPlaceholder, text: Binding(get: { open ? search : displayValue }, set: { if $0 != search { typed = true }; search = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.control)
                    .italic(valueNotInCorpus && !open)
                    .focused($focused)
                    .disabled(disabled)
                    .onSubmit { submit() }
                    .onChange(of: focused) { _, f in
                        if f {
                            if !open { open = true; search = displayValue; typed = false }
                            selectAllInFocusedField()
                        } else {
                            close()
                        }
                    }
                Button { if open { focused = false; close() } else { openList() } } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.textSecondary)
                .disabled(disabled)
            }
            .popover(isPresented: Binding(get: { open && removeConfirm == nil }, set: { if !$0 { close(); focused = false } }), attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                list
            }
            .popover(isPresented: Binding(get: { removeConfirm != nil }, set: { if !$0 { removeConfirm = nil } }), arrowEdge: .bottom) {
                if let v = removeConfirm {
                    VStack(alignment: .leading, spacing: Theme.Space.s3) {
                        (Text("Remove ") + Text("“\(v)”").bold() + Text(" from the list? Photos already tagged with this value are not affected."))
                            .font(Theme.control)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            Button("Cancel") { removeConfirm = nil }.keyboardShortcut(.cancelAction)
                            Button("Remove", role: .destructive) { onRemoveEntry(v); removeConfirm = nil }.tint(Theme.danger).keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(Theme.Space.s3)
                    .frame(width: 280)
                }
            }
        }
        .opacity(disabled ? 0.4 : 1)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showAddOption {
                    optionButton("Add “\(search.trimmingCharacters(in: .whitespaces))”", accent: true) { add() }
                }
                if valueNotInCorpus, !typed, let v = value.value {
                    optionButton("Add “\(v)” to list", accent: true) { addExisting() }
                }
                if !filtered.isEmpty, showAddOption { Divider().padding(.vertical, Theme.Space.s1) }
                ForEach(filtered, id: \.value) { entry in
                    EntryRow(entry: entry, onSelect: { select(entry.value) }, onRemove: { removeConfirm = entry.value })
                }
                if filtered.isEmpty, !showAddOption {
                    Text("No options match").font(Theme.sm).foregroundStyle(Theme.textSecondary).padding(Theme.Space.s2)
                }
            }
            .padding(.vertical, 2)
        }
        .frame(width: 260)
        .frame(maxHeight: 220)
    }

    private func optionButton(_ title: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: accent ? .medium : .regular))
                .foregroundStyle(accent ? Theme.accent : Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.s2).padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private struct EntryRow: View {
        let entry: CorpusEntry
        let onSelect: () -> Void
        let onRemove: () -> Void
        @State private var hovered = false

        var body: some View {
            HStack {
                Button(action: onSelect) {
                    Text(entry.value).font(Theme.control).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !entry.isBuiltin {
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(hovered ? Theme.danger : Theme.textSecondary)
                    .help("Remove “\(entry.value)”")
                    .opacity(hovered ? 1 : 0)
                }
            }
            .padding(.horizontal, Theme.Space.s2).padding(.vertical, 5)
            .background(hovered ? Theme.glassBg : Color.clear)
            .onHover { hovered = $0 }
        }
    }
}


/// Select the text of the field that just took focus, so typing replaces the
/// current value the way a combo box does.
@MainActor
func selectAllInFocusedField() {
    DispatchQueue.main.async {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
    }
}
