enum MatchReviewQueue {
    static func unresolved(in event: SetlistEvent) -> [RequestedSong] {
        event.requestSongs.filter { event.selectedTrackPaths[$0.id.uuidString] == nil }
    }

    /// Use the queue before saving the choice. Wrap so earlier requests stay reachable.
    static func next(after requestID: RequestedSong.ID, in queue: [RequestedSong]) -> RequestedSong.ID? {
        guard let index = queue.firstIndex(where: { $0.id == requestID }) else { return queue.first?.id }
        return queue.dropFirst(index + 1).first?.id ?? queue.prefix(index).first?.id
    }
}
