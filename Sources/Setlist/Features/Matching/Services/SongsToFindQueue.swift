import Foundation

enum SongsToFindQueue {
    struct Request: Identifiable, Hashable {
        let eventID: SetlistEvent.ID
        let eventName: String
        let eventDate: Date?
        let song: RequestedSong

        struct ID: Hashable {
            let eventID: SetlistEvent.ID
            let requestID: RequestedSong.ID
        }

        var id: ID { ID(eventID: eventID, requestID: song.id) }
    }

    struct Group: Identifiable {
        let id: String
        let requests: [Request]
        let versions: [LocalTrack]
    }

    enum SortOrder: String, CaseIterable {
        case soonestEvent, artist, songTitle

        var title: String {
            switch self {
            case .soonestEvent: "Soonest event"
            case .artist: "Artist"
            case .songTitle: "Song title"
            }
        }
    }

    struct Row: Identifiable {
        let request: Request
        let versions: [LocalTrack]
        var id: Request.ID { request.id }
    }

    static func rows(events: [SetlistEvent], indexedTracks: [String: LocalTrack], sort: SortOrder,
                     today: Date = Calendar.current.startOfDay(for: .now)) -> [Row] {
        let groups = groups(events: events, indexedTracks: indexedTracks)
        let rows = groups.flatMap { group in
            group.requests.map { Row(request: $0, versions: group.versions) }
        }
        let eventOrder = Dictionary(uniqueKeysWithValues: events.enumerated().map { ($0.element.id, $0.offset) })
        return rows.sorted { lhs, rhs in
            let left = lhs.request
            let right = rhs.request
            if sort == .soonestEvent {
                let leftDate = left.eventDate
                let rightDate = right.eventDate
                if left.eventID != right.eventID {
                    let leftRank = dateRank(leftDate, today: today)
                    let rightRank = dateRank(rightDate, today: today)
                    if leftRank != rightRank { return leftRank < rightRank }
                    if let leftDate, let rightDate, leftDate != rightDate {
                        return leftRank == 0 ? leftDate < rightDate : leftDate > rightDate
                    }
                    return eventOrder[left.eventID, default: 0] < eventOrder[right.eventID, default: 0]
                }
                if lhs.versions.isEmpty != rhs.versions.isEmpty { return !lhs.versions.isEmpty }
            }
            let fields = sort == .artist
                ? [(left.song.artist, right.song.artist), (left.song.title, right.song.title)]
                : [(left.song.title, right.song.title), (left.song.artist, right.song.artist)]
            for (first, second) in fields {
                let comparison = first.localizedStandardCompare(second)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            }
            return eventOrder[left.eventID, default: 0] < eventOrder[right.eventID, default: 0]
        }
    }

    // Upcoming events come first. Undated events are still actionable, while
    // past events remain available for revisiting older requests.
    private static func dateRank(_ date: Date?, today: Date) -> Int {
        guard let date else { return 1 }
        return date >= today ? 0 : 2
    }

    static func groups(events: [SetlistEvent], indexedTracks: [String: LocalTrack]) -> [Group] {
        let requests = events.flatMap { event in
            MatchReviewQueue.unresolved(in: event).compactMap { song -> Request? in
                let key = song.id.uuidString
                guard event.requestsToFind.contains(key), !event.dismissedSongsToFind.contains(key) else { return nil }
                return Request(eventID: event.id, eventName: event.name, eventDate: event.date, song: song)
            }
        }
        let paths = downloadedPaths(in: events)
        return Dictionary(grouping: requests, by: { RequestParser.stableKey($0.song) }).map { key, requests in
            Group(id: key, requests: requests, versions: (paths[key] ?? []).compactMap { indexedTracks[$0] })
        }
    }

    static func downloadedPaths(in events: [SetlistEvent]) -> [String: [String]] {
        var paths: [String: [String]] = [:]
        var seen: [String: Set<String>] = [:]
        for event in events where !event.downloadedVersions.isEmpty {
            for song in event.requestSongs {
                let key = RequestParser.stableKey(song)
                for path in event.downloadedVersions[song.id.uuidString] ?? [] {
                    if seen[key, default: []].insert(path).inserted {
                        paths[key, default: []].append(path)
                    }
                }
            }
        }
        return paths
    }
}
