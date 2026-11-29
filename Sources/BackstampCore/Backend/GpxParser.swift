import Foundation

/// GPX 1.0 / 1.1 track parsing: every `<trkpt>` with a `<time>` becomes a track
/// point; points are returned sorted by timestamp.
public enum GpxParser {
    public static func parse(path: String) throws -> [TrackPoint] {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw ExifToolError("open \(path): file not readable")
        }
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        if !parser.parse(), delegate.points.isEmpty {
            let reason = parser.parserError?.localizedDescription ?? "invalid XML"
            throw ExifToolError("parse \(path): \(reason)")
        }
        return delegate.points.sorted { $0.timestamp < $1.timestamp }
    }

    public static func timestampRange(_ points: [TrackPoint]) -> (min: Int, max: Int)? {
        guard let first = points.first, let last = points.last else { return nil }
        return (first.timestamp, last.timestamp)
    }

    /// True if [a.min, a.max] and [b.min, b.max] overlap (inclusive).
    public static func rangesOverlap(_ a: (min: Int, max: Int), _ b: (min: Int, max: Int)) -> Bool {
        a.min <= b.max && b.min <= a.max
    }

    static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseTime(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let d = isoFractional.date(from: t) ?? isoPlain.date(from: t) {
            return Int(d.timeIntervalSince1970.rounded(.down))
        }
        // GPX time without a zone designator is still UTC per spec.
        if let d = isoPlain.date(from: t + "Z") ?? isoFractional.date(from: t + "Z") {
            return Int(d.timeIntervalSince1970.rounded(.down))
        }
        return nil
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var points: [TrackPoint] = []
        private var trackDepth = 0
        private var currentLat: Double?
        private var currentLng: Double?
        private var currentTime: Int?
        private var inTrkpt = false
        private var inTime = false
        private var timeText = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let local = localName(name)
            switch local {
            case "trk": trackDepth += 1
            case "trkpt" where trackDepth > 0:
                inTrkpt = true
                currentLat = attributes["lat"].flatMap(Double.init)
                currentLng = attributes["lon"].flatMap(Double.init)
                currentTime = nil
            case "time" where inTrkpt:
                inTime = true
                timeText = ""
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTime { timeText += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let local = localName(name)
            switch local {
            case "trk": trackDepth = max(0, trackDepth - 1)
            case "time" where inTime:
                inTime = false
                currentTime = GpxParser.parseTime(timeText)
            case "trkpt" where inTrkpt:
                inTrkpt = false
                if let lat = currentLat, let lng = currentLng, let ts = currentTime {
                    points.append(TrackPoint(lat: lat, lng: lng, timestamp: ts))
                }
            default: break
            }
        }

        private func localName(_ name: String) -> String {
            if let colon = name.lastIndex(of: ":") { return String(name[name.index(after: colon)...]) }
            return name
        }
    }
}
