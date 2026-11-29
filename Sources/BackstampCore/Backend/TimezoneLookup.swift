import Foundation
import ZoneDetect

/// Offline lat/lng → IANA timezone lookup backed by the bundled ZoneDetect
/// database (no network, no API key).
public final class TimezoneLookup: @unchecked Sendable {
    public static let shared = TimezoneLookup()

    private var db: OpaquePointer?
    private let lock = NSLock()

    private init() {
        if let url = Bundle.module.url(forResource: "timezone21", withExtension: "bin") {
            db = ZDOpenDatabase(url.path)
        }
        if db == nil {
            FileHandle.standardError.write(Data("[timezone] timezone database not found; lookups will return nothing\n".utf8))
        }
    }

    deinit {
        if let db { ZDCloseDatabase(db) }
    }

    /// IANA zone name for a coordinate, or nil when the point falls outside all
    /// known timezone polygons (e.g. open ocean) or the database is unavailable.
    public func timezone(lat: Double, lng: Double) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return nil }
        guard let cstr = ZDHelperSimpleLookupString(db, Float(lat), Float(lng)) else { return nil }
        defer { ZDHelperSimpleLookupStringFree(cstr) }
        let name = String(cString: cstr)
        return name.isEmpty ? nil : name
    }
}
