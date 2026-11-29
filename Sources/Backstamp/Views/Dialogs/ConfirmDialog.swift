import SwiftUI

/// A confirmation: title, message, cancel/confirm actions. Pure text dialogs are
/// presented as standard alerts; dialogs that carry extra content (a radio
/// group, a route preview, a spinner) are presented as sheets.
struct ConfirmDialogSpec: Identifiable {
    var id: String = UUID().uuidString
    var title: String
    var message: Text
    var confirmLabel = "Confirm"
    var cancelLabel = "Cancel"
    var destructive = false
    var infoOnly = false
    /// Work in progress: show a spinner instead of actions and block dismissal.
    var busy = false
    var content: AnyView? = nil
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}

    init(id: String = UUID().uuidString, title: String, message: Text, confirmLabel: String = "Confirm", cancelLabel: String = "Cancel",
         destructive: Bool = false, infoOnly: Bool = false, busy: Bool = false, content: AnyView? = nil,
         onConfirm: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}) {
        self.id = id; self.title = title; self.message = message; self.confirmLabel = confirmLabel
        self.cancelLabel = cancelLabel; self.destructive = destructive; self.infoOnly = infoOnly
        self.busy = busy; self.content = content; self.onConfirm = onConfirm; self.onCancel = onCancel
    }

    init(id: String = UUID().uuidString, title: String, message: String, confirmLabel: String = "Confirm", cancelLabel: String = "Cancel",
         destructive: Bool = false, infoOnly: Bool = false, busy: Bool = false, content: AnyView? = nil,
         onConfirm: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}) {
        self.init(id: id, title: title, message: Text(message), confirmLabel: confirmLabel, cancelLabel: cancelLabel,
                  destructive: destructive, infoOnly: infoOnly, busy: busy, content: content, onConfirm: onConfirm, onCancel: onCancel)
    }

    var usesSheet: Bool { content != nil || busy }
    /// The single button label for information-only dialogs.
    var infoLabel: String { cancelLabel == "Cancel" ? "OK" : cancelLabel }
}

/// Sheet body for dialogs with custom content: a standard macOS sheet layout.
struct StandardDialogView: View {
    let spec: ConfirmDialogSpec

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            Text(spec.title)
                .font(.headline)
            spec.message
                .font(Theme.control)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let content = spec.content {
                content
            }
            HStack {
                Spacer()
                if spec.busy {
                    ProgressView().controlSize(.small)
                } else if spec.infoOnly {
                    Button(spec.infoLabel) { spec.onCancel() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(spec.cancelLabel) { spec.onCancel() }
                        .keyboardShortcut(.cancelAction)
                    Button(spec.confirmLabel) { spec.onConfirm() }
                        .keyboardShortcut(.defaultAction)
                        .tint(spec.destructive ? Theme.danger : nil)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(.top, Theme.Space.s1)
        }
        .padding(Theme.Space.s5)
        .frame(width: 420)
        .interactiveDismissDisabled(spec.busy)
    }
}

private struct ConfirmDialogModifier: ViewModifier {
    @Binding var spec: ConfirmDialogSpec?

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { spec.map { !$0.usesSheet } ?? false },
            set: { if !$0, spec?.usesSheet == false { spec = nil } })
    }

    private var sheetBinding: Binding<ConfirmDialogSpec?> {
        Binding(
            get: { spec?.usesSheet == true ? spec : nil },
            set: { if $0 == nil, spec?.usesSheet == true { spec = nil } })
    }

    func body(content: Content) -> some View {
        content
            .alert(spec?.title ?? "", isPresented: alertBinding, presenting: spec.flatMap { $0.usesSheet ? nil : $0 }) { s in
                if s.infoOnly {
                    Button(s.infoLabel) { s.onCancel() }
                } else {
                    Button(s.cancelLabel, role: .cancel) { s.onCancel() }
                    Button(s.confirmLabel, role: s.destructive ? .destructive : nil) { s.onConfirm() }
                }
            } message: { s in
                s.message
            }
            .sheet(item: sheetBinding) { s in
                StandardDialogView(spec: s)
            }
    }
}

extension View {
    /// Present a confirmation dialog whenever `spec` is non-nil.
    func confirmDialog(_ spec: Binding<ConfirmDialogSpec?>) -> some View {
        modifier(ConfirmDialogModifier(spec: spec))
    }
}

/// Progress sheet for imports and refreshes (the ImportModal).
struct JobProgressSheet: View {
    enum Variant { case importPhotos, refresh }
    let variant: Variant
    let state: JobState
    let onCancel: () -> Void
    let onDismiss: () -> Void

    private var title: String {
        switch (variant, state.isCancelled, state.isCancelling) {
        case (.importPhotos, true, _): return "Import Cancelled"
        case (.importPhotos, _, true): return "Cancelling Import…"
        case (.importPhotos, _, _): return "Importing Photos"
        case (.refresh, true, _): return "Refresh Cancelled"
        case (.refresh, _, true): return "Cancelling Refresh…"
        case (.refresh, _, _): return "Refreshing Metadata"
        }
    }

    private var counter: String {
        var s: String
        if state.isCancelled {
            s = variant == .importPhotos ? "Imported photos removed" : "\(state.done) of \(state.total) refreshed"
        } else {
            s = "\(state.done) of \(state.total)"
        }
        let complete = state.isComplete || (state.total > 0 && state.done >= state.total)
        if complete, !state.isCancelled, state.skipped > 0 {
            s += " · \(state.skipped) duplicate\(state.skipped == 1 ? "" : "s") skipped"
        }
        if !state.errors.isEmpty {
            s += " · \(state.errors.count) error\(state.errors.count == 1 ? "" : "s")"
        }
        return s
    }

