import Foundation
import Observation
import BackstampCore

/// Grid columns, map height, working timezone, filters — the port of
/// UIContext. Preference changes are saved through the backend as they happen.
@MainActor
@Observable
final class UIStore {
    var workingTimezone = "America/Los_Angeles"
    var gridColumns = 5
    /// Current photo grid panel width in px (updated by the grid).
    var panelWidth: CGFloat = 800
    /// Height of the window toolbar, measured by the grid from its safe area.
    /// The inspector's scroll view uses it as its top content margin.
    var toolbarInset: CGFloat = 52
    var mapPanelHeight: CGFloat = 200
    /// Session-only view filters, never persisted.
    var photoFilters = PhotoFilters.empty
    var error: String?

    /// Persists a preference; set by the app once the backend is up.
    @ObservationIgnored var persistSetting: ((String, String) -> Void)?
    @ObservationIgnored private var heightSaveTask: Task<Void, Never>?

    func setWorkingTimezone(_ tz: String) {
        guard tz != workingTimezone else { return }
        workingTimezone = tz
        persistSetting?("ui.workingTimezone", tz)
    }

    func setGridColumns(_ columns: Int) {
        let next = max(1, columns)
        guard next != gridColumns else { return }
        gridColumns = next
        persistSetting?("ui.gridColumns", String(next))
    }

    func setMapPanelHeight(_ height: CGFloat) {
        mapPanelHeight = max(60, height)
        // 500 ms debounce, like the original.
        heightSaveTask?.cancel()
        let value = mapPanelHeight
        heightSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.persistSetting?("ui.mapPanelHeight", String(Int(value.rounded())))
        }
    }

    func setPhotoFilters(dateAfter: String?? = nil, dateBefore: String?? = nil, cameras: [String]?? = nil) {
        var f = photoFilters
        if let dateAfter { f.dateAfter = dateAfter }
        if let dateBefore { f.dateBefore = dateBefore }
        if let cameras { f.cameras = cameras }
        photoFilters = f
    }

    func resetPhotoFilters() {
        photoFilters = .empty
    }

    /// Fires on session hydrate and Clear Session; filters are session-scoped
    /// view state, so both start from a clean slate.
    func restore(workingTimezone: String, gridColumns: Int, mapPanelHeight: Double) {
        self.workingTimezone = workingTimezone
        self.gridColumns = gridColumns
        self.mapPanelHeight = CGFloat(mapPanelHeight)
        photoFilters = .empty
    }
}
