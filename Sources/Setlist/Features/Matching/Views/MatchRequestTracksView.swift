import SwiftUI

struct MatchRequestTracksView: View {
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var playback: PlaybackController

    let request: RequestedSong
    let catalog: MatchCatalog
    let suggestions: [TrackCandidate]
    let chosenPath: String?
    let choose: (LocalTrack, Bool) -> Void

    @State private var proposedSubstitute: LocalTrack?
    @State private var showsSearch = false
    @State private var query = ""
    @State private var completedSearch: Search?
    @FocusState private var searchFocused: Bool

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
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, showsSearch ? 0 : 12)

            if showsSearch {
                searchField
            }
            results
        }
        .task(id: searchQuery) { await search(for: searchQuery) }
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
            if suggestions.isEmpty {
                ContentUnavailableView(
                    "No library suggestions",
                    systemImage: "magnifyingglass",
                    description: Text("Search the library to find a version or choose a substitute.")
                )
            } else {
                trackList("Suggested versions (\(suggestions.count))") {
                    ForEach(suggestions) { candidate in
                        trackRow(candidate.track, labels: candidate.versionLabels, confidence: candidate.confidence)
                        if candidate.id != suggestions.last?.id { Divider() }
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

    private func trackRow(_ track: LocalTrack, labels: [String], confidence: Int? = nil, searchMatch: Bool? = nil) -> some View {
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
            actionTitle: searchMatch.map { $0 ? "Use this version" : "Use as substitute…" } ?? "Choose"
        )
    }

    private func search(for query: String) async {
        completedSearch = nil
        guard !query.isEmpty else { return }

        do {
            try await Task.sleep(for: .milliseconds(180))
            let catalog = self.catalog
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
