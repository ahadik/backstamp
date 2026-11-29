import Foundation

public enum WriteTarget: Equatable {
    case inline(URL)   // JPEG, TIFF, HEIC: atomic temp-file + rename
    case sidecar(URL)  // all RAW formats: write to <original>.xmp
}

public func writeTarget(for path: URL) -> WriteTarget {
    switch path.pathExtension.lowercased() {
    case "jpg", "jpeg", "tif", "tiff", "heic": return .inline(path)
    default: return .sidecar(path.deletingPathExtension().appendingPathExtension("xmp"))
    }
}

public struct FieldWrite: Sendable {
    /// snake_case field name.
    public var field: String
    public var value: String?
    public init(field: String, value: String?) { self.field = field; self.value = value }
}

public struct PhotoWrite: Sendable {
    public var photoId: String
    public var filePath: URL
    public var fields: [FieldWrite]
    public var utcOffset: String?
    public init(photoId: String, filePath: URL, fields: [FieldWrite], utcOffset: String?) {
        self.photoId = photoId; self.filePath = filePath; self.fields = fields; self.utcOffset = utcOffset
    }
}

/// Field-to-ExifTool tag translation and the inline / sidecar write strategies.
public enum WriteMetadata {
    /// Assemble ExifTool argument strings for the given fields.
    public static func buildExifToolArgs(_ write: PhotoWrite) -> [String] {
        var args: [String] = []
        var captureDate: String? = nil
        var captureTime: String? = nil
        var hasDateClear = false
        var filmVendor: String? = nil
        var filmType: String? = nil
        var hasFilmVendor = false

        for fw in write.fields {
            switch fw.field {
            case "capture_date":
                captureDate = fw.value
                if fw.value == nil { hasDateClear = true }
            case "capture_time":
                captureTime = fw.value
            case "utc_offset":
                break // handled separately below
            case "film_vendor":
                filmVendor = fw.value
                hasFilmVendor = true
            case "film_type":
                filmType = fw.value
            default:
                args += fieldToArgs(fw)
            }
        }

        // Combine film_vendor + film_type into a single FilmStock tag.
        if hasFilmVendor {
            if let vendor = filmVendor {
                let stock: String
                if let t = filmType, !t.isEmpty { stock = "\(vendor) \(t)" } else { stock = vendor }
                args.append("-XMP-pm:FilmStock=\(stock)")
            } else {
                args.append("-XMP-pm:FilmStock=")
            }
        } else if let t = filmType {
            args.append("-XMP-pm:FilmStock=\(t)")
        }

        // Merge captureDate + captureTime → DateTimeOriginal (and sibling date fields)
        if hasDateClear {
            args += ["-DateTimeOriginal=", "-CreateDate=", "-ModifyDate=", "-OffsetTimeOriginal="]
        } else if let date = captureDate {
            let time = captureTime ?? "00:00:00"
            let dt = "\(date.replacingOccurrences(of: "-", with: ":")) \(time)"
            // Write all three EXIF date fields so viewers that show CreateDate or
            // ModifyDate display the same capture datetime the user specified.
            args.append("-DateTimeOriginal=\(dt)")
            args.append("-CreateDate=\(dt)")
            args.append("-ModifyDate=\(dt)")
            // Sync the file-system modification timestamp so Finder also shows the
            // capture date rather than the time the Apply button was clicked.
            args.append("-FileModifyDate=\(dt)")
            if let offset = write.utcOffset {
                args.append("-OffsetTimeOriginal=\(offset)")
            }
        }
        return args
    }

