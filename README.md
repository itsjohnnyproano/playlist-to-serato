# Setlist

A local-first native macOS app that helps DJs turn client requests into carefully chosen Serato crates.

## Current slice

The current build supports persistent events, pasted-text requests, a read-only local-music scan, and experimental creation of a new Serato crate from selected tracks. Crate creation writes a new crate file only after confirmation and requires Serato to be closed. It does not move or edit music files or overwrite an existing crate.

Users can also export the selected tracks as a UTF-8 M3U playlist while Serato is open. The playlist references the original files and does not contain audio. A mixed-drive test playlist was imported into one Serato installation; broader compatibility remains to be checked.

Release builds use macOS sandbox permissions for user-selected folders. Serato data folders are excluded from music scans. Experimental crate creation supports music across internal and external drives. Mixed-drive creation, signed Release permissions, and wider Serato compatibility still require end-to-end validation.

## Recover an interrupted crate

Keep Serato closed. Reconnect the original drives at their original locations. In the request list, choose **Recover interrupted crate…** and approve the folders again. Setlist checks for name conflicts on all connected drives. Recovery uses the original export, even if the current event or selection has changed.

Setlist keeps one pending export in `Setlist/Crate Recovery/pending.json` in the app’s Application Support folder. It records the filename, drive and folder identities, and each part’s file identity, size, modification time and SHA-256 digest. New exports wait until recovery finishes.

- If preparation stopped, recovery removes verified hidden temporary files. You can then create the crate again.
- Once every part is ready, recovery verifies published parts and finishes the remaining exclusive renames. It never deletes a published crate. You can repeat recovery after another interruption.
- If a drive lacks exclusive rename support, preparation stops before publication. Run recovery to clear verified temporary files, then use M3U export for that drive.

If verification fails, keep the recovery record and all files for manual review. Press Command-Shift-Period in Finder to see hidden files. A legacy `.setlist-` folder, a draft interrupted before its identity was saved, a changed file or a conflicting crate cannot be resolved safely by filename alone.

## Project layout

Xcode mirrors the folders under `Sources/Setlist`. Add Swift files in the folder that owns the behavior. Xcode and Swift Package Manager discover them automatically.

- **App** contains the entry point, navigation, sidebar and root view.
- **Features** groups Events, Library, Matching and Playback. Keep each feature’s views, models, stores and services together. Add a view model when a screen needs its own presentation logic.
- **Core** contains local storage and the Serato and M3U integrations.
- **Shared** contains the theme and UI components used by multiple features.

Keep feature-specific components with their feature until a second feature uses them. Tests live in `Tests/SetlistTests` and run through Swift Package Manager.

## Open and run

Open `Setlist.xcodeproj` in Xcode 26, select the Setlist scheme and My Mac, then run it. The minimum deployment target is macOS 14.

The older `Package.swift` remains for command-line unit tests. Run `swift test` from the repository root.

## Apple Music playlist import

Enable the MusicKit App Service for the Setlist App ID in Apple Developer and sign with the team that owns the app’s bundle identifier. MusicKit then provides the developer token at runtime. See [Apple’s MusicKit setup guide](https://developer.apple.com/documentation/musickit/using-automatic-token-generation-for-apple-music-api).

Release keeps `com.setlist.app` so upgrades use the existing sandbox container. Enable MusicKit on that App ID before distributing Release. For isolated development against the existing MusicKit test App ID, build with `PRODUCT_BUNDLE_IDENTIFIER=app.jp4labs.setlist`. That identifier uses a separate sandbox container in a sandboxed build.

In an event, select **Apple Music**, paste a shared playlist link Apple Music makes available in its catalog, and choose **Load playlist**. Review the titles and artists before checking your local library.
