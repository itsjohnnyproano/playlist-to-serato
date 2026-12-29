import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MatchingView: View {
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var playback: PlaybackController
    let eventID: SetlistEvent.ID
    @State private var selectedRequestID: RequestedSong.ID?
    @State private var candidates: [RequestedSong.ID: [TrackCandidate]] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var crateMessage: String?
    @State private var showCreateCrate = false
    @State private var crateName = ""

    private var event: SetlistEvent? { eventStore.events.first { $0.id == eventID } }
    private var selectedRequest: RequestedSong? {
        guard let event else { return nil }
        return event.requestSongs.first { $0.id == selectedRequestID } ?? event.requestSongs.first
    }

    var body: some View {
        Group {
            if let event {
                HStack(spacing: 0) {
                    requestList(event)
                        .frame(width: 310)
                    Divider()
                    candidatePanel(event)
                }
            } else {
                ContentUnavailableView("Event not found", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .task { await buildMatches() }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar() }
        .alert("Create Serato crate", isPresented: $showCreateCrate) {
            TextField("Crate name", text: $crateName)
            Button("Cancel", role: .cancel) { }
            Button("Choose Serato folder…") { if let event { createSeratoCrate(event) } }
        } message: {
            Text("\(event.map { crateSummary($0) } ?? "0 selected · 0 missing"). Missing requests are excluded. Quit Serato and keep it closed until creation finishes. Existing crate names receive a number and are never overwritten.")
        }
        .alert("Setlist export", isPresented: Binding(
            get: { crateMessage != nil },
            set: { if !$0 { crateMessage = nil } }
        )) {
            Button("OK", role: .cancel) { crateMessage = nil }
        } message: {
            Text(crateMessage ?? "")
        }
        .alert("Setlist couldn’t preview this track", isPresented: Binding(
            get: { playback.errorMessage != nil },
            set: { if !$0 { playback.dismissError() } }
        )) {
            Button("OK", role: .cancel) { playback.dismissError() }
        } message: {
            Text(playback.errorMessage ?? "Please try again.")
        }
    }

    private func requestList(_ event: SetlistEvent) -> some View {
        let canExport = !isLoading && chosenCount(event) > 0
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("REQUEST LIST").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                Text("\(event.requestSongs.count) songs · \(crateSummary(event))")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    crateName = event.crateName
                    showCreateCrate = true
                } label: {
                    Label("Create Serato crate…", systemImage: "shippingbox")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canExport)
                Text("Quit Serato to create the crate directly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)

                Button {
                    exportM3U(event)
                } label: {
                    Label("Export M3U playlist…", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!canExport)
                Text("Serato can stay open. Import when ready.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Recover interrupted crate…") { recoverSeratoCrate() }
                    .buttonStyle(.link)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            Divider()
            List(selection: $selectedRequestID) {
                ForEach(event.requestSongs) { request in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(request.displayName).lineLimit(1)
                        if isLoading {
                            Text("Checking library…")
                                .foregroundStyle(.secondary)
                        } else {
                            statusLabel(status(for: request, event: event))
                        }
                    }
                    .padding(.vertical, 5)
                    .tag(request.id)
                }
            }
            .listStyle(.inset)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder private func candidatePanel(_ event: SetlistEvent) -> some View {
        if isLoading {
            VStack(spacing: 14) {
                ProgressView()
                Text("Matching requests to your saved library index…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let request = selectedRequest {
            let matches = candidates[request.id] ?? []
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("CHOOSE TRACK VERSIONS").font(.headline).foregroundStyle(Color.setlistBlue)
                    Text(event.selectedTrackPaths[request.id.uuidString] == nil ? "Possible matches." : "Setlist finds. You choose.")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                    Text(event.selectedTrackPaths[request.id.uuidString] == nil
                         ? "These are suggestions only. This request remains Missing until you choose a version."
                         : "Original or standard clean versions are selected automatically only when the match is highly confident.")
                        .font(.title3).foregroundStyle(.secondary)

                    HStack {
                        Spacer()
                        if event.selectedTrackPaths[request.id.uuidString] != nil {
                            Button("Clear this track") {
                                do {
                                    try eventStore.clearTrackSelection(eventID: event.id, requestID: request.id)
                                    errorMessage = nil
                                } catch { errorMessage = "Setlist could not clear this track choice." }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, SetlistTheme.contentPadding)
                .padding(.top, SetlistTheme.contentPadding)
                .padding(.bottom, 24)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {

                        if matches.isEmpty {
                            ContentUnavailableView("Not in your library", systemImage: "magnifyingglass", description: Text("No local version reached Setlist’s confidence threshold. Keep it in Missing songs or search manually later."))
                                .frame(maxWidth: .infinity, minHeight: 240)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(matches) { candidate in
                                    candidateRow(candidate, request: request, event: event)
                                    if candidate.id != matches.last?.id { Divider() }
                                }
                            }
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                        Text("Choices save locally. Nothing is added to Serato until final crate creation.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(SetlistTheme.contentPadding)
                    .frame(maxWidth: SetlistTheme.contentWidth, alignment: .leading)
                }
            }
        } else {
            ContentUnavailableView("No requests yet", systemImage: "music.note.list")
        }
    }

    private func candidateRow(_ candidate: TrackCandidate, request: RequestedSong, event: SetlistEvent) -> some View {
        let isChosen = event.selectedTrackPaths[request.id.uuidString] == candidate.track.path
        let isPreviewing = playback.currentTrack?.path == candidate.track.path && playback.isPlaying
        return HStack(spacing: 14) {
            Button {
                playback.toggle(track: candidate.track, locations: musicLocationStore.locations)
            } label: {
                PlayPauseIcon(isPlaying: isPreviewing, size: 13)
                    .foregroundStyle(isPreviewing ? .white : Color.setlistBlue)
                    .frame(width: 44, height: 44)
                    .background(isPreviewing ? Color.setlistPreviewActive : Color.setlistBlue.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PreviewControlButtonStyle())
            .contentShape(Circle())
            .accessibilityLabel("Preview \(candidate.track.title)")

            Button {
                guard !isChosen else { return }
                do {
                    try eventStore.selectTrack(eventID: event.id, requestID: request.id, trackPath: candidate.track.path)
                    errorMessage = nil
                } catch { errorMessage = "Setlist could not save this track choice." }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: isChosen ? "checkmark.circle.inset.filled" : "circle")
                        .font(.title2).foregroundStyle(isChosen ? Color.setlistBlue : Color.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(candidate.track.artist.isEmpty ? candidate.track.title : "\(candidate.track.artist) — \(candidate.track.title)")
                        .fontWeight(.semibold)
                    Text("\(qualityText(candidate.track)) · \(durationText(candidate.track.duration)) · \(candidate.track.sourceFolder)")
                        .font(.caption).foregroundStyle(.secondary)
                    if !candidate.versionLabels.isEmpty {
                        Text(candidate.versionLabels.map { $0.capitalized }.joined(separator: " · "))
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                    Spacer()
                    Text("\(candidate.confidence)%")
                        .font(.headline).foregroundStyle(candidate.confidence >= 90 ? .green : .orange)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(isChosen ? Color.setlistBlue.opacity(0.10) : .clear)
    }

    private func status(for request: RequestedSong, event: SetlistEvent) -> RequestMatchStatus {
        MatchEngine.status(for: request, event: event, candidates: candidates[request.id] ?? [])
    }

    @ViewBuilder private func statusLabel(_ status: RequestMatchStatus) -> some View {
        switch status {
        case .autoMatched: Text("✓ Auto-matched").foregroundStyle(.green)
        case .chosen: Text("✓ Version chosen").foregroundStyle(.green)
        case .missing: Text("Missing track").foregroundStyle(.orange)
        }
    }

    private func chosenCount(_ event: SetlistEvent) -> Int {
        event.requestSongs.filter { event.selectedTrackPaths[$0.id.uuidString] != nil }.count
    }

    private func crateSummary(_ event: SetlistEvent) -> String {
        let selected = chosenCount(event)
        return "\(selected) selected · \(event.requestSongs.count - selected) missing"
    }

    private func createSeratoCrate(_ event: SetlistEvent) {
        do {
            try SeratoCrate.requireSeratoClosed()
            let volumes = try SeratoCrate.mountedSearchRoots()
            let snapshot = Set(volumes.map(\.path))
            guard try SeratoCrate.writer(snapshot: snapshot).pending() == nil else {
                throw SeratoCrate.Error.recoveryRequired
            }
            try withApprovedLocations(for: event) { approvedRoots in
                try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: approvedRoots)
                let groups = try SeratoCrate.planVolumes(event: event, volumeForPath: SeratoCrate.mountedVolume)
                try withCrateFolders(volumes: volumes, targets: groups.map(\.root)) { destinations, search in
                    let result = try SeratoCrate.create(event: event, name: crateName, destinations: destinations,
                                                        approvedRoots: approvedRoots, collisionDirectories: search,
                                                        volumeSnapshot: snapshot)
                    crateMessage = "Created ‘\(result[0].deletingPathExtension().lastPathComponent)’ with \(chosenCount(event)) selected tracks. Open Serato to check it."
                }
            }
        } catch {
            crateMessage = crateErrorMessage(error)
        }
    }

    private func recoverSeratoCrate() {
        do {
            try SeratoCrate.requireSeratoClosed()
            let volumes = try SeratoCrate.mountedSearchRoots()
            let writer = try SeratoCrate.writer(snapshot: Set(volumes.map(\.path)))
            guard let record = try writer.pending() else {
                crateMessage = "No interrupted crate is recorded on this Mac. Older .setlist- folders need manual review."
                return
            }
            let targets = try record.parts.map { part in
                guard let volume = try volumes.first(where: {
                    try SeratoCrate.destinationForVolume($0).standardizedFileURL.path == part.path
                }) else { throw SeratoCrate.Error.reconnect(part.path) }
                return volume
            }
            let alert = NSAlert()
            alert.messageText = "Recover ‘\(record.filename)’?"
            let action = record.ready
                ? "Setlist will verify all parts and finish publishing any remaining files. Existing crates will be kept."
                : "Publication never started. Setlist will remove only verified temporary files so you can start again."
            alert.informativeText = action + " Keep Serato closed and select the original folders.\n\n" + record.parts.map(\.path).joined(separator: "\n")
            alert.addButton(withTitle: "Choose folders…")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            try withCrateFolders(volumes: volumes, targets: targets) { destinations, search in
                let result = try writer.recover(record, destinations: destinations, collisionDirectories: search)
                crateMessage = result.isEmpty
                    ? "Preparation was interrupted. You can now create the crate again."
                    : "Verified ‘\(record.filename)’ on all participating drives. You can open Serato."
            }
        } catch {
            crateMessage = crateErrorMessage(error)
        }
    }

    private func crateErrorMessage(_ error: Error) -> String {
        if let failure = error as? SeratoCrate.Error { return failure.localizedDescription }
        return "\(error.localizedDescription) Keep Serato closed. Check drive access and free space, then choose Recover interrupted crate before trying again."
    }

    private func withCrateFolders(volumes: [URL], targets: [URL], perform: ([URL], [URL]) throws -> Void) throws {
        var scopedDestinations: [URL] = []
        defer { scopedDestinations.forEach { $0.stopAccessingSecurityScopedResource() } }
        var destinations: [URL] = []
        for volume in targets {
            let expected = try SeratoCrate.destinationForVolume(volume)
            let panel = NSOpenPanel()
            let drive = volume.path == "/" ? "your Mac" : volume.lastPathComponent
            panel.message = "Select the Subcrates folder in _Serato_ on \(drive). Keep Serato closed."
            panel.prompt = "Select folder"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.directoryURL = expected
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            if folder.startAccessingSecurityScopedResource() { scopedDestinations.append(folder) }
            guard folder.standardizedFileURL.path == expected.standardizedFileURL.path else {
                throw SeratoCrate.Error.invalidDestination
            }
            destinations.append(folder)
        }
        var collisionDirectories: [URL] = []
        for volume in volumes {
            let expected = try SeratoCrate.destinationForVolume(volume)
            collisionDirectories.append(expected)
            if targets.contains(volume) { continue }
            // Access is needed even on drives without selected songs: Serato
            // can combine crates with the same name across those drives.
            let accessRoot = volume.path == "/" ? expected.deletingLastPathComponent().deletingLastPathComponent() : volume
            let panel = NSOpenPanel()
            let drive = volume.path == "/" ? "your Mac" : "\(volume.lastPathComponent)"
            panel.message = "Select the _Serato_/Subcrates folder on \(drive) to check names. If this drive has no _Serato_ folder, select \(volume.path == "/" ? "Music" : "the drive") instead."
            panel.prompt = "Check drive"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.directoryURL = expected
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            let selected = folder.resolvingSymlinksInPath().standardizedFileURL
            guard selected == expected.resolvingSymlinksInPath().standardizedFileURL || selected == accessRoot.resolvingSymlinksInPath().standardizedFileURL else { throw SeratoCrate.Error.invalidDestination }
#if DEBUG
            if folder.startAccessingSecurityScopedResource() { scopedDestinations.append(folder) }
#else
            // Collision-only folders are accessed through a read-only scope.
            guard folder.startAccessingSecurityScopedResource() else { throw SeratoCrate.Error.invalidDestination }
            let bookmark: Data
            do {
                bookmark = try folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
            } catch {
                folder.stopAccessingSecurityScopedResource()
                throw error
            }
            folder.stopAccessingSecurityScopedResource()
            var stale = false
            let readOnly = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
            guard !stale, readOnly.startAccessingSecurityScopedResource() else { throw SeratoCrate.Error.invalidDestination }
            scopedDestinations.append(readOnly)
#endif
            if selected == accessRoot.resolvingSymlinksInPath().standardizedFileURL,
               FileManager.default.fileExists(atPath: expected.path) { throw SeratoCrate.Error.invalidDestination }
        }
        try perform(destinations, collisionDirectories)
    }

    private func exportM3U(_ event: SetlistEvent) {
        do {
          try withApprovedLocations(for: event) { approvedRoots in
            try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: approvedRoots)
            try SeratoCrate.validateTracks(event: event)
            let data = try M3UPlaylist.encode(event: event)
            let panel = NSSavePanel()
            panel.title = "Export M3U playlist"
            panel.message = "The playlist references your selected music files. Serato can remain open."
            panel.nameFieldStringValue = "\(event.crateName).m3u8"
            panel.allowedContentTypes = [UTType(filenameExtension: "m3u8") ?? .data]
            panel.allowsOtherFileTypes = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            crateMessage = "Exported \(chosenCount(event)) selected tracks to ‘\(url.lastPathComponent)’. The playlist references your existing music files."
          }
        } catch {
            crateMessage = error.localizedDescription
        }
    }

    private func withApprovedLocations(for event: SetlistEvent, perform: ([URL]) throws -> Void) throws {
        let paths = event.requestSongs.compactMap { event.selectedTrackPaths[$0.id.uuidString] }
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        var scoped: [URL] = []
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
        var roots: [URL] = []
        for location in musicLocationStore.locations {
            let root = URL(fileURLWithPath: location.path, isDirectory: true).standardizedFileURL.path
            guard paths.contains(where: { root == "/" || $0 == root || $0.hasPrefix(root + "/") }) else { continue }
#if DEBUG
            // Debug builds run outside the sandbox, so previously approved paths
            // do not require a bookmark tied to a different signed build.
            roots.append(URL(fileURLWithPath: location.path, isDirectory: true))
#else
            if location.usesSecurityScope {
                var stale = false
                guard let url = try? URL(resolvingBookmarkData: location.bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
                      !stale, url.startAccessingSecurityScopedResource() else { throw SeratoCrate.Error.expiredMusicLocation(location.displayName) }
                scoped.append(url)
                roots.append(url)
            } else {
                roots.append(URL(fileURLWithPath: location.path, isDirectory: true))
            }
#endif
        }
        try perform(roots)
    }
    private func durationText(_ duration: TimeInterval?) -> String {
        guard let duration else { return "Unknown duration" }
        return Duration.seconds(duration).formatted(.time(pattern: .minuteSecond))
    }

    private func qualityText(_ track: LocalTrack) -> String {
        guard let bitrate = track.bitrateKbps else { return "\(track.fileType) · Quality unknown" }
        return "\(track.fileType) · ~\(bitrate) kbps"
    }

    private func buildMatches() async {
        guard let event else { return }
        await trackIndexStore.loadSavedIndex()
        selectedRequestID = selectedRequestID ?? event.requestSongs.first?.id
        let requests = event.requestSongs
        let catalog = await trackIndexStore.matchingCatalog()
        candidates = await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: requests.map { ($0.id, catalog.candidates(for: $0)) })
        }.value
        applyConservativeAutoMatches(for: event)
        isLoading = false
    }

    private func applyConservativeAutoMatches(for event: SetlistEvent) {
        let selections = Dictionary(uniqueKeysWithValues: event.requestSongs.compactMap { request in
            MatchEngine.automaticSelection(from: candidates[request.id] ?? []).map { (request.id.uuidString, $0.track.path) }
        })
        do {
            try eventStore.reconcileAutomaticSelections(
                eventID: event.id,
                requestIDs: event.requestSongs.map(\.id),
                selections: selections
            )
        } catch {
            errorMessage = "Setlist could not save automatic matches."
        }
    }
}
