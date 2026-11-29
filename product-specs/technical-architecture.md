# Technical Architecture

## 0. Platform Support

**Target platform:** macOS only.

**Minimum macOS version:** macOS 15 (Sequoia). The app follows the macOS 26 design language (liquid glass toolbars, SF Pro, standard system controls) and is developed and tested on macOS 26/27.

**Architecture:** Apple Silicon (arm64) is the primary target and the only architecture the prebuilt DMG ships. Intel (x86_64) builds work from source; ExifTool's library files are pure Perl and architecture-neutral.

**System Perl dependency:** ExifTool is a Perl script that requires `/usr/bin/perl`. System Perl ships with every currently supported macOS version. Apple deprecated it in macOS 12.3 with a warning that it may be removed in a future release, but has not removed it. This is a known risk with no fixed mitigation timeline. A future hardening option is to use `pp` (PAR::Packer) to compile ExifTool, its library and a minimal Perl runtime into a single self-contained Mach-O binary.

---

## 1. Platform & Framework

**Swift 6 + SwiftUI + AppKit**, built with Swift Package Manager (`Package.swift`, tools version 6.0, Swift 5 language mode). No Xcode project is checked in; `swift build`, `swift run` and `swift test` drive everything, and `scripts/build-app.sh` assembles `Backstamp.app`.

Why native rather than a web view:

- Standard macOS controls for free: push buttons, pop-up menus, checkboxes, date pickers, popovers, sheets, alerts, context menus, the unified window toolbar and the inspector column all come from the system and track the OS design language automatically.
- **MapKit** replaces a third-party map SDK for the map panel, the inspector mini-map, GPX route overlays, route thumbnails (`MKMapSnapshotter`) and location search (`MKLocalSearchCompleter` / `MKLocalSearch`), so the app needs no API keys or accounts.
- **ImageIO** decodes JPEG, TIFF, HEIC and the embedded previews of every supported RAW format for thumbnails.
- One process, one language: the UI, the metadata pipeline and the database live in the same address space, with background work on Swift tasks instead of an IPC boundary.

### Single-instance enforcement

The app is a single `Window` scene; `NSApplication` prevents a second instance of the same bundle from launching, and the session database is opened once per process.

---

## 2. Codebase Architecture

```
Package.swift
Sources/
├── ZoneDetect/            # Vendored C library: offline lat/lng → IANA timezone (BSD-2)
├── BackstampCore/         # Everything that is not a view (library target, fully testable)
│   ├── Models/            # Metadata, MetadataField, FieldValue, MetadataPatch, Photo, TrackPoint,
│   │                      # GpxFile, CorpusEntry, CorpusState, PhotoFilters
│   ├── Logic/             # DateTimeKit (DST-correct offsets, DST gap/overlap rules), Timezones,
│   │                      # Selectors (day grouping, filtering, derived inspector values),
│   │                      # GpxMatching, TrackScrub, Inheritance (drop rules + tweening),
│   │                      # ApplyPayload, Palette
│   ├── Backend/           # Backend (facade), Database + Schema (SQLite, migrations), ExifTool
│   │                      # driver, Thumbnails (ImageIO), GpxParser, TimezoneLookup (ZoneDetect),
│   │                      # MetadataParsing, WriteMetadata, import/apply/refresh pipelines
│   └── Resources/         # timezone21.bin (ZoneDetect database, loaded via Bundle.module)
└── Backstamp/             # The app (executable target)
    ├── App/               # BackstampApp (window scene, menus, snapshot/debug hooks), AppModel
    ├── State/             # SessionStore, UIStore, CorpusStore (@Observable), ErrorReporter, DevLog
    └── Views/             # WindowToolbarView, PhotoManager (grid, tiles, drag), Inspector
                           # (date/time, camera, location sections, combo boxes), Map (MKMapView
                           # wrapper, clustering, snapshots), Dialogs (confirm, progress, drop
                           # settings, preview), Theme
Tests/BackstampCoreTests/  # XCTest: logic unit tests + ExifTool integration tests on fixture copies
```

