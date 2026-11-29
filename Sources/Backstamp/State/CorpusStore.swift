import Foundation
import Observation
import BackstampCore

/// Camera / lens / film option lists with recent-use tracking — the port of
/// CorpusContext. Make and Model are separate corpora; models and film types
/// carry their vendor.
@MainActor
@Observable
final class CorpusStore {
    var state = CorpusState.empty

    private func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }

    func load(_ corpus: CorpusState) {
        state = corpus
    }

    func addEntry(category: CorpusCategory, value: String, vendor: String? = nil) {
        let k = key(value)
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let entry = CorpusEntry(value: trimmed, isBuiltin: false, lastUsed: nil, useCount: 0, vendor: vendor)
        switch category {
        case .cameraMake:
            if state.cameraMakeOptions.contains(where: { key($0.value) == k }) { return }
            state.cameraMakeOptions.append(entry)
        case .cameraModel:
            if state.cameraModelOptions.contains(where: { key($0.value) == k && $0.vendor == vendor }) { return }
            state.cameraModelOptions.append(entry)
        case .lens:
            if state.lensOptions.contains(where: { key($0.value) == k }) { return }
            state.lensOptions.append(entry)
        case .filmVendor:
            if state.filmVendors.contains(where: { key($0.value) == k }) { return }
            state.filmVendors.append(entry)
        case .filmType:
            if state.filmTypes.contains(where: { $0.vendor?.lowercased() == vendor?.lowercased() && key($0.value) == k }) { return }
            state.filmTypes.append(entry)
        }
    }

    func removeEntry(category: CorpusCategory, value: String, vendor: String? = nil) {
        let k = key(value)
        switch category {
        case .cameraMake:
            state.cameraMakeOptions.removeAll { key($0.value) == k }
        case .cameraModel:
            state.cameraModelOptions.removeAll { key($0.value) == k && $0.vendor == vendor }
        case .lens:
            state.lensOptions.removeAll { key($0.value) == k }
        case .filmVendor:
            state.filmVendors.removeAll { key($0.value) == k }
            state.filmTypes.removeAll { $0.vendor?.lowercased() == k }
        case .filmType:
            state.filmTypes.removeAll { $0.vendor?.lowercased() == vendor?.lowercased() && key($0.value) == k }
        }
    }

    func recordUse(category: CorpusCategory, value: String, vendor: String? = nil) {
        let k = key(value)
        let now = nowMillis()
        func bump(_ e: CorpusEntry) -> CorpusEntry {
            var out = e
            out.lastUsed = now
            out.useCount += 1
            return out
        }
        switch category {
        case .cameraMake:
            state.cameraMakeOptions = state.cameraMakeOptions.map { key($0.value) == k ? bump($0) : $0 }
        case .cameraModel:
            // Update vendor-exact matches; if none, promote one legacy null-vendor entry.
            var promoted = false
            state.cameraModelOptions = state.cameraModelOptions.map { e in
                guard key(e.value) == k else { return e }
                if e.vendor == vendor { return bump(e) }
                if e.vendor == nil, !promoted {
                    promoted = true
                    var out = bump(e)
                    out.vendor = vendor
                    return out
                }
                return e
            }
        case .lens:
            state.lensOptions = state.lensOptions.map { key($0.value) == k ? bump($0) : $0 }
        case .filmVendor:
            state.filmVendors = state.filmVendors.map { key($0.value) == k ? bump($0) : $0 }
        case .filmType:
            state.filmTypes = state.filmTypes.map { $0.vendor?.lowercased() == vendor?.lowercased() && key($0.value) == k ? bump($0) : $0 }
        }
    }

    /// Recently-used entries first (newest first), then never-used alphabetically.
    static func sorted(_ entries: [CorpusEntry]) -> [CorpusEntry] {
        entries.sorted { a, b in
            switch (a.lastUsed, b.lastUsed) {
            case let (la?, lb?): return la > lb
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.value.localizedCompare(b.value) == .orderedAscending
            }
        }
    }
}
