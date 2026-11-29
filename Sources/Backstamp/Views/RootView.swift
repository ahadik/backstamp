import SwiftUI
import BackstampCore

/// Layered layout: the photo manager fills the window, the inspector is a
/// standard trailing inspector column with its own toolbar segment, and the
/// map floats over the bottom-left corner of the grid.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if model.sessionLoading {
                Theme.bg
                ProgressView().controlSize(.small)
            } else {
                PhotoManagerView()
                    // Each toolbar segment shows its own pane's colour instead of
                    // the grey system material, so the bar belongs to the column
                    // beneath it rather than reading as a separate strip.
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                    .overlay(alignment: .bottomLeading) {
                        MapPanelView()
                            .frame(height: model.ui.mapPanelHeight)
                            .padding(.horizontal, Theme.Space.s3)
                            .padding(.bottom, Theme.Space.s3)
                    }
                    .inspector(isPresented: .constant(true)) {
                        // The surface extends up behind the toolbar segment so the
                        // bar takes on the inspector's colour. The inspector's scroll
                        // view handles the toolbar inset itself (see InspectorPanelView).
                        VStack(spacing: 0) {
                            InspectorToolbarHost()
                            InspectorPanelView()
                        }
                        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                        .inspectorColumnWidth(min: Theme.inspectorWidth, ideal: Theme.inspectorWidth, max: Theme.inspectorWidth)
                        .background(Theme.surface.ignoresSafeArea())
                    }
                if model.previewOpen {
                    PreviewOverlay()
                }
            }
        }
        .background(Theme.bg)
        .sheet(isPresented: Binding(get: { !model.applyPhase.isIdle }, set: { if !$0 { model.dismissApply() } })) {
            ApplySheet(phase: model.applyPhase, onCancel: { model.cancelApply() }, onDismiss: { model.dismissApply() })
        }
        .sheet(isPresented: Binding(get: { model.ui.error != nil }, set: { if !$0 { model.ui.error = nil } })) {
            ErrorSheet(message: model.ui.error ?? "") { model.ui.error = nil }
        }
        .sheet(isPresented: Binding(get: { model.devLogOpen }, set: { model.devLogOpen = $0 })) {
            DevLogSheet(entries: model.devEntries, onClear: { DevLog.shared.clear() }, onClose: { model.devLogOpen = false })
        }
        .onChange(of: model.session.photos) { _, _ in model.reconcileTimezones() }
        .task { await model.start() }
    }
}
