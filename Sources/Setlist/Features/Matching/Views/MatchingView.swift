import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MatchingView: View {
    @Environment(\.setlistTheme) private var theme
    private enum RequestFilter { case all, unresolved }

    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var playback: PlaybackController
    let eventID: SetlistEvent.ID
    let onBackToEvent: () -> Void
    @State private var requestFilter = RequestFilter.unresolved
    @State private var selectedRequestID: RequestedSong.ID?
    @State private var downloadedVersions: [RequestedSong.ID: [LocalTrack]] = [:]
    @State private var previousChoices: [RequestedSong.ID: LocalTrack] = [:]
    @State private var candidates: [RequestedSong.ID: [TrackCandidate]] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var crateMessage: String?
    @State private var showCreateCrate = false
    @State private var crateName = ""

    private var event: SetlistEvent? { eventStore.events.first { $0.id == eventID } }

    var body: some View {
        Group {
            if let event {
                let unresolved = MatchReviewQueue.unresolved(in: event)
                let requests = requestFilter == .all || isLoading ? event.requestSongs : unresolved
                let selected = requests.first { $0.id == selectedRequestID } ?? requests.first
                HStack(spacing: 0) {
                    requestList(event, requests: requests, unresolvedCount: unresolved.count)
                        .frame(width: 288)
                    SetlistDivider(vertical: true)
                    candidatePanel(event, request: selected)
                        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar() }
                }
                .onChange(of: requests.map(\.id), initial: true) { _, ids in
                    if !ids.contains(where: { $0 == selectedRequestID }) {
                        selectedRequestID = ids.first
                    }
                }
                .onChange(of: selectedRequestID) { errorMessage = nil }
            } else {
                ContentUnavailableView("Event not found", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .task { await buildMatches() }
        .onChange(of: event?.downloadedVersions) {
            if let event { refreshDownloadedVersions(for: event) }
        }
        .onDisappear { playback.stop() }
        .alert("Create Serato crate", isPresented: $showCreateCrate) {
            TextField("Crate name", text: $crateName, prompt: Text("Crate name").foregroundStyle(theme.muted))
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

    private func requestList(_ event: SetlistEvent, requests: [RequestedSong], unresolvedCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: onBackToEvent) {
                    Label("Back to Event", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .tint(theme.accent)

                Text("Match review").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("\(event.requestSongs.count - unresolvedCount) of \(event.requestSongs.count) selected")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.muted)
                if !event.requestSongs.isEmpty {
                    ProgressView(value: Double(event.requestSongs.count - unresolvedCount), total: Double(event.requestSongs.count))
                        .accessibilityLabel("Requests with a selected track")
                }
                Picker("Filter requests", selection: $requestFilter) {
                    Text("All \(event.requestSongs.count)").tag(RequestFilter.all)
                    Text("Unresolved \(unresolvedCount)").tag(RequestFilter.unresolved)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .disabled(isLoading)
            }
            .padding(16)

            SetlistDivider()
            if requests.isEmpty && !isLoading {
                Text(requestFilter == .unresolved ? "No unresolved requests" : "No requests in this event")
                    .font(.subheadline)
                    .foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedRequestID) {
                    ForEach(requests) { request in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(request.displayName)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(2)
                            if isLoading {
                                Text("Checking library…")
                                    .font(.caption)
                                    .foregroundStyle(selectedRequestID == request.id ? theme.selectedDetail : theme.muted)
                            } else {
                                statusLabel(for: request, event: event, isSelectedRow: selectedRequestID == request.id)
                            }
                        }
                        .padding(.vertical, 4)
                        .foregroundStyle(selectedRequestID == request.id ? theme.selectedText : theme.text)
                        .listRowBackground(selectedRequestID == request.id ? theme.sel : theme.card)
                        .tag(request.id)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }

            SetlistDivider()
            exportActions(event)
        }
        .background(theme.card)
    }

    private func exportActions(_ event: SetlistEvent) -> some View {
        let canExport = !isLoading && chosenCount(event) > 0
        return VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 8) {
                Button {
                    crateName = event.crateName
                    showCreateCrate = true
                } label: {
                    Label("Create Serato Crate…", systemImage: "shippingbox")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SetlistButtonStyle())
                .help("Quit Serato before creating a crate.")

                Button {
                    exportM3U(event)
                } label: {
                    Label("Export M3U…", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SetlistButtonStyle(prominent: false))
                .help("Export a playlist while Serato stays open.")
            }
            .controlSize(.large)
            .disabled(!canExport)

            Button("Recover interrupted crate…") { recoverSeratoCrate() }
                .buttonStyle(.link)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func candidatePanel(_ event: SetlistEvent, request: RequestedSong?) -> some View {
        if isLoading {
            ProgressView("Matching requests to your library…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let request {
            let matches = candidates[request.id] ?? []
            let chosenPath = event.selectedTrackPaths[request.id.uuidString]
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.displayName)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                        .textSelection(.enabled)
                    if let notes = request.notes, !notes.isEmpty {
                        Text(notes).foregroundStyle(theme.muted)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        statusLabel(for: request, event: event)
                        Spacer()
                        if chosenPath != nil {
                            Button("Clear Selection") { clearChoice(for: request) }
                                .buttonStyle(SetlistButtonStyle(prominent: false))
                                .controlSize(.small)
                        } else if event.dismissedSongsToFind.contains(request.id.uuidString) {
                            Button("Send back to Songs to Find", systemImage: "arrow.uturn.backward") {
                                restoreToSongsToFind(request)
                            }
                            .controlSize(.small)
                        }
                    }
                    if let substituteName = event.substituteNames[request.id.uuidString] {
                        Text("Playing instead: \(substituteName)")
                            .font(.subheadline.weight(.semibold))
                    } else if let chosenPath, !matches.contains(where: { $0.track.path == chosenPath }) {
                        Text("Selected file: \(URL(fileURLWithPath: chosenPath).lastPathComponent)")
                            .font(.subheadline)
                            .foregroundStyle(theme.muted)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(theme.error)
                    }
                }
                .padding(24)

                SetlistDivider()

                MatchRequestTracksView(
                    eventID: event.id, request: request, suggestions: matches, downloadedVersions: downloadedVersions[request.id] ?? [], previousChoice: previousChoices[request.id], chosenPath: chosenPath
                ) { track, isSubstitute in
                    choose(track, for: request, event: event, isSubstitute: isSubstitute)
                }
                .id(request.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if !event.requestSongs.isEmpty {
            ContentUnavailableView {
                Label("All requests are matched", systemImage: "checkmark.circle")
            } description: {
                Text("Create your Serato crate, export a playlist, or review your selections.")
            } actions: {
                Button("Show All Requests") { requestFilter = .all }
            }
        } else {
            ContentUnavailableView("No requests yet", systemImage: "music.note.list")
        }
    }

    private func choose(_ track: LocalTrack, for request: RequestedSong, event: SetlistEvent, isSubstitute: Bool) {
        let name = track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)"
        do {
            try eventStore.selectTrack(eventID: event.id, requestID: request.id, trackPath: track.path,
                                       substituteName: isSubstitute ? name : nil)
            errorMessage = nil
            if requestFilter == .unresolved {
                selectedRequestID = MatchReviewQueue.next(after: request.id, in: MatchReviewQueue.unresolved(in: event))
            }
        } catch {
            errorMessage = "Setlist could not save this track choice."
        }
    }

    private func restoreToSongsToFind(_ request: RequestedSong) {
        do {
            try eventStore.restoreToSongsToFind(eventID: eventID, requestID: request.id)
            errorMessage = nil
        } catch {
            errorMessage = "Setlist couldn’t send this request back to Songs to Find."
        }
    }

    private func clearChoice(for request: RequestedSong) {
        do {
            try eventStore.clearTrackSelection(eventID: eventID, requestID: request.id)
            errorMessage = nil
        } catch {
            errorMessage = "Setlist could not clear this track choice."
        }
    }

    private func statusLabel(for request: RequestedSong, event: SetlistEvent, isSelectedRow: Bool = false) -> some View {
        if event.substituteNames[request.id.uuidString] != nil {
            return statusLabel("Substituted", symbol: "arrow.left.arrow.right", color: theme.accent, isSelectedRow: isSelectedRow)
        }
        let matches = candidates[request.id] ?? []
        let status = MatchEngine.status(for: request, event: event, candidates: matches)
        let title: String
        let symbol: String
        let color: Color
        switch status {
        case .autoMatched:
            (title, symbol, color) = ("Auto-matched", "checkmark.circle", theme.success)
        case .chosen:
            (title, symbol, color) = ("Version selected", "checkmark.circle.fill", theme.muted)
        case .missing where downloadedVersions[request.id] != nil:
            (title, symbol, color) = ("Ready to review", "headphones", theme.warning)
        case .missing where !matches.isEmpty:
            (title, symbol, color) = ("Needs a version", "exclamationmark.circle", theme.warning)
        case .missing:
            (title, symbol, color) = ("No suggestions", "magnifyingglass", theme.error)
        }
        return statusLabel(title, symbol: symbol, color: color, isSelectedRow: isSelectedRow)
    }

    private func statusLabel(_ title: String, symbol: String, color: Color, isSelectedRow: Bool) -> some View {
        Label {
            Text(title).foregroundStyle(isSelectedRow ? theme.selectedDetail : color)
        } icon: {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isSelectedRow && theme.usesMonochromeSelection ? theme.selectedText : color)
        }
        .font(.caption)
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
          try withApprovedLocations(for: event) { _ in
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
        var expired: [(path: String, name: String)] = []
        for location in musicLocationStore.locations {
            let root = URL(fileURLWithPath: location.path, isDirectory: true).standardizedFileURL.path
            guard paths.contains(where: { SeratoCrate.containsTrack($0, under: root) }) else { continue }
#if DEBUG
            // Debug builds run outside the sandbox, so previously approved paths
            // do not require a bookmark tied to a different signed build.
            roots.append(URL(fileURLWithPath: location.path, isDirectory: true))
#else
            if location.usesSecurityScope {
                var stale = false
                guard let url = try? URL(resolvingBookmarkData: location.bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
                      !stale, url.startAccessingSecurityScopedResource() else {
                    expired.append((root, location.displayName))
                    continue
                }
                scoped.append(url)
                roots.append(url)
            } else {
                roots.append(URL(fileURLWithPath: location.path, isDirectory: true))
            }
#endif
        }
        try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: roots, expiredLocations: expired)
        try perform(roots)
    }
    private func buildMatches() async {
        guard let event else { return }
        await trackIndexStore.loadSavedIndex()
        let requests = event.requestSongs
        let catalog = await trackIndexStore.matchingCatalog()
        let matches = await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: requests.map { ($0.id, catalog.candidates(for: $0)) })
        }.value
        guard !Task.isCancelled, self.event?.requestSongs == requests else { return }
        candidates = matches
        refreshDownloadedVersions(for: event)
        previousChoices = MatchReviewQueue.previousChoices(
            for: event, in: eventStore.events, indexedTracks: trackIndexStore.tracks
        )
        applyConservativeAutoMatches(for: event)
        if let current = self.event, MatchReviewQueue.unresolved(in: current).isEmpty {
            requestFilter = .all
        }
        isLoading = false
    }

    private func refreshDownloadedVersions(for event: SetlistEvent) {
        let downloads = SongsToFindQueue.downloadedPaths(in: eventStore.events)
        let indexed = trackIndexStore.tracksByPath
        downloadedVersions = Dictionary(uniqueKeysWithValues: event.requestSongs.compactMap { song in
            guard event.requestsToFind.contains(song.id.uuidString) else { return nil }
            let versions = (downloads[RequestParser.stableKey(song)] ?? []).compactMap { indexed[$0] }
            return versions.isEmpty ? nil : (song.id, versions)
        })
    }

    private func applyConservativeAutoMatches(for event: SetlistEvent) {
        let selections: [String: String] = Dictionary(uniqueKeysWithValues: event.requestSongs.compactMap { request in
            guard downloadedVersions[request.id] == nil else { return nil }
            return MatchEngine.automaticSelection(from: candidates[request.id] ?? []).map { (request.id.uuidString, $0.track.path) }
        })
        do {
            try eventStore.reconcileAutomaticSelections(
                eventID: event.id,
                requestIDs: event.requestSongs.map(\.id),
                selections: selections,
                requestsWithoutSuggestions: Set(event.requestSongs.compactMap { request in
                    let hasDownloads = downloadedVersions[request.id] != nil
                    let hasSuggestions = !(candidates[request.id] ?? []).isEmpty
                    return hasDownloads || !hasSuggestions ? request.id.uuidString : nil
                })
            )
        } catch {
            errorMessage = "Setlist could not save automatic matches."
        }
    }
}
