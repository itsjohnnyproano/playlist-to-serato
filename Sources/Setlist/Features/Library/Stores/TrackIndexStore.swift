import Foundation

@MainActor
final class TrackIndexStore: ObservableObject {
    @Published private(set) var tracks: [LocalTrack] = []
    @Published private(set) var lastScannedAt: Date?
    private var matchingCatalog: MatchCatalog?
    private var matchingCatalogTask: Task<MatchCatalog, Never>?

    init() {
    }

    private var didLoadSavedIndex = false
    private var loadTask: Task<TrackIndexSnapshot?, Never>?

    func loadSavedIndex() async {
        guard !didLoadSavedIndex else { return }
        if loadTask == nil {
            loadTask = Task.detached(priority: .utility) {
                try? LocalStorage.load(TrackIndexSnapshot.self, named: "local-track-index.json")
            }
        }
        let saved = await loadTask!.value
        guard !didLoadSavedIndex else { return }
        tracks = saved?.tracks ?? []
        lastScannedAt = saved?.lastScannedAt
        didLoadSavedIndex = true
        loadTask = nil
        prewarmMatchingCatalog()
    }

    func replace(with tracks: [LocalTrack]) async throws {
        let scannedAt = Date.now
        let snapshot = TrackIndexSnapshot(tracks: tracks, lastScannedAt: scannedAt)
        try await Task.detached(priority: .utility) {
            try LocalStorage.save(snapshot, named: "local-track-index.json")
        }.value
        self.tracks = tracks
        lastScannedAt = scannedAt
        didLoadSavedIndex = true
        matchingCatalog = nil
        matchingCatalogTask?.cancel()
        matchingCatalogTask = nil
        prewarmMatchingCatalog()
    }

    /// Clears an index whose approved source locations have changed. The next
    /// library check will perform a fresh read-only scan.
    func invalidate() throws {
        try LocalStorage.save(TrackIndexSnapshot(tracks: [], lastScannedAt: nil), named: "local-track-index.json")
        tracks = []
        lastScannedAt = nil
        didLoadSavedIndex = true
        matchingCatalog = nil
        matchingCatalogTask?.cancel()
        matchingCatalogTask = nil
    }

    func matchingCatalog() async -> MatchCatalog {
        if let matchingCatalog { return matchingCatalog }
        if matchingCatalogTask == nil { prewarmMatchingCatalog() }
        let catalog = await matchingCatalogTask!.value
        matchingCatalog = catalog
        matchingCatalogTask = nil
        return catalog
    }

    private func prewarmMatchingCatalog() {
        let indexedTracks = tracks
        matchingCatalogTask = Task.detached(priority: .userInitiated) {
            MatchCatalog(tracks: indexedTracks)
        }
    }
}

private struct TrackIndexSnapshot: Codable, Sendable {
    var tracks: [LocalTrack]
    var lastScannedAt: Date?
}
