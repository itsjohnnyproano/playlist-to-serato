enum MatchReviewQueue {
    static func unresolved(in event: SetlistEvent) -> [RequestedSong] {
        event.requestSongs.filter { event.selectedTrackPaths[$0.id.uuidString] == nil }
    }

    static func previousChoices(for event: SetlistEvent, in events: [SetlistEvent], indexedTracks: [LocalTrack]) -> [RequestedSong.ID: LocalTrack] {
        var pathsBySong: [String: Set<String>] = [:]
        for previous in events where previous.id != event.id {
            for song in previous.requestSongs where !song.artist.isEmpty && !song.title.isEmpty {
                let id = song.id.uuidString
                guard !previous.autoMatchedRequestIDs.contains(id), previous.substituteNames[id] == nil,
                      let path = previous.selectedTrackPaths[id] else { continue }
                pathsBySong[RequestParser.stableKey(song), default: []].insert(path)
            }
        }
        let tracksByPath = Dictionary(indexedTracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        return Dictionary(uniqueKeysWithValues: event.requestSongs.compactMap { song in
            guard let paths = pathsBySong[RequestParser.stableKey(song)], paths.count == 1,
                  let path = paths.first, let track = tracksByPath[path] else { return nil }
            return (song.id, track)
        })
    }

    /// Use the queue before saving the choice. Wrap so earlier requests stay reachable.
    static func next(after requestID: RequestedSong.ID, in queue: [RequestedSong]) -> RequestedSong.ID? {
        guard let index = queue.firstIndex(where: { $0.id == requestID }) else { return queue.first?.id }
        return queue.dropFirst(index + 1).first?.id ?? queue.prefix(index).first?.id
    }
}
