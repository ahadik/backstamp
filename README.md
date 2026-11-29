# Backstamp

A native macOS app for bulk-editing photo metadata. Designed for film photographers and mirrorless camera users whose photos lack GPS, have wrong timestamps, or have no metadata at all. A native Swift and SwiftUI app.

![Backstamp](./media/backstamp.png)

Film is regaining popularity but the tooling to digitize and manage film photos is out-dated and incomplete. One key pain point is setting common metadata for scanned photos like capture date and time, location, or camera details.

Today, if you just dump newly scanned film photos into Apple Photos or Lightroom, they'll end up lost in your timeline, with no cpature date or other metadata to organize them. Your only solution is to enter it all manually.

Entering these data today is tedious at best. Backstamp makes this dramatically easier for your film photos, or digital photos that lack important data (like location!) with a simple drag and drop interface and other UX optimizations.

## Features
### Broad File Support
Backstamp supports most common image file formats. Review the Specifications section for details. It automatically handles sidecar files for RAW images when necessary as well as metadata encoded directly in the image file.

![Import files](./media/import.gif)

### Comprehensive Metadata Support
Backstamp gives you tools to easily manage important metadata fields:

- Capture Date and Time
- Timezone
- Camera details (body, lens, and optionally film)
- Location

### Drag and Drop Interface
The core of Backstamp's interface is the drag-and-drop Photo Grid. Images get separated by day in Date Blocks as you set date information. They are always displayed chronologically from top to bottom. To support managing photos across timezones, you can set a Working Timezone to define cut-off times for creating Date Blocks.

![Set the timezone](./media/timezone.gif)

Select one or more photos using traditional multi-select affordances and then make bulk changes as you need.

For fast metadata setting, Backstamp offers a few drag-and-drop features.

#### Drop to Inherit
You can drag selected photos and drop them on top of another to inherit that photo's metadata values like date, time, and location. This is convenient when sorting through photos that are jumbled together upon import.

![Drop photos to inherit values](./media/drag-and-drop.gif)

#### Tweening
For more complex tagging, you can drag images between images to tween their values. For example, dropping an image between two images set at 7PM and 9PM will set the dropped image's time to 8PM. It will also tween GPS values.

![Drop photos to inherit values](./media/tweening.gif)

### Inspector-Based Metadata Management
Use the Inspector to set metadata information. You can adjust one or more photos at a time through multi-select. For example, select all your photos to define the Camera body for them all. Or select a few to set the same date. Then, work individually through photos to set Capture Time, or use drag and drop inheritance or tweening to work faster.

#### Timezone Support
Set your photos' timezone to ensure the capture time is set accurately amongst your digital photos. You can auto-set timezones based on location as well.

#### Camera Details
Tag your photos with the camera make and model as well as lens information using the pre-populated list of common devices. If you have something more obscure, add custom tags as well.

Optionally, set the film stock used for film photos.

#### Simple Location Tagging
Tag your photos' location using simple location search and geo-coding. Make quick adjustments as needed and view where all your photos were taken on the main map.

![Drop photos to inherit values](./media/inspector.gif)

##### GPX Support
Import GPX files to view the recorded route on the main map and auto-tag photo locations based on their set capture time.

![Drop photos to inherit values](./media/gpx.gif)

### Robust File Management
Write your changes to disk only when you're ready, and rollback changes if you've made a mistake. The industry standard `ExifTool` is used under the hood to ensure your photos aren't corrupted and metadata is written appropriately.

![Drop photos to inherit values](./media/files.gif)

## FAQs
1. **Can I just install this like a regular app?** Yes on Apple Silicon Macs you can download the DMG from the [Releases page](/releases) and install it just like any other Mac app. Following the instructions in the Install section for details.

2. **Do I need to configure anything to use this?** No. The native app needs no accounts or API keys: maps, location search and route thumbnails use Apple's MapKit, and timezone lookup is offline.

3. **Does this work with Lightroom and other photo management software?** Yes. However you will need to ensure that your photo management software writes metadata to the image files or sidecars instead of internal application databases. See the Lightroom workflow section below for details.

4. **Does this cost money?** No. The app is free and has no paid dependencies.

## Specifications

### Supported file formats

