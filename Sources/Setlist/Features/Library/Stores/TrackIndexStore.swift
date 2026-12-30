import Foundation

@MainActor
final class TrackIndexStore: ObservableObject {
    @Published private(set) var tracks: [LocalTrack] = []
    @Published private(set) var lastScannedAt: Date?
    private(set) var tracksByPath: [String: LocalTrack] = [:]
    private var matchingCatalog: MatchCatalog?
    private var matchingCatalogTask: Task<MatchCatalog, Never>?

    private var isUpdating = false
    @Published private(set) var revision = UUID()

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
        setTracks(saved?.tracks ?? [])
        lastScannedAt = saved?.lastScannedAt
        didLoadSavedIndex = true
        loadTask = nil
        prewarmMatchingCatalog()
    }

    func replace(with tracks: [LocalTrack]) async throws {
        try await persist(TrackIndexSnapshot(tracks: tracks, lastScannedAt: .now))
    }

    func upsertDownloadedTrack(_ track: LocalTrack, expectedRevision: UUID) async throws {
        try await upsertDownloadedTracks([track], expectedRevision: expectedRevision)
    }

    func upsertDownloadedTracks(_ additions: [LocalTrack], expectedRevision: UUID) async throws {
        await loadSavedIndex()
        guard revision == expectedRevision else { throw UpdateError.indexChanged }
        try Task.checkCancellation()
        var updated = tracks
        var indexes = Dictionary(tracks.enumerated().map { ($0.element.path, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for track in additions {
            if let index = indexes[track.path] {
                updated[index] = track
            } else {
                indexes[track.path] = updated.count
                updated.append(track)
            }
        }
        try await persist(TrackIndexSnapshot(tracks: updated, lastScannedAt: lastScannedAt))
    }

    private func persist(_ snapshot: TrackIndexSnapshot) async throws {
        guard !isUpdating else { throw UpdateError.indexChanged }
        isUpdating = true
        defer { isUpdating = false }
        try await Task.detached(priority: .utility) {
            try LocalStorage.save(snapshot, named: "local-track-index.json")
        }.value
        apply(snapshot)
    }

    /// Clears an index whose approved source locations have changed. The next
    /// library check will perform a fresh read-only scan.
    func invalidate() throws {
        guard !isUpdating else { throw UpdateError.indexChanged }
        let snapshot = TrackIndexSnapshot(tracks: [], lastScannedAt: nil)
        try LocalStorage.save(snapshot, named: "local-track-index.json")
        apply(snapshot)
    }

    private func apply(_ snapshot: TrackIndexSnapshot) {
        setTracks(snapshot.tracks)
        lastScannedAt = snapshot.lastScannedAt
        didLoadSavedIndex = true
        matchingCatalog = nil
        matchingCatalogTask?.cancel()
        matchingCatalogTask = nil
        revision = UUID()
    }

    private func setTracks(_ tracks: [LocalTrack]) {
        tracksByPath = Dictionary(tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        self.tracks = tracks
    }

    func matchingCatalog() async -> MatchCatalog {
        while true {
            if let matchingCatalog { return matchingCatalog }
            let revision = self.revision
            if matchingCatalogTask == nil { prewarmMatchingCatalog() }
            let catalog = await matchingCatalogTask!.value
            guard revision == self.revision else { continue }
            matchingCatalog = catalog
            matchingCatalogTask = nil
            return catalog
        }
    }

    private enum UpdateError: LocalizedError {
        case indexChanged

        var errorDescription: String? {
            "The library index is changing. Try again when the update is finished."
        }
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