### State model

Three `@Observable` stores are owned by `AppModel` and injected into the view tree through the environment:

- **`SessionStore`** — the photos, their original/current/pending metadata, selection, the metadata edit history (for Undo Last Edit), GPX files and the rollback flag. Every mutation goes through a method that also persists to SQLite through `Backend`, so the in-memory state and `session.db` never diverge.
- **`UIStore`** — working timezone, grid columns, map panel height, photo filters, the measured grid width and toolbar height. The persisted keys round-trip through the `settings` table.
- **`CorpusStore`** — the camera make/model, lens and film option lists with recent-use ordering.

`AppModel` orchestrates the long-running jobs (import, apply, refresh, rollback, GPX import, drop resolution), owns the dialog/sheet state, routes keyboard shortcuts, and is the only object that talks to `Backend` directly. Views read the stores and call `AppModel` methods.

### Concurrency

`Backend` is a plain class guarded by a serial dispatch queue: SQLite and the single ExifTool process are never used from two threads at once. Jobs run on detached tasks and report progress through `@Sendable` callbacks that hop back to the main actor to update the stores. Each cancellable job (import, apply, refresh) has its own atomic cancel flag.

### Drag-and-drop

Tile drags are tracked by `DragController` from mouse events in the grid's own coordinate space (tile frames are reported through `onGeometryChange`), so the ghost image, drop zones (onto a tile, or into the gap before/after it) and auto-scroll are all under the app's control. Dropping onto a tile opens the Drop Settings sheet (inherit date, time, timezone, location, camera); dropping into a gap tweens time and GPS between the neighbours per the rules in `Inheritance`.

### Timezone utilities

`DateTimeKit` converts wall-clock date/time + IANA zone to UTC offsets using `Foundation.TimeZone`, with explicit rules for DST gaps (shift forward) and overlaps (take the first occurrence) that are independent of the current date. The curated working-timezone list and the full IANA list live in `Timezones`. Coordinates resolve to a zone offline through `TimezoneLookup` (ZoneDetect).

---

## 2a. Design System

`Theme` holds the design tokens: dynamic `NSColor`s that resolve per appearance (background, surface, border, text, accent, danger, warning), the 4pt spacing scale, corner radii and the type ramp (11/12/13/14pt system font). Everything else is a standard control, so light/dark mode, accessibility sizes and the OS design language come from the system.

The window toolbar is split per column like Apple Photos: the segment above the grid belongs to the grid (title with the photo count, import/remove/refresh, filters, working timezone, grid size) and the segment above the inspector belongs to the inspector (Undo ▾, Clear Session, Apply). The system toolbar material is hidden so each segment shows its own pane's colour, and the grid scrolls under a blurred strip of its own background.

---

## 3. Metadata I/O

### ExifTool (bundled)

**ExifTool** is the only library that reliably handles all of the PRD's target file formats (CR3, NEF, ARW, RAF, etc.) and all three metadata standards (EXIF, XMP, IPTC). No native alternative comes close in format coverage.

ExifTool is a Perl script distributed with a companion Perl library. The official macOS `.pkg` installer places the script at `/usr/local/bin/exiftool` and its library tree (`Image/` and `File/` subdirectories) at `/usr/local/bin/lib/`. The script's own `BEGIN` block adds `lib/` relative to its own location to `@INC`, so script and library just need to be siblings.