**Photos** — JPEG (`.jpg`, `.jpeg`), TIFF (`.tif`, `.tiff`), HEIC (`.heic`), and the following RAW formats: Adobe DNG (`.dng`), Canon (`.cr3`, `.cr2`), Nikon (`.nef`), Sony (`.arw`), Fujifilm (`.raf`), Olympus (`.orf`), Panasonic (`.rw2`), Pentax (`.pef`).

For JPEG, TIFF, and HEIC, metadata is written inline via an atomic temp-file + rename. For RAW formats, metadata is written to a companion `.xmp` sidecar file next to the original — the RAW itself is never modified. Existing XMP sidecars are detected on import and preserved on write.

**GPX** — Track logs in the GPX 1.0 / 1.1 format (`.gpx`) for auto-tagging photos with location and timezone from GPS track points. Multiple GPX files can be loaded per session as long as their timestamp ranges do not overlap.

### Operating system support

**Prebuilt DMG** — Apple Silicon (M-series) Macs only. Build it yourself for Intel Macs.

**Build from source** — macOS 15 or later. The app is built on SwiftUI, AppKit and MapKit and ships ExifTool for the system Perl at `/usr/bin/perl`. Windows and Linux are not supported.

## Install

Download the latest DMG from the [Releases page](../../releases). Apple Silicon (M-series) Macs only.

Because the build is not yet signed by Apple, the first launch will be blocked by Gatekeeper with a message like *"backstamp can't be opened because Apple cannot check it for malicious software."* To open it:

1. In Finder, right-click (or Control-click) the app in `/Applications`.
2. Choose **Open**, then **Open** again in the confirmation dialog.

You only need to do this once per installed version.

## Usage
### Photo Management Workflows
Most users likely use something like Adobe Lightroom to manage their photos.

If you use Backstamp after saving scanned images to disk and before importing to your photo management software, there's no special processes needed. Just import from Finder and save your changes to disk. Them import to Lightroom or other applications.

If you already have photos imported to a photo management app, you'll need to follow some workflows. Most importantly, you want to ensure that you have Finder access to the source images, and that you can write the photo metadata to disk. In Lighroom, you can do this easily by selecting photos and choosing Metadata > Save Metadata to Files.

![Lightroom Metadata Management](./media/lightroom-metadata.png)

This writes all existing metadata as well as Lightroom edits to disk, either to the file itself or to the appropriate sidecar files.

After saving metadata to files, you can import the photos directly from Finder.

Once you've made your changes in Backstamp, Apply your changes, and then select your photos and right-click to select Metadata > Read Metadata from Files.

**IMPORTANT!** If you make edits to Lighroom photos you MUST save metadata to files, even if you have done it before. Otherwise, if you read metadata from files that don't include your lighroom edits, all of your edits will be overwritten.

## Building Yourself

### Prerequisites

- macOS 15 or later with Xcode 26 or later (or the matching Command Line Tools: `xcode-select --install`). The app is built and tested with the Swift 6.4 toolchain.
- ExifTool — see **ExifTool setup** below.

There are no package managers or third-party Swift packages involved. The only dependency outside the Apple SDKs is the vendored ZoneDetect C library, which is compiled as part of the package.

### ExifTool setup

ExifTool must be present in `Resources/exiftool/` before the app bundle can be built. It is not committed to the repository (only its `exiftool.config` is).

