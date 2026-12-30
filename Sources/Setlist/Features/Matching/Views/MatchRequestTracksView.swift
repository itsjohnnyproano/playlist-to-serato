import SwiftUI
import UniformTypeIdentifiers

struct MatchRequestTracksView: View {
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var playback: PlaybackController

    let request: RequestedSong
    let suggestions: [TrackCandidate]
    let downloadedVersions: [LocalTrack]
    let previousChoice: LocalTrack?
    let chosenPath: String?
    let choose: (LocalTrack, Bool) -> Void

    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @State private var showsFilePicker = false
    @State private var pendingFile: URL?
    @State private var downloadedTrack: LocalTrack?
    @State private var importError: String?

    @State private var proposedSubstitute: LocalTrack?
    @State private var showsSearch = false
    @State private var query = ""
    @State private var completedSearch: Search?
    @FocusState private var searchFocused: Bool

    private struct SearchKey: Equatable {
        let query: String
        let revision: UUID
    }

    private struct Search {
        let query: String
        let results: [MatchCatalog.Document]
        let hasMore: Bool
    }

    private var searchQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if showsSearch {
                    Button("Hide library search") {
                        showsSearch = false
                        query = ""
                    }
                } else {
                    Button("Search library") {
                        showsSearch = true
                        searchFocused = true
                    }
                }
                Spacer()
                Button("Add downloaded track…") { showsFilePicker = true }
                    .disabled(pendingFile != nil)

            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, showsSearch ? 0 : 12)

            if showsSearch {
                searchField
            }
            if pendingFile != nil {
                ProgressView("Indexing downloaded track…")
                    .padding(.bottom, 12)
            }
            if let importError {
                Label(importError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }
            if let downloadedTrack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Downloaded track added to library index", systemImage: "checkmark.circle")
                        .font(.subheadline)
                    trackRow(downloadedTrack, labels: [], actionTitle: "Assign to request")
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            results
        }
        .fileImporter(isPresented: $showsFilePicker, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url):
                pendingFile = url
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .task(id: pendingFile) {
            if let pendingFile { await importTrack(pendingFile) }
        }
        .task(id: SearchKey(query: searchQuery, revision: trackIndexStore.revision)) {
            await search(for: searchQuery)
        }
        .alert("Use this substitute?", isPresented: Binding(
            get: { proposedSubstitute != nil },
            set: { if !$0 { proposedSubstitute = nil } }
        ), presenting: proposedSubstitute) { track in
            Button("Cancel", role: .cancel) {}
            Button("Use as substitute") { choose(track, true) }
        } message: { track in
            let name = track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)"
            Text("Requested: \(request.displayName)\nPlay instead: \(name)\n\nSetlist couldn’t verify that these are the same song.")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search library", text: $query, prompt: Text("Search by artist, title or filename"))
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Label("Clear search", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary).allowsHitTesting(false) }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var results: some View {
        if searchQuery.isEmpty {
            let downloads = downloadedVersions.filter { $0.path != previousChoice?.path }
            let paths = Set(downloads.map(\.path))
            let remaining = suggestions.filter { $0.track.path != previousChoice?.path && !paths.contains($0.track.path) }
            let total = remaining.count + downloads.count + (previousChoice == nil ? 0 : 1)
            if total == 0 {
                ContentUnavailableView(
                    "No library suggestions",
                    systemImage: "magnifyingglass",
                    description: Text("Search the library to find a version or choose a substitute.")
                )
            } else {
                trackList("Suggested versions (\(total))") {
                    if let previousChoice {
                        trackRow(previousChoice, labels: ["Chosen before"], actionTitle: "Use this version")
                        if !remaining.isEmpty || !downloads.isEmpty { Divider() }
                    }
                    ForEach(downloads, id: \.path) { track in
                        trackRow(track, labels: MatchEngine.versionLabels(for: track), actionTitle: "Use this version")
                        if !remaining.isEmpty || track.path != downloads.last?.path { Divider() }
                    }
                    ForEach(remaining) { candidate in
                        trackRow(candidate.track, labels: candidate.versionLabels, confidence: candidate.confidence)
                        if candidate.id != remaining.last?.id { Divider() }
                    }
                }
            }
        } else if let search = completedSearch, search.query == searchQuery {
            if search.results.isEmpty {
                ContentUnavailableView(
                    "No search results",
                    systemImage: "magnifyingglass",
                    description: Text("Try a shorter title, artist name or filename.")
                )
            } else {
                trackList(search.hasMore ? "First \(search.results.count) results · Refine your search" : "Search results (\(search.results.count))") {
                    ForEach(search.results, id: \.track.id) { result in
                        trackRow(
                            result.track,
                            labels: result.versionLabels,
                            searchMatch: MatchCatalog.verifiesSameSong(result, for: request)
                        )
                        if result.track.id != search.results.last?.track.id { Divider() }
                    }
                }
                .id(search.query)
            }
        } else {
            ProgressView("Searching music library…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func trackList<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0, content: rows)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary).allowsHitTesting(false) }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: SetlistTheme.contentWidth, alignment: .leading)
        }
    }

    private func trackRow(_ track: LocalTrack, labels: [String], confidence: Int? = nil, searchMatch: Bool? = nil, actionTitle: String? = nil) -> some View {
        TrackVersionRow(
            track: track,
            versionLabels: labels,
            confidence: confidence,
            isChosen: chosenPath == track.path,
            isPreviewing: playback.currentTrack?.path == track.path && playback.isPlaying,
            preview: { playback.toggle(track: track, locations: musicLocationStore.locations) },
            choose: {
                if searchMatch == false {
                    proposedSubstitute = track
                } else {
                    choose(track, false)
                }
            },
            actionTitle: actionTitle ?? searchMatch.map { $0 ? "Use this version" : "Use as substitute…" } ?? "Choose"
        )
    }

    private func importTrack(_ url: URL) async {
        defer { pendingFile = nil }
        importError = nil
        let revision = trackIndexStore.revision
        do {
            let track = try await LibraryScanner.readDownloadedTrack(url, locations: musicLocationStore.locations)
            try Task.checkCancellation()
            try await trackIndexStore.upsertDownloadedTrack(track, expectedRevision: revision)
            try Task.checkCancellation()
            downloadedTrack = track
        } catch is CancellationError {
            // The review moved to another request before the import finished.
        } catch {
            importError = error.localizedDescription
        }
    }

    private func search(for query: String) async {
        completedSearch = nil
        guard !query.isEmpty else { return }

        do {
            try await Task.sleep(for: .milliseconds(180))
            let catalog = await trackIndexStore.matchingCatalog()
            try Task.checkCancellation()
            let worker = Task.detached(priority: .userInitiated) { try catalog.search(query) }
            let match = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            completedSearch = Search(query: query, results: match.results, hasMore: match.hasMore)
        } catch {
            // A newer query or a different request replaced this search.
        }
    }
}