    static func fieldToArgs(_ fw: FieldWrite) -> [String] {
        switch fw.field {
        case "gps_lat":
            if let v = fw.value, let lat = Double(v) {
                // Signed value plus explicit Ref: XMP derives the hemisphere from the
                // sign, embedded EXIF needs the Ref. Passing both is correct for every
                // write target (issue #21).
                return ["-GPSLatitude=\(FieldValue.jsNumberString(lat))", "-GPSLatitudeRef=\(lat >= 0 ? "N" : "S")"]
            }
            return ["-GPSLatitude=", "-GPSLatitudeRef="]
        case "gps_lng":
            if let v = fw.value, let lng = Double(v) {
                return ["-GPSLongitude=\(FieldValue.jsNumberString(lng))", "-GPSLongitudeRef=\(lng >= 0 ? "E" : "W")"]
            }
            return ["-GPSLongitude=", "-GPSLongitudeRef="]
        case "camera_make": return [fw.value.map { "-Make=\($0)" } ?? "-Make="]
        case "camera_model": return [fw.value.map { "-Model=\($0)" } ?? "-Model="]
        case "lens": return [fw.value.map { "-LensModel=\($0)" } ?? "-LensModel="]
        default: return []
        }
    }

    /// Write metadata for a single photo. Throws with ExifTool's message on failure.
    public static func write(_ exiftool: ExifToolProcess, _ write: PhotoWrite) throws {
        if write.fields.isEmpty { return }
        let tagArgs = buildExifToolArgs(write)
        if tagArgs.isEmpty { return }
        switch writeTarget(for: write.filePath) {
        case .inline(let path): try writeInline(exiftool, path: path, tagArgs: tagArgs)
        case .sidecar(let sidecar): try writeSidecar(exiftool, rawPath: write.filePath, sidecarPath: sidecar, tagArgs: tagArgs)
        }
    }

    static func writeInline(_ exiftool: ExifToolProcess, path: URL, tagArgs: [String]) throws {
        let stem = path.deletingPathExtension().lastPathComponent.isEmpty ? "photo" : path.deletingPathExtension().lastPathComponent
        let ext = path.pathExtension.isEmpty ? "jpg" : path.pathExtension
        let temp = path.deletingLastPathComponent().appendingPathComponent("\(stem)_pmtmp.\(ext)")

        // -m: treat minor errors (e.g. "Maker notes could not be parsed" on scanner
        // TIFFs) as warnings rather than aborting the write.
        var args = ["-m"]
        args += tagArgs
        args += ["-o", temp.path, path.path]

        let output: String
        do {
            output = try exiftool.runCommand(args)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        let exists = FileManager.default.fileExists(atPath: temp.path)
        if output.lowercased().contains("error") && !exists {
            try? FileManager.default.removeItem(at: temp)
            throw ExifToolError(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if !exists {
            throw ExifToolError("ExifTool did not create output file: \(temp.path)")
        }
        do {
            _ = try FileManager.default.replaceItemAt(path, withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw ExifToolError("rename failed: \(error.localizedDescription)")
        }
    }

    static func writeSidecar(_ exiftool: ExifToolProcess, rawPath: URL, sidecarPath: URL, tagArgs: [String]) throws {
        let stem = sidecarPath.deletingPathExtension().lastPathComponent.isEmpty ? "sidecar" : sidecarPath.deletingPathExtension().lastPathComponent
        let temp = sidecarPath.deletingLastPathComponent().appendingPathComponent("\(stem)_pmtmp.xmp")
        try? FileManager.default.removeItem(at: temp)

        // When a sidecar exists, use it as the source so all existing XMP tags are
        // preserved. When there is no sidecar yet, seed from the RAW file's embedded
        // metadata.
        let source = FileManager.default.fileExists(atPath: sidecarPath.path) ? sidecarPath : rawPath
        var args = tagArgs
        args += ["-o", temp.path, source.path]

        let result = try exiftool.runCommand(args)
        if result.lowercased().contains("error") {
            try? FileManager.default.removeItem(at: temp)
            throw ExifToolError(result.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard FileManager.default.fileExists(atPath: temp.path) else {
            throw ExifToolError("ExifTool did not create sidecar at \(temp.path)")
        }
        do {
            if FileManager.default.fileExists(atPath: sidecarPath.path) {
                _ = try FileManager.default.replaceItemAt(sidecarPath, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: sidecarPath)
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw ExifToolError("rename sidecar failed: \(error.localizedDescription)")
        }
    }
}
