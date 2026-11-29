import Foundation

/// Turns ExifTool's JSON for one file into a `Metadata` value plus keywords.
/// Applies the XMP-over-EXIF tag preferences and the film-stock split that
/// every Backstamp release has used, so files tagged by 1.x read back the same.
public enum MetadataParsing {
    static func str(_ v: Any?) -> String? {
        switch v {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    static func nonEmpty(_ v: Any?) -> String? {
        guard let s = str(v), !s.isEmpty else { return nil }
        return s
    }

    public static func parseMetadata(_ json: [String: Any]) -> Metadata {
        let xmpDt = nonEmpty(json["XMP:DateTimeOriginal"])
        let exifDt = nonEmpty(json["DateTimeOriginal"])

        // Prefer XMP (ISO 8601 with offset), fall back to EXIF
        let (captureDate, captureTime): (String?, String?)
        if let xmp = xmpDt {
            (captureDate, captureTime) = parseXmpDatetime(xmp)
        } else if let exif = exifDt {
            (captureDate, captureTime) = parseExifDatetime(exif)
        } else {
            (captureDate, captureTime) = (nil, nil)
        }

        var utcOffset: String? = nonEmpty(json["OffsetTimeOriginal"]).map { $0 == "Z" ? "+00:00" : $0 }
        if utcOffset == nil { utcOffset = xmpDt.flatMap(extractUtcOffset) }
        if utcOffset == nil { utcOffset = exifDt.flatMap(extractUtcOffset) }

        let gpsLat = parseGpsCoord(str(json["GPSLatitude"]), str(json["GPSLatitudeRef"]))
        let gpsLng = parseGpsCoord(str(json["GPSLongitude"]), str(json["GPSLongitudeRef"]))

        let make = (str(json["Make"]) ?? "").trimmingCharacters(in: .whitespaces)
        let model = (str(json["Model"]) ?? "").trimmingCharacters(in: .whitespaces)

        let lens = nonEmpty(json["LensModel"]).map { $0.trimmingCharacters(in: .whitespaces) }

        let filmStr = (nonEmpty(json["FilmStock"]) ?? nonEmpty(json["Film"])).map { $0.trimmingCharacters(in: .whitespaces) }
        var filmVendor: String? = nil
        var filmType: String? = nil
        if let s = filmStr {
            if let sp = s.firstIndex(of: " ") {
                filmVendor = String(s[..<sp])
                filmType = String(s[s.index(after: sp)...])
            } else {
                filmVendor = s
            }
        }

        return Metadata(
            captureDate: captureDate,
            captureTime: captureTime,
            utcOffset: utcOffset,
            // `timezone` holds an IANA zone name; EXIF only carries a fixed ±HH:MM
            // offset, which is not one. Leaving it unset lets the location-based
            // suggestion fill in the real zone.
            timezone: nil,
            gpsLat: gpsLat,
            gpsLng: gpsLng,
            cameraMake: make.isEmpty ? nil : make,
            cameraModel: model.isEmpty ? nil : model,
            lens: lens,
            filmVendor: filmVendor,
            filmType: filmType)
    }

    /// Collect keywords from IPTC:Keywords and XMP:Subject, deduplicated by lowercase.
    public static func extractKeywords(_ json: [String: Any]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for key in ["IPTC:Keywords", "XMP:Subject"] {
            switch json[key] {
            case let arr as [Any]:
                for v in arr {
                    if let s = str(v) {
                        let kw = s.trimmingCharacters(in: .whitespaces).lowercased()
                        if !kw.isEmpty, seen.insert(kw).inserted { out.append(kw) }
                    }
                }
            case let s as String:
                for part in s.split(whereSeparator: { $0 == "," || $0 == ";" }) {
                    let kw = part.trimmingCharacters(in: .whitespaces).lowercased()
                    if !kw.isEmpty, seen.insert(kw).inserted { out.append(kw) }
                }
            default: break
            }
        }
        return out
    }

    /// Extract the UTC offset from a datetime string, e.g.
    /// "2024-03-15T14:30:00+09:00" → "+09:00", "2024:03:15 14:30:00-08:00" → "-08:00".
    public static func extractUtcOffset(_ dt: String) -> String? {
        let chars = Array(dt)
        guard let sep = chars.firstIndex(of: "T") ?? chars.firstIndex(of: " ") else { return nil }
        let timePart = Array(chars[(sep + 1)...])
        if timePart.last == "Z" { return "+00:00" }
        guard timePart.count > 8 else { return nil }
        let afterHms = Array(timePart[8...])
        for sign in ["+", "-"] as [Character] {
            if let pos = afterHms.firstIndex(of: sign), pos + 6 <= afterHms.count {
                return String(afterHms[pos..<(pos + 6)])
            }
        }
        return nil
    }

    /// Parse EXIF datetime "YYYY:MM:DD HH:MM:SS" into (date, time).
    public static func parseExifDatetime(_ s: String) -> (String?, String?) {
        guard let sp = s.firstIndex(of: " ") else { return (nil, nil) }
        let date = s[..<sp].replacingOccurrences(of: ":", with: "-")
        let rest = Array(s[s.index(after: sp)...])
        guard date.count == 10, rest.count >= 8 else { return (nil, nil) }
        return (date, String(rest[0..<8]))
    }

    /// Parse XMP ISO 8601 datetime "YYYY-MM-DDTHH:MM:SS±HH:MM" into (date, time).
    public static func parseXmpDatetime(_ s: String) -> (String?, String?) {
        guard let t = s.firstIndex(of: "T") else { return (nil, nil) }
        let date = String(s[..<t])
        let rest = String(s[s.index(after: t)...])
        // Strip timezone offset
        let time = rest.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "+" || $0 == "-" || $0 == "Z" }).first.map(String.init) ?? rest
        let hms = Array(time)
        guard hms.count >= 8, date.count == 10 else { return (nil, nil) }
        return (date, String(hms[0..<8]))
    }

    /// Parse GPS coordinate "37.769422" with a direction ref "N"/"S"/"E"/"W".
    public static func parseGpsCoord(_ value: String?, _ reference: String?) -> Double? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces) else { return nil }
        // ExifTool coordFormat "%.6f" returns "37.769422 N" or just "37.769422"
        let numStr: String
        var dirFromValue: String? = nil
        if let sp = raw.firstIndex(of: " ") {
            numStr = String(raw[..<sp])
            dirFromValue = String(raw[raw.index(after: sp)...]).trimmingCharacters(in: .whitespaces)
        } else {
            numStr = raw
        }
        guard let v = Double(numStr) else { return nil }
        guard let dir = dirFromValue ?? reference else { return nil }
        return (dir == "S" || dir == "W") ? -v : v
    }

    /// Parse the raw JSON string returned by ExifTool (an array with one object per file).
    public static func parseExifToolOutput(_ json: String) throws -> Metadata {
        parseMetadata(try ExifToolProcess.parseJsonObject(json))
    }
}