Both live in `Resources/exiftool/` in the repository (gitignored; see the README's ExifTool setup) together with `exiftool.config`, which defines the custom XMP tag used for film stock. `scripts/build-app.sh` copies all three into `Backstamp.app/Contents/Resources`. At runtime `ExifToolProcess.locateBinary` looks in the app bundle, then `BACKSTAMP_RESOURCES`, then the repository folder (for `swift run`), then the Homebrew and `/usr/local/bin` installs. The only remaining runtime dependency is system Perl at `/usr/bin/perl` — see §0.

**Runtime state:** `Backend` owns one `ExifToolProcess`, started at launch in `-stay_open` batch mode, so reads and writes avoid the ~200ms per-invocation startup cost. Commands are written to its stdin, terminated with `-execute`, and the JSON output is parsed per file.

**Reading metadata on import:** one `-json` query (with `-coordFormat %.6f`) per file covering `DateTimeOriginal`, `OffsetTimeOriginal`, GPS, `Make`/`Model`/`LensModel`, the XMP equivalents and the film-stock tag. `MetadataParsing` applies the XMP-over-EXIF preferences and splits the film string into vendor and type.

**Writing metadata on Apply** (`WriteMetadata`):

- Inline formats (JPEG, TIFF, HEIC): written to `<name>_pmtmp.<ext>` in the same directory, then renamed over the original (POSIX rename is atomic on one filesystem). On failure the temp file is deleted and the error is reported for that file.
- RAW formats: written to the `.xmp` sidecar next to the original, creating it if needed. The RAW file itself is never modified.

### Thumbnail generation

Two thumbnail sizes are generated per photo at import time by `Thumbnails` and stored in the app data thumbnails directory keyed by the SHA-256 of the absolute file path:

- **Small** (400px longest edge) — grid display at typical tile sizes.
- **Large** (2560px longest edge) — swapped in when a tile renders wider than 400px, and used by the preview overlay.

Both are JPEG at 85% quality. ImageIO (`CGImageSource`) decodes JPEG, TIFF and HEIC directly and extracts the largest embedded preview from RAW files, so no full RAW decode is required. If both sizes already exist on disk when a path is imported again, generation is skipped. Thumbnails survive app restarts and are discarded when the session is cleared.

### Import pipeline

Import is asynchronous. `Backend.importPhotos` processes the paths on a background task and streams events back to the main actor:

```
AppModel                               Backend (background task)
   │── importPhotos(paths, sidecars) ──►│
   │◄── .start(total) ──────────────────│
   │                                    │  for each file:
   │◄── .progress(done, total,          │    skip duplicates (file_path UNIQUE)
   │      photo | nil, error | nil) ────│    generate thumbnails (ImageIO)
   │                                    │    read metadata (ExifTool -json)
   │                                    │    insert into SQLite
   │◄── .complete(imported, skipped,    │
   │      cancelled, errors) ───────────│
```

Photos appear in the grid progressively as `.progress` events arrive. A file that fails emits an event with `error` set and no photo; it is listed in the import sheet and skipped. The sheet closes automatically on completion unless there are errors to review. Folder imports walk the directory for supported extensions; XMP sidecars found next to RAW files are attached on import.

### GPX route thumbnail

GPX tiles in the grid show a miniature of the route, rendered locally with `MKMapSnapshotter` (`MapSnapshots.routeImage`): the track is drawn as a polyline over a snapshot fitted to its bounding box, in the current appearance, and saved to the thumbnails directory like a photo thumbnail. The same renderer produces the preview in the GPX import confirmation. No network service is involved beyond MapKit's own tile loading.

---

## 4. File Handling

### Directory layout (macOS app data)

```
~/Library/Application Support/com.alexhadik.backstamp/
├── session.db              # SQLite — session state, history, corpus, settings
└── thumbnails/
    ├── <sha256-of-path>_small.jpg
    ├── <sha256-of-path>_large.jpg
    └── gpx_<id>.jpg
```

`BACKSTAMP_APP_DATA` overrides the directory (used for development against a scratch copy).

### What is never touched on the user's disk (without explicit Apply)

- Original photo files
- XMP sidecar files

The only files the app modifies are those explicitly targeted during an Apply operation. Thumbnails and session state are written only to the app data directory.

### Apply pipeline and mid-apply cancellation

Apply locks the UI behind a progress sheet while `Backend.applyChanges` runs on a background task. Before writing any file, the pre-apply state of every field about to change is committed to `apply_history` — recorded from the file on disk, not from the session, so Roll Back restores what was actually there. Then files are written one at a time:

```
AppModel                               Backend
   │── applyChanges(payload) ──────────►│  1. write apply_ops + apply_history
   │◄── .progress(done, total, path,    │  2. for each file: write metadata (ExifTool)
   │      success) ─────────────────────│
   │── cancelApply() ──────────────────►│  (if the user cancels)
   │◄── .undoProgress(...) ─────────────│     re-apply value_before to files already written
   │◄── .cancelled ─────────────────────│     delete the partial apply_ops row
   │◄── .complete(failedFiles) ─────────│  (otherwise)
```

The undo pass cannot itself be cancelled. Files that fail to write are reported in the sheet and keep their pending state.

### Rollback storage

`apply_history` is the authoritative source for Roll Back; the app does not rely on ExifTool's `_original` backup files. Rolling back re-applies each `value_before` (for RAW files, to the sidecar; for inline formats, to the file), restores the session values, and removes the `apply_ops` row. Only the most recent Apply can be rolled back.

### File missing detection

On session load the backend checks the existence of every path in the `photos` table in one pass and marks missing files with `fileStatus: missing`. There is no continuous file watching; a file that disappears later is detected on the next launch, by **Refresh from Disk**, or when Apply skips it with an error.

---

## 5. Session Persistence

**SQLite** (the system `libsqlite3`, through a thin `Database` wrapper) holds all session state in a single `session.db`, written incrementally as the user works. The schema and migrations are unchanged since 1.x, so databases from earlier releases open as is.

### Schema

```sql
-- Photos imported into the current session
CREATE TABLE photos (
  id          TEXT PRIMARY KEY,
  file_path   TEXT NOT NULL UNIQUE,
  file_hash   TEXT,              -- SHA-256 of file at import time
  added_at    INTEGER NOT NULL,
  nodateorder INTEGER,           -- display order within the No Date block
  sort_order  INTEGER DEFAULT 0  -- explicit user-controlled ordering (set by reorder_photos)
);

-- Metadata snapshot at import time (source of truth for Reset)
CREATE TABLE metadata_original (
  photo_id TEXT NOT NULL,
  field    TEXT NOT NULL,
  value    TEXT,
  PRIMARY KEY (photo_id, field),
  FOREIGN KEY (photo_id) REFERENCES photos(id)
);

-- Current in-session metadata state
-- is_pending=1: change queued but not yet written to disk
CREATE TABLE metadata_current (
  photo_id   TEXT NOT NULL,
  field      TEXT NOT NULL,
  value      TEXT,
  is_pending INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (photo_id, field),
  FOREIGN KEY (photo_id) REFERENCES photos(id)
);

-- One row per Apply operation
CREATE TABLE apply_ops (
  id          TEXT PRIMARY KEY,    -- UUID
  applied_at  INTEGER NOT NULL,
  file_count  INTEGER NOT NULL
);

-- Per-field, per-file before/after record for each Apply
CREATE TABLE apply_history (
  apply_id     TEXT NOT NULL,
  photo_id     TEXT NOT NULL,
  field        TEXT NOT NULL,
  value_before TEXT,
  value_after  TEXT,
  FOREIGN KEY (apply_id) REFERENCES apply_ops(id)
);

-- GPX files added to the session
CREATE TABLE gpx_files (
  id             TEXT PRIMARY KEY,
  file_path      TEXT NOT NULL,
  added_at       INTEGER NOT NULL,
  track_points   TEXT,            -- JSON-serialized TrackPoint[] (lat, lng, timestamp_utc)
  thumbnail_path TEXT             -- absolute path to the PNG route thumbnail
);

-- Camera/lens/film corpus (persists across session clears)
-- Each category is a distinct corpus; entries are not shared across categories.
-- Make and Model are stored separately. Model entries are associated with a Make
-- at creation time via the 'vendor' column (vendor = make value for camera_model rows).
-- Film types are associated with a film vendor similarly (vendor = film vendor value).
-- The Model dropdown in the UI filters to only show models whose vendor matches the
-- currently selected Make; selecting a different Make clears the Model selection.
CREATE TABLE corpus (
  category    TEXT NOT NULL,   -- 'camera_make' | 'camera_model' | 'lens' | 'film_vendor' | 'film_type'
  value       TEXT NOT NULL,   -- e.g. "Canon", "EOS R5", "Canon RF 50mm f/1.8", "Kodak", "Portra 400"
  vendor      TEXT,            -- non-NULL for 'camera_model' (= the make) and 'film_type' (= the film vendor)
  is_builtin  INTEGER NOT NULL DEFAULT 0,
  last_used   INTEGER,         -- epoch ms, for "recently used" sorting
  use_count   INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (category, value)
);

-- Per-photo keyword tags (reserved for future use)
CREATE TABLE photo_keywords (
  photo_id TEXT NOT NULL,
  keyword  TEXT NOT NULL,
  PRIMARY KEY (photo_id, keyword),
  FOREIGN KEY (photo_id) REFERENCES photos(id)
);

-- Persistent app settings (survive session clears)
CREATE TABLE settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
  -- keys: ui.workingTimezone, ui.gridColumns, ui.mapPanelHeight
);
```

**Session clear** drops and recreates all tables except `corpus` and `settings`. The corpus and settings are intentionally decoupled so they survive clears.

### Schema migrations

`Schema` ships a sequential migration system. On startup it reads `PRAGMA user_version`, then applies any pending migrations up to the latest version:

| Version | Change |
|---|---|
| v1 | Add `sort_order` column to `photos` |
| v2 | Create `settings` table |
| v3 | Add `vendor` column to `corpus`; migrate legacy `"film"` rows into `film_vendor` + `film_type` pairs |
| v4 | Seed film corpus (Kodak, Fujifilm, Ilford, Cinestill) |
| v5 | Add `track_points` and `thumbnail_path` columns to `gpx_files` |
| v6 | Seed camera make/model corpus (Canon, Nikon, Sony, Fujifilm, Leica, Olympus/OM System, Hasselblad) |
| v7 | Split legacy `camera_body` corpus rows (`"Make Model"` strings) into separate `camera_make` + `camera_model` entries using a known-makes priority list |

---

## 6. Camera / Lens / Film Corpus

Stored in the `corpus` SQLite table (see §5). The built-in options in `CorpusSeed` are seeded into the database by the migrations.

### Bundled defaults

All three corpuses share the same SQLite table and `CorpusEntry` runtime type. They are distinguished by the `category` column and are never mixed — the UI enforces that only camera body entries appear in the camera body dropdown, etc.

When a user creates a new entry, the UI presents structured input fields specific to that category:
- **Camera body**: Manufacturer + Model → combined display string `"Canon EOS R5"`
- **Lens**: Manufacturer + Focal Length → combined display string `"Canon RF 50mm f/1.8"`
- **Film**: Two-level selection — Vendor (e.g. `"Kodak"`) then Type (e.g. `"Portra 400"`). Vendor and Type are stored separately as `film_vendor` and `film_type` corpus entries. The display string `"Kodak Portra 400"` is derived at render time. New film entries are created by selecting or creating a Vendor, then adding a Type under it.

This structured entry form prevents free-form strings and keeps the corpus clean.

**Camera bodies** — major mirrorless and film camera brands/models covering the likely user base: Canon (EOS R-series, older film bodies), Nikon (Z-series, F-series film bodies), Sony (A7-series), Fujifilm (X-series, GFX), Leica (M-series), Olympus/OM System, Hasselblad.

**Lenses** — a sparse set of canonical examples. Users will primarily add their own.

**Film stocks** — pre-loaded as Vendor → Type pairs covering commonly shot films:
- Kodak: Portra 160, Portra 400, Portra 800, Gold 200, UltraMax 400, Ektar 100, ColorPlus 200, Tri-X 400, T-MAX 100, T-MAX 400
- Fujifilm: Superia X-TRA 400, Pro 400H, Velvia 50, Velvia 100, Provia 100F, Acros 100
- Ilford: HP5 Plus 400, Delta 100, Delta 400, FP4 Plus 125, XP2 Super 400
- Cinestill: 800T, 400D, 50D

### Matching rules

All lookups are case-insensitive after Unicode NFC normalization and whitespace trimming. The `value` column stores the canonical casing; search and deduplication compare the lowercase-trimmed form. For film, matching is applied independently to Vendor and Type — "KODAK" and "kodak" resolve to the same vendor; "PORTRA 400" and "portra 400" resolve to the same type under that vendor.

---

## 7. Mapping, Geocoding & Timezones

| Capability | Implementation | Notes |
|---|---|---|
| Map rendering (bottom panel + inspector mini-map) | `MKMapView` wrapped in an `NSViewRepresentable` | Standard Apple map in the current appearance; no account or key |
| Photo clustering | Own grid clustering (`rebuildClusters`) over `MKAnnotation`s | 50px radius up to zoom 14; cluster bubbles show counts and open the cluster's photos on click |
| GPX routes | `MKPolyline` overlays | Selecting a GPX tile highlights and fits its route; hovering the route scrubs to the nearest photo in time |
| Route thumbnails | `MKMapSnapshotter` | See §3 |
| Location search (type-ahead in the Inspector) | `MKLocalSearchCompleter` + `MKLocalSearch` | Addresses, points of interest and free-text queries; coordinates resolve when a suggestion is chosen |
| Timezone lookup (lat/lng → IANA zone) | **ZoneDetect** (vendored C, `timezone21.bin`) | Offline, <1ms, no network; powers the location/timezone mismatch alert and GPX auto-tagging |

### Map components

**Bottom Map Panel** floats over the lower part of the grid (the grid fades out beneath it) and shows every located photo as a pin or cluster plus the imported GPX routes. It is resizable by dragging its top edge; the height persists in `settings`.

**Inspector mini-map** is a small, non-clustered map with a single draggable marker for the selected photos' location; dragging the marker or picking a search result dispatches new coordinates (and offers the matching timezone).

### GPX time matching

When "Locate Photos on GPX" is triggered, each photo's wall-clock timestamp (interpreted in the session's Working Time Zone) is compared against the UTC timestamps in the GPX track. The matching strategy:

