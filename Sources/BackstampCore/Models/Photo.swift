import Foundation

public enum FileStatus: String, Codable, Hashable, Sendable {
    case ok
    case missing
}

public struct Photo: Identifiable, Hashable, Sendable {
    public var id: String
    public var filePath: String
    public var fileStatus: FileStatus
    /// Absolute paths of the cached JPEG thumbnails (400px and 2560px longest edge).
    public var thumbnailSmall: String
    public var thumbnailLarge: String
    /// Snapshot at import, never mutated.
    public var originalMetadata: Metadata
    /// Applied + pending changes merged.
    public var currentMetadata: Metadata
    public var pendingChanges: MetadataPatch?

    public init(
        id: String, filePath: String, fileStatus: FileStatus = .ok,
        thumbnailSmall: String, thumbnailLarge: String,
        originalMetadata: Metadata, currentMetadata: Metadata, pendingChanges: MetadataPatch? = nil
    ) {
        self.id = id; self.filePath = filePath; self.fileStatus = fileStatus
        self.thumbnailSmall = thumbnailSmall; self.thumbnailLarge = thumbnailLarge
        self.originalMetadata = originalMetadata; self.currentMetadata = currentMetadata
        self.pendingChanges = pendingChanges
    }

    public var fileName: String { (filePath as NSString).lastPathComponent }

    public var hasLocation: Bool {
        currentMetadata.gpsLat != nil && currentMetadata.gpsLng != nil
    }
}

public struct TrackPoint: Hashable, Codable, Sendable {
    public var lat: Double
    public var lng: Double
    /// Unix epoch seconds (UTC)
    public var timestamp: Int

    public init(lat: Double, lng: Double, timestamp: Int) {
        self.lat = lat; self.lng = lng; self.timestamp = timestamp
    }
}

public struct GpxFile: Identifiable, Hashable, Sendable {
    public var id: String
    public var filePath: String
    /// Epoch milliseconds.
    public var addedAt: Int64
    public var trackPoints: [TrackPoint]
    public var thumbnailPath: String?
    /// IANA zone at the first track point, or nil when none resolves.
    public var timezone: String?

    public init(id: String, filePath: String, addedAt: Int64, trackPoints: [TrackPoint], thumbnailPath: String?, timezone: String?) {
        self.id = id; self.filePath = filePath; self.addedAt = addedAt
        self.trackPoints = trackPoints; self.thumbnailPath = thumbnailPath; self.timezone = timezone
    }

    public var fileName: String { (filePath as NSString).lastPathComponent }
}

public enum CorpusCategory: String, CaseIterable, Hashable, Sendable {
    case cameraMake = "camera_make"
    case cameraModel = "camera_model"
    case lens
    case filmVendor = "film_vendor"
    case filmType = "film_type"
}

public struct CorpusEntry: Hashable, Sendable {
    public var value: String
    public var isBuiltin: Bool
    /// Epoch milliseconds of last use, nil if never used.
    public var lastUsed: Int64?
    public var useCount: Int
    /// Camera make for model entries, film vendor for film type entries.
    public var vendor: String?

    public init(value: String, isBuiltin: Bool, lastUsed: Int64?, useCount: Int, vendor: String? = nil) {
        self.value = value; self.isBuiltin = isBuiltin; self.lastUsed = lastUsed
        self.useCount = useCount; self.vendor = vendor
    }
}

public struct CorpusState: Hashable, Sendable {
    public var cameraMakeOptions: [CorpusEntry]
    public var cameraModelOptions: [CorpusEntry]
    public var lensOptions: [CorpusEntry]
    public var filmVendors: [CorpusEntry]
    public var filmTypes: [CorpusEntry]

    public init(cameraMakeOptions: [CorpusEntry] = [], cameraModelOptions: [CorpusEntry] = [], lensOptions: [CorpusEntry] = [], filmVendors: [CorpusEntry] = [], filmTypes: [CorpusEntry] = []) {
        self.cameraMakeOptions = cameraMakeOptions
        self.cameraModelOptions = cameraModelOptions
        self.lensOptions = lensOptions
        self.filmVendors = filmVendors
        self.filmTypes = filmTypes
    }

    public static let empty = CorpusState()
}

/// Session-level photo filters. Dates are inclusive day keys ("YYYY-MM-DD") in
/// the working timezone; `cameras` holds camera keys (see `cameraKeyOf`), with
/// nil meaning "no camera filter" — distinct from [] so an emptied checkbox
/// list falls back to showing everything rather than nothing.
public struct PhotoFilters: Hashable, Sendable {
    public var dateAfter: String?
    public var dateBefore: String?
    public var cameras: [String]?

    public init(dateAfter: String? = nil, dateBefore: String? = nil, cameras: [String]? = nil) {
        self.dateAfter = dateAfter; self.dateBefore = dateBefore; self.cameras = cameras
    }

    public static let empty = PhotoFilters()

    public var isActive: Bool {
        dateAfter != nil || dateBefore != nil || (cameras.map { !$0.isEmpty } ?? false)
    }
}
