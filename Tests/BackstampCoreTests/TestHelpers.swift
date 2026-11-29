import XCTest
@testable import BackstampCore

func makePhoto(_ id: String, _ meta: Metadata = Metadata(), current: Metadata? = nil, pending: MetadataPatch? = nil) -> Photo {
    Photo(id: id, filePath: "/photos/\(id).jpg", fileStatus: .ok, thumbnailSmall: "", thumbnailLarge: "",
          originalMetadata: meta, currentMetadata: current ?? meta, pendingChanges: pending)
}

func pts(_ data: [(Int, Double, Double)]) -> [TrackPoint] {
    data.map { TrackPoint(lat: $0.1, lng: $0.2, timestamp: $0.0) }
}

func patch(_ entries: [MetadataField: FieldValue?]) -> MetadataPatch { MetadataPatch(entries) }

func XCTAssertCloseTo(_ a: Double?, _ b: Double, _ digits: Int = 6, file: StaticString = #filePath, line: UInt = #line) {
    guard let a else { XCTFail("nil", file: file, line: line); return }
    XCTAssertEqual(a, b, accuracy: pow(10, -Double(digits)) / 2, file: file, line: line)
}
