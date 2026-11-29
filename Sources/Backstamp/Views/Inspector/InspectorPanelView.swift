import SwiftUI
import BackstampCore

/// Right-hand inspector: file info for a single photo, then the Date & Time,
/// Camera Details and Location sections.
struct InspectorPanelView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let selected = model.session.selectedPhotos
        let single = selected.count == 1 ? selected[0] : nil
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    // Room for the toolbar the scroll view runs under (see below).
                    // When the rollback banner is showing, the content already
                    // starts below the bar.
                    if model.rollbackError == nil { Color.clear.frame(height: model.ui.toolbarInset) }
                    if let single {
                        VStack(alignment: .leading, spacing: Theme.Space.s1) {
                            Text(single.fileName).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                            Text((single.filePath as NSString).deletingLastPathComponent).font(Theme.xs).foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Theme.Space.s4).padding(.horizontal, Theme.Space.s3).padding(.bottom, Theme.Space.s3)
                        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
                    }
                    DateTimeSectionView(selectedPhotos: selected)
                    CameraSectionView(selectedPhotos: selected)
                    LocationSectionView(selectedPhotos: selected)
                }
            }
            // Run under the toolbar segment like the grid does. The inset is a
            // spacer in the content rather than a content margin: in an inspector
            // pane SwiftUI applies any top scroll inset twice (it shrinks the clip
            // view by it and also sets it as the scroll view's content inset),
            // which pushed the sections a full toolbar height too far down.
            .contentMargins(.top, model.ui.toolbarInset, for: .scrollIndicators)
            .ignoresSafeArea(edges: .top)
        }
        .background(Theme.surface)
    }
}

/// Section wrapper: uppercase label, top border, consistent padding.
struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s2) {
            SectionLabel(text: title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.s4).padding(.horizontal, Theme.Space.s3)
        .overlay(alignment: .top) { Theme.border.frame(height: 1) }
    }
}

/// "You are about to overwrite N different values with a single value. Continue?"
func overwriteConfirm(count: Int, onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) -> ConfirmDialogSpec {
    ConfirmDialogSpec(
        title: "Overwrite Multiple Values?",
        message: Text("You are about to overwrite ") + Text("\(count)").bold() + Text(" different values with a single value. Continue?"),
        confirmLabel: "Overwrite",
        onConfirm: onConfirm,
        onCancel: onCancel)
}