1. Download and run the **macOS Package** installer from [exiftool.org](https://exiftool.org). This installs the ExifTool script to `/usr/local/bin/exiftool` and its companion library to `/usr/local/bin/lib/`.

2. Copy both into the resources directory:

```sh
cp /usr/local/bin/exiftool Resources/exiftool/exiftool
chmod +x Resources/exiftool/exiftool
cp -r /usr/local/bin/lib Resources/exiftool/lib
```

3. Verify:

```sh
Resources/exiftool/exiftool -ver
# should print: 13.57 (or current version)
```

ExifTool is a Perl script. It requires system Perl (`/usr/bin/perl`), which ships with all currently supported macOS versions. When running from the source tree without the bundled copy, the app falls back to `/opt/homebrew/bin/exiftool` and `/usr/local/bin/exiftool`; the bundled copy is required for an app bundle.

### Development

```sh
swift build            # compile
swift run Backstamp    # run from the source tree
swift test             # unit + integration tests
```

Or open `Package.swift` in Xcode and run the `Backstamp` scheme. The integration tests run the real ExifTool against copies of the files in `test-fixtures/` and are skipped when ExifTool or the fixtures are missing.

Environment variables useful during development:

| Variable | Effect |
|---|---|
| `BACKSTAMP_APP_DATA=/path` | Use an alternate data directory instead of `~/Library/Application Support/com.alexhadik.backstamp` |
| `BACKSTAMP_RESOURCES=/path` | Extra directory to look for `exiftool` in |
| `BACKSTAMP_SNAPSHOT=/path/shot.png` | On `SIGUSR1`, bring the window forward and write a PNG rendering of it to that path |
| `BACKSTAMP_VIEWDUMP=1` | With the snapshot, also print the AppKit view tree (frames, scroll insets) to stderr |
| `BACKSTAMP_MAPDEBUG=1` | Log map annotation state and key handling to stderr |

### Build

```sh
scripts/build-app.sh            # release build → build/Backstamp.app
scripts/build-app.sh --debug    # debug build
```

The script compiles the package, then assembles `build/Backstamp.app` from the binary, `Resources/Info.plist`, the app icon, the timezone database bundle and ExifTool (script, `lib/` and `exiftool.config`), and ad-hoc signs it so it launches locally.

To change the app icon, replace `icon/icon-src.png` and run `scripts/refresh-icon.sh`, which regenerates `Resources/AppIcon.icns` (pass `--clear-cache` to flush the Dock's icon cache as well).

### Code Signing & Notarization

Releases shipped to end users should be signed with a Developer ID Application certificate and notarized by Apple. Without notarization, downloaded builds trigger a Gatekeeper warning on first launch.

#### One-time setup

**1. Enroll in the Apple Developer Program**

Enroll at [developer.apple.com/programs/enroll](https://developer.apple.com/programs/enroll/) ($99/yr). Note your **Team ID** from [developer.apple.com/account](https://developer.apple.com/account) → Membership.

**2. Create a Developer ID Application certificate**

In Xcode → **Settings → Accounts**, sign in with your Apple ID. Select your team → **Manage Certificates… → + → Developer ID Application**. The certificate and private key install into your login Keychain.

Verify:

```sh
security find-identity -v -p codesigning
# Should list: "Developer ID Application: Your Name (TEAMID)"
```

**3. Create an app-specific password for notarization**

At [account.apple.com](https://account.apple.com) → **Sign-In and Security → App-Specific Passwords → Generate**, label it `backstamp-notarytool`. Copy the password — it cannot be retrieved later.

**4. Set signing environment variables**

Create a gitignored `.env.release` at the repo root and `source` it before building:

```sh
export APPLE_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)"
export APPLE_ID="you@example.com"
export APPLE_PASSWORD="xxxx-xxxx-xxxx-xxxx"   # app-specific password from step 3
export APPLE_TEAM_ID="TEAMID"
```

When all four are set, `scripts/release-build.sh` signs the app with the hardened runtime and a secure timestamp, notarizes and staples the `.app`, wraps it in a DMG, then notarizes and staples the DMG too.

#### Per-release build

```sh
source .env.release
scripts/release-build.sh
```

Build time increases by 2–8 minutes for the two notary round-trips.

#### Verifying the signed build

```sh
# Signature is valid
codesign --verify --deep --strict --verbose=2 build/Backstamp.app

# Notarization ticket is stapled to the DMG
stapler validate build/backstamp_<version>_aarch64.dmg

# Gatekeeper accepts it
spctl --assess --type execute --verbose=4 build/Backstamp.app
# Expect: "accepted, source=Notarized Developer ID"
```

To simulate the end-user download experience (locally-built DMGs have no `com.apple.quarantine` attribute, so they always open without warning):

```sh
xattr -w com.apple.quarantine "0083;$(date +%s);Safari;" build/backstamp_<version>_aarch64.dmg
```

Mount the DMG and open the app. No Gatekeeper warning = success.

#### Common issues

- **"Errors uploading to the Apple notary service"** — `APPLE_ID` / `APPLE_PASSWORD` mismatch, or your real Apple ID password was used instead of the app-specific one.
- **"The signature does not include a secure timestamp"** — `codesign` needs network access to Apple's timestamp server.
- **Hardened-runtime rejection involving the bundled `exiftool`** — the script is run by `/usr/bin/perl`, not loaded as a library, so this should not occur; if it does, check that `Resources/exiftool/exiftool` is a plain file and not a symlink.

### Releasing

See [RELEASING.md](RELEASING.md) for the version-bump → build → smoke-test → publish flow. Releases are produced locally and uploaded to GitHub Releases via `gh`.

### Project structure

```
backstamp/
├── Package.swift                    # SwiftPM manifest: ZoneDetect, BackstampCore, Backstamp, tests
├── Sources/
│   ├── ZoneDetect/                  # Vendored C library: offline lat/lng → IANA timezone (BSD-2)
│   ├── BackstampCore/               # Everything that is not a view
│   │   ├── Models/                  # Metadata, Photo, GpxFile, CorpusEntry, PhotoFilters
│   │   ├── Logic/                   # DateTimeKit (DST rules), Selectors, GpxMatching, TrackScrub,
│   │   │                            # Inheritance (drop rules), ApplyPayload, Timezones, Palette
│   │   ├── Backend/                 # SQLite session store + migrations, ExifTool driver,
│   │   │                            # thumbnails (ImageIO), GPX parser, metadata read/write,
│   │   │                            # import/apply/refresh pipelines
│   │   └── Resources/               # timezone21.bin (ZoneDetect database)
│   └── Backstamp/                   # The app
│       ├── App/                     # BackstampApp (scenes, menus), AppModel (orchestration)
│       ├── State/                   # SessionStore, UIStore, CorpusStore, error reporting
│       └── Views/                   # Window toolbar, grid, inspector, map, dialogs, preview
├── Tests/BackstampCoreTests/        # Unit tests + ExifTool integration tests
├── Resources/
│   ├── Info.plist                   # Bundle metadata and version
│   ├── AppIcon.icns                 # Generated by scripts/refresh-icon.sh from icon/icon-src.png
│   └── exiftool/                    # ExifTool script + lib/ (not committed — see setup) + exiftool.config
├── scripts/
│   ├── build-app.sh                 # Assembles build/Backstamp.app
│   ├── refresh-icon.sh              # Regenerates the .icns
│   ├── release-pre-build.sh         # Version bump, payload check, release notes stub, build + tests
│   ├── release-build.sh             # Signed + notarized .app and DMG
│   ├── release-publish.sh           # Tag + GitHub release
│   └── release-downloads.sh         # Download counts from GitHub
├── test-fixtures/                   # Sample RAW/TIFF/XMP/GPX files used by the integration tests
├── product-specs/                   # PRD, architecture notes and the phased implementation plans
└── release-notes/                   # One markdown file per released version
```

## Architecture

See [`product-specs/technical-architecture.md`](product-specs/technical-architecture.md) for the full technical design. Key decisions:

- **Swift + SwiftUI + AppKit** — a native macOS app with standard controls, a split window toolbar, a standard inspector column, sheets, alerts and context menus
- **ExifTool** (bundled) — the only tool with full coverage of all target RAW formats and EXIF/XMP/IPTC standards; runs in `-stay_open` mode for low-latency reads; writes via inline temp-file-rename (JPEG/HEIC/TIFF) or XMP sidecar (RAW)
- **SQLite** (the system library) — session persistence, rollback history, corpus storage, settings; the schema and migrations are unchanged since 1.x, so existing sessions open as is
- **ZoneDetect** (vendored) — offline timezone-from-coordinates lookup
- **MapKit** — map rendering, photo clustering, GPX route overlays, route thumbnails, and location search; no API keys or accounts
- **ImageIO** — thumbnail generation
- `@Observable` stores and plain Swift logic types; no third-party Swift packages

## Backstamp Backstory
### Product requirements

See [`product-specs/prd.md`](product-specs/prd.md).

### Design

Colour tokens and the light/dark mock-ups live in [`product-specs/`](product-specs/) (`colors.md`, `mockup.png`, `mockup-dark-mode.png`).