"Locate Photos on GPX" is only enabled when all selected photos have a timezone set and all share the same timezone. If either condition is not met, clicking the button shows an informational dialog explaining the requirement rather than proceeding. This eliminates any ambiguity in the UTC conversion step.

When the conditions are met, matching proceeds as follows:

1. Convert each photo's wall-clock time to UTC using the shared timezone.
2. Find the nearest GPX track point to that UTC time.
3. If the nearest point is within a **60-second tolerance window**, assign its coordinates to the photo. If it falls outside the window, the photo is excluded from auto-tagging (counted in the "X out of Y" confirmation dialog but not tagged).
4. If a photo falls exactly between two track points, linearly interpolate the lat/lng between them proportional to the time delta.

The 60-second tolerance is fixed and not user-configurable in the first version.

---

## 8. Testing

**XCTest via `swift test`**, in `Tests/BackstampCoreTests`:

- **Unit tests** for the pure logic in `BackstampCore`: DST-correct date/time maths, timezone filtering, selectors (day grouping, filters, derived inspector values), GPX matching and track scrubbing, drop inheritance and tweening, apply payload construction, metadata patch semantics and the SQLite schema/migrations against an in-memory database.
- **Integration tests** that run the real bundled ExifTool against copies of the files in `test-fixtures/` (RAW + sidecar, TIFF, GPX): import, pending edits, apply, roll back, reset, refresh, GPX import and overlap rejection, corpus and settings. They are skipped automatically when ExifTool or the fixtures are missing, so `swift test` passes on a fresh clone.

The views are exercised manually and through the development hooks in `BackstampApp` (`BACKSTAMP_SNAPSHOT`, `BACKSTAMP_VIEWDUMP`, `BACKSTAMP_MAPDEBUG`; see the README).

---

## 9. Settings

All persistent preferences live in the `settings` table and survive session clears: the working timezone, grid columns and map panel height. There is no Settings window: the app needs no accounts or API keys, so there is nothing to configure.
