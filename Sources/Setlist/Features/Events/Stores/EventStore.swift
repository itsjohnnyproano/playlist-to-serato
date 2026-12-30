import Foundation

@MainActor
final class EventStore: ObservableObject {
    @Published private(set) var events: [SetlistEvent] = []

    init() {
        events = (try? LocalStorage.load([SetlistEvent].self, named: "events.json")) ?? []
    }

    func save(_ event: SetlistEvent) throws {
        var updatedEvents = events
        if let index = updatedEvents.firstIndex(where: { $0.id == event.id }) {
            updatedEvents[index] = event
        } else {
            updatedEvents.insert(event, at: 0)
        }
        try LocalStorage.save(updatedEvents, named: "events.json")
        events = updatedEvents
    }

    func delete(_ event: SetlistEvent) throws {
        let updatedEvents = events.filter { $0.id != event.id }
        try LocalStorage.save(updatedEvents, named: "events.json")
        events = updatedEvents
    }

    func selectTrack(eventID: SetlistEvent.ID, requestID: RequestedSong.ID, trackPath: String, substituteName: String? = nil) throws {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        var event = events[index]
        event.selectedTrackPaths[requestID.uuidString] = trackPath
        event.substituteNames[requestID.uuidString] = substituteName
        event.autoMatchedRequestIDs.remove(requestID.uuidString)
        try save(event)
    }

    func autoSelectTrack(eventID: SetlistEvent.ID, requestID: RequestedSong.ID, trackPath: String) throws {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        var event = events[index]
        let key = requestID.uuidString
        // Preserve a DJ's manual decision, but allow a prior automatic decision
        // to be replaced when the matching engine improves or the index changes.
        guard event.selectedTrackPaths[key] == nil || event.autoMatchedRequestIDs.contains(key) else { return }
        event.selectedTrackPaths[key] = trackPath
        event.autoMatchedRequestIDs.insert(key)
        try save(event)
    }

    func clearAutomaticSelection(eventID: SetlistEvent.ID, requestID: RequestedSong.ID) throws {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        var event = events[index]
        let key = requestID.uuidString
        guard event.autoMatchedRequestIDs.contains(key) else { return }
        event.selectedTrackPaths.removeValue(forKey: key)
        event.autoMatchedRequestIDs.remove(key)
        try save(event)
    }

    func clearTrackSelection(eventID: SetlistEvent.ID, requestID: RequestedSong.ID) throws {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        var event = events[index]
        event.selectedTrackPaths.removeValue(forKey: requestID.uuidString)
        event.substituteNames.removeValue(forKey: requestID.uuidString)
        event.autoMatchedRequestIDs.remove(requestID.uuidString)
        try save(event)
    }

    func dismissFromSongsToFind(eventID: SetlistEvent.ID, requestID: RequestedSong.ID) throws {
        let key = requestID.uuidString
        guard var event = events.first(where: { $0.id == eventID }),
              event.requestsToFind.contains(key),
              event.dismissedSongsToFind.insert(key).inserted else { return }
        try save(event)
    }

    func restoreToSongsToFind(eventID: SetlistEvent.ID, requestID: RequestedSong.ID) throws {
        let key = requestID.uuidString
        guard var event = events.first(where: { $0.id == eventID }),
              event.selectedTrackPaths[key] == nil,
              event.dismissedSongsToFind.remove(key) != nil else { return }
        event.requestsToFind.insert(key)
        try save(event)
    }

    func saveDownloadedVersions(_ paths: [String], eventID: SetlistEvent.ID, requestID: RequestedSong.ID) throws {
        guard var event = events.first(where: { $0.id == eventID }),
              event.requestSongs.contains(where: { $0.id == requestID }) else { return }
        let key = requestID.uuidString
        var existing = event.downloadedVersions[key] ?? []
        var seen = Set(existing)
        existing.append(contentsOf: paths.filter { seen.insert($0).inserted })
        event.downloadedVersions[key] = existing
        event.requestsToFind.insert(key)
        try save(event)
    }

    /// Applies every automatic decision from one matching pass in a single
    /// atomic disk write. Manual DJ selections always remain untouched.
    func reconcileAutomaticSelections(eventID: SetlistEvent.ID, requestIDs: [RequestedSong.ID], selections: [String: String], requestsWithoutSuggestions: Set<String>? = nil) throws {
        guard let index = events.firstIndex(where: { $0.id == eventID }) else { return }
        var event = events[index]
        var changed = false
        if let requestsWithoutSuggestions {
            let queued = requestsWithoutSuggestions.union(event.downloadedVersions.keys)
            changed = queued != event.requestsToFind
            event.requestsToFind = queued
        }

        for requestID in requestIDs {
            let key = requestID.uuidString
            guard event.selectedTrackPaths[key] == nil || event.autoMatchedRequestIDs.contains(key) else { continue }

            if let trackPath = selections[key] {
                if event.selectedTrackPaths[key] != trackPath || !event.autoMatchedRequestIDs.contains(key) {
                    event.selectedTrackPaths[key] = trackPath
                    event.autoMatchedRequestIDs.insert(key)
                    changed = true
                }
            } else if event.autoMatchedRequestIDs.contains(key) {
                event.selectedTrackPaths.removeValue(forKey: key)
                event.autoMatchedRequestIDs.remove(key)
                changed = true
            }
        }

        if changed { try save(event) }
    }
}