    var body: some View {
        let complete = state.isComplete || (state.total > 0 && state.done >= state.total)
        VStack(alignment: .leading, spacing: Theme.Space.s3) {
            Text(title).font(.headline)
            ProgressView(value: Double(state.total > 0 ? state.done : 0), total: Double(max(state.total, 1)))
                .progressViewStyle(.linear)
            Text(counter)
                .font(Theme.sm)
                .foregroundStyle(Theme.textSecondary)
            if !state.errors.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(state.errors.joined(separator: "\n"))
                            .font(Theme.monoSmall)
                            .foregroundStyle(Theme.danger)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Space.s3)
                            .id("end")
                    }
                    .frame(maxHeight: 200)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.danger.opacity(0.2)))
                    .onChange(of: state.errors.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            HStack {
                Spacer()
                if !complete {
                    Button(state.isCancelling ? "Cancelling…" : "Cancel") { onCancel() }
                        .disabled(state.isCancelling)
                } else if !state.errors.isEmpty {
                    Button("Done") { onDismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Theme.Space.s5)
        .frame(width: 400)
        .interactiveDismissDisabled()
        .task(id: complete && state.errors.isEmpty) {
            // Auto-dismiss shortly after a clean finish.
            if complete && state.errors.isEmpty {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { onDismiss() }
            }
        }
    }
}

/// Two-phase apply progress sheet (applying → undoing) with the error list.
struct ApplySheet: View {
    let phase: ApplyPhase
    let onCancel: () -> Void
    let onDismiss: () -> Void

    @ViewBuilder
    private func progress(_ done: Int, _ total: Int) -> some View {
        ProgressView(value: Double(done), total: Double(max(total, 1))).progressViewStyle(.linear)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s4) {
            switch phase {
            case .idle:
                EmptyView()
            case .applying(let done, let total, _):
                Text("Writing \(done) of \(total) photos…").font(.headline)
                progress(done, total)
                HStack { Spacer(); Button("Cancel") { onCancel() } }
            case .undoing(let done, let total):
                if total == 0 {
                    Text("Rolling back…").font(.headline)
                    ProgressView().progressViewStyle(.linear)
                } else {
                    Text("Undoing \(done) of \(total) photos… (cannot cancel)").font(.headline)
                    progress(done, total)
                }
            case .complete(let errors):
                if errors.isEmpty {
                    Text("All photos written successfully.").font(.headline)
                    progress(1, 1)
                    HStack { Spacer(); Button("Dismiss") { onDismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                } else {
                    Text("\(errors.count) file(s) could not be written.").font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            ForEach(errors) { e in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.filePath.isEmpty ? e.photoId : e.filePath).font(Theme.sm)
                                    Text(e.error).font(Theme.xs).foregroundStyle(Theme.danger)
                                }
                                .padding(.horizontal, Theme.Space.s2).padding(.vertical, Theme.Space.s1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            }
                        }
                    }
                    .frame(maxHeight: 300)
                    HStack { Spacer(); Button("Dismiss") { onDismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                }
            case .cancelled:
                Text("Changes cancelled.").font(.headline)
                HStack { Spacer(); Button("Dismiss") { onDismiss() }.keyboardShortcut(.defaultAction) }
            }
        }
        .padding(Theme.Space.s6)
        .frame(width: 480)
        .interactiveDismissDisabled()
        .task(id: phase) {
            // Auto-dismiss after 1.5s when complete with no errors.
            if case .complete(let errors) = phase, errors.isEmpty {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled { onDismiss() }
            }
        }
    }
}

/// User-facing error display with a Copy button.
struct ErrorSheet: View {
    let message: String
    let onDismiss: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Error").font(.headline).foregroundStyle(Theme.danger)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message, forType: .string)
                    copied = true
                    Task { try? await Task.sleep(nanoseconds: 2_000_000_000); copied = false }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, Theme.Space.s5).padding(.vertical, Theme.Space.s4)
            Divider()
            ScrollView {
                Text(message)
                    .font(Theme.mono)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.s5).padding(.vertical, Theme.Space.s4)
            }
            .frame(minHeight: 80, maxHeight: 400)
            .background(Theme.bg)
            Divider()
            HStack {
                Spacer()
                Button("Dismiss") { onDismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Theme.Space.s5).padding(.vertical, Theme.Space.s3)
        }
        .frame(width: 520)
    }
}

/// Dev-mode error log viewer.
struct DevLogSheet: View {
    let entries: [DevLogEntry]
    let onClear: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Dev Log").font(.headline)
                Spacer()
                Button("Clear") { onClear() }
                Button("Close") { onClose() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Theme.Space.s5).padding(.vertical, Theme.Space.s4)
            Divider()
            if entries.isEmpty {
                Text("No warnings or errors.")
                    .font(Theme.control).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.s5)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(entries.reversed()) { e in
                            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s2) {
                                Text(e.level == .warn ? "⚠" : "✕")
                                    .font(Theme.xs)
                                    .foregroundStyle(e.level == .warn ? Theme.warning : Theme.danger)
                                    .frame(width: 16)
                                Text(e.message).font(Theme.mono).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(e.timestamp.formatted(date: .omitted, time: .standard))
                                    .font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.horizontal, Theme.Space.s5).padding(.vertical, Theme.Space.s2)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 500)
            }
        }
        .frame(width: 600)
    }
}
