# Releasing Backstamp

Backstamp ships as a signed + notarized macOS DMG via GitHub Releases. Builds are produced locally on Apple Silicon. CI is out of scope for now — see "Future work" at the bottom.

Code signing prerequisites (Developer ID cert, app-specific password, `.env.release`) are a one-time setup documented in the **Code Signing & Notarization** section of [README.md](README.md). Make sure that setup is complete before your first signed release.

## Per-release checklist

### 1. Bump version + run pre-build checks

```sh
scripts/release-pre-build.sh patch     # or: minor | major | 2.1.0
```

This:

1. Bumps `CFBundleShortVersionString` in `Resources/Info.plist` (the single source of the version) and increments `CFBundleVersion`.
2. Verifies the bundled ExifTool payload in `Resources/exiftool/` exists and runs.
3. Creates `release-notes/v<version>.md` from a blank template if it doesn't already exist.
4. Runs a release build and the test suite. Aborts on any failure.

Re-running after fixing a failure: pass no argument to skip the bump and just re-verify (`scripts/release-pre-build.sh`). Existing release notes are never overwritten.

### 2. Fill in release notes

Edit `release-notes/v<version>.md` with a markdown summary of changes. This becomes the body of the GitHub release.

### 3. Build the DMG

```sh
source .env.release
scripts/release-build.sh
```

The script:

1. Builds `build/Backstamp.app` signed with your Developer ID, the hardened runtime and a secure timestamp.
2. Submits the app to `notarytool` and staples the ticket. (~1–5 min.)
3. Wraps it in a DMG with an Applications shortcut, signs the DMG, submits it for its own ticket and staples that. (~1–3 min — Apple has already inspected the payload.)

On success, prints the DMG path:

```
build/backstamp_<version>_aarch64.dmg
```

If `.env.release` is not sourced (or any of `APPLE_SIGNING_IDENTITY` / `APPLE_ID` / `APPLE_PASSWORD` / `APPLE_TEAM_ID` is unset) the script refuses to build. `ALLOW_UNNOTARIZED=1` overrides that for local testing only; such a DMG triggers a Gatekeeper block for users and `release-publish.sh` will refuse it.

### 4. Smoke-test the built artifact

First, verify signing + notarization:

```sh
stapler validate build/backstamp_<version>_aarch64.dmg
spctl --assess --type execute --verbose=4 build/Backstamp.app
# Expect: "accepted, source=Notarized Developer ID"
```

Then simulate the end-user download experience (locally-built DMGs lack the `com.apple.quarantine` attribute, so they always open without warning):

```sh
xattr -w com.apple.quarantine "0083;$(date +%s);Safari;" build/backstamp_<version>_aarch64.dmg
```

Then run the functional smoke test:

1. Mount the DMG, drag the app to `/Applications`, launch it. No Gatekeeper warning should appear.
2. Verify the golden path: import a photo, edit metadata, **Apply**, confirm the change persists on disk.
3. Verify **Roll Back** restores the previous state on disk.
4. Quit + relaunch → session restores.

Do **not** publish if anything in this list is broken.

### 5. Commit the version bump

```sh
git add Resources/Info.plist release-notes/v<version>.md
git commit -m "Release v<version>"
git push
```

The publish step tags `HEAD` — make sure the commit you want tagged is the one currently checked out.

### 6. Publish

```sh
scripts/release-publish.sh
```

This will:

1. Verify the DMG and `release-notes/v<version>.md` exist and that the DMG carries a stapled notarization ticket
2. Verify `gh` is authenticated and the tag is not already used
3. Create the `v<version>` git tag, push it
4. Create the GitHub release with the DMG attached and the notes file as the body
5. Print the asset download URL

## Tracking downloads

```sh
scripts/release-downloads.sh              # all releases
scripts/release-downloads.sh v2.0.0       # one release
```

## Recovering from a failed publish

- **Tag exists locally but release didn't get created:** `git tag -d v<version>` and rerun `release-publish.sh`.
- **Tag pushed but release failed:** `git push origin :refs/tags/v<version>` to delete the remote tag, `git tag -d v<version>` locally, then rerun.
- **Release created but DMG broken:** `gh release delete v<version> --yes`, delete the tag as above, rebuild, rerun.

## Future work (not done yet)

- CI builds (GitHub Actions on a macOS runner with the signing certificate in secrets).
- Universal (Intel + Apple Silicon) builds: `swift build --arch arm64 --arch x86_64` plus `lipo`, if Intel demand appears.
- Sparkle or similar in-app updates.
