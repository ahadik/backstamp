import AppKit
import UniformTypeIdentifiers
import BackstampCore

/// Standard macOS open panels for the import buttons.
@MainActor
enum FilePickers {
    static func contentTypes(for extensions: [String]) -> [UTType] {
        extensions.compactMap { UTType(filenameExtension: $0) }
    }

    /// Photos, XMP sidecars and GPX tracks; multiple selection.
    static func pickImportFiles() -> [String] {
        let panel = NSOpenPanel()
        panel.title = "Import Photos"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = contentTypes(for: supportedPhotoExtensions + ["xmp", "gpx"])
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map(\.path)
    }

    /// Folders only; multiple selection.
    static func pickImportFolders() -> [String] {
        let panel = NSOpenPanel()
        panel.title = "Import Folder"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map(\.path)
    }
}
