// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Backstamp",
    platforms: [.macOS(.v15)],
    targets: [
        // Offline lat/lng → IANA timezone lookup (BSD-2, vendored).
        .target(
            name: "ZoneDetect",
            path: "Sources/ZoneDetect",
            publicHeadersPath: "include",
            cSettings: [.define("ZD_EXPORT", to: "")]
        ),
        // Everything that is not a view: models, date/time rules, grid and
        // inheritance logic, SQLite session store, ExifTool driver, thumbnails.
        .target(
            name: "BackstampCore",
            dependencies: ["ZoneDetect"],
            path: "Sources/BackstampCore",
            resources: [.copy("Resources/timezone21.bin")]
        ),
        .executableTarget(
            name: "Backstamp",
            dependencies: ["BackstampCore"],
            path: "Sources/Backstamp"
        ),
        .testTarget(
            name: "BackstampCoreTests",
            dependencies: ["BackstampCore"],
            path: "Tests/BackstampCoreTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
