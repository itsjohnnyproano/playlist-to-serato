import XCTest
@testable import Setlist

final class SongsToFindQueueTests: XCTestCase {
    func testGroupsCheckedRequestsAndSharesBothVersionsWithoutAssigningThem() throws {
        let first = RequestedSong(artist: "Fixture", title: "Refrain")
        let second = RequestedSong(artist: "fixture", title: "Réfrain")
        let needsVersion = RequestedSong(artist: "Fixture", title: "Another song")
        let original = track("Original")
        let remix = track("Remix")
        var firstEvent = SetlistEvent(
            name: "First", requestSongs: [first, needsVersion],
            requestsToFind: [first.id.uuidString],
            downloadedVersions: [first.id.uuidString: [original.path, remix.path]]
        )
        let secondEvent = SetlistEvent(name: "Second", requestSongs: [second], requestsToFind: [second.id.uuidString])

        let reopened = try JSONDecoder().decode(SetlistEvent.self, from: JSONEncoder().encode(firstEvent))
        var groups = SongsToFindQueue.groups(events: [reopened, secondEvent], indexedTracks: [original.path: original, remix.path: remix])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.requests.map(\.eventID), [firstEvent.id, secondEvent.id])
        XCTAssertEqual(groups.first?.versions, [original, remix])
        XCTAssertTrue(reopened.selectedTrackPaths.isEmpty)

        firstEvent.selectedTrackPaths[first.id.uuidString] = remix.path
        groups = SongsToFindQueue.groups(events: [firstEvent, secondEvent], indexedTracks: [original.path: original])
        XCTAssertEqual(groups.first?.requests.map(\.eventID), [secondEvent.id])
        XCTAssertEqual(groups.first?.versions, [original])
        XCTAssertTrue(secondEvent.selectedTrackPaths.isEmpty)
    }

    func testDismissedRequestStaysOffQueueAfterReloadAndLibraryCheck() throws {
        let first = RequestedSong(artist: "Fixture", title: "Refrain")
        let second = RequestedSong(artist: "Fixture", title: "Refrain")
        let version = track("Remix")
        let event = SetlistEvent(
            name: "First", requestSongs: [first],
            requestsToFind: [first.id.uuidString],
            dismissedSongsToFind: [first.id.uuidString],
            downloadedVersions: [first.id.uuidString: [version.path]]
        )
        var reopened = try JSONDecoder().decode(SetlistEvent.self, from: JSONEncoder().encode(event))
        reopened.requestsToFind = [first.id.uuidString]
        let other = SetlistEvent(name: "Second", requestSongs: [second], requestsToFind: [second.id.uuidString])

        let groups = SongsToFindQueue.groups(events: [reopened, other], indexedTracks: [version.path: version])
        XCTAssertEqual(groups.first?.requests.map(\.eventID), [other.id])
        XCTAssertEqual(groups.first?.versions, [version])
        XCTAssertEqual(reopened.requestSongs, [first])
    }

    func testSortModesOrderIndividualEventRequestsAndPrioritizeReadyVersions() {
        let titleFirst = RequestedSong(artist: "Zulu", title: "A Song")
        let artistFirst = RequestedSong(artist: "Alpha", title: "Z Song")
        let repeatSong = RequestedSong(artist: "Alpha", title: "Z Song")
        let undatedSong = RequestedSong(artist: "Middle", title: "Middle Song")
        let pastSong = RequestedSong(artist: "Past", title: "Past Song")
        let version = track("Original")
        let today = Date(timeIntervalSince1970: 10_000)
        let soon = SetlistEvent(
            name: "Soon", date: today, requestSongs: [titleFirst, artistFirst],
            requestsToFind: [titleFirst.id.uuidString, artistFirst.id.uuidString],
            downloadedVersions: [artistFirst.id.uuidString: [version.path]]
        )
        let later = SetlistEvent(name: "Later", date: today.addingTimeInterval(100), requestSongs: [repeatSong],
                                 requestsToFind: [repeatSong.id.uuidString])
        let undated = SetlistEvent(name: "Undated", requestSongs: [undatedSong], requestsToFind: [undatedSong.id.uuidString])
        let past = SetlistEvent(name: "Past", date: today.addingTimeInterval(-100), requestSongs: [pastSong],
                                requestsToFind: [pastSong.id.uuidString])
        let events = [later, past, undated, soon]

        func order(_ sort: SongsToFindQueue.SortOrder) -> [UUID] {
            SongsToFindQueue.rows(events: events, indexedTracks: [version.path: version], sort: sort, today: today)
                .map(\.request.song.id)
        }

        XCTAssertEqual(order(.soonestEvent), [artistFirst, titleFirst, repeatSong, undatedSong, pastSong].map(\.id))
        XCTAssertEqual(order(.artist), [repeatSong, artistFirst, undatedSong, pastSong, titleFirst].map(\.id))
        XCTAssertEqual(order(.songTitle), [titleFirst, undatedSong, pastSong, repeatSong, artistFirst].map(\.id))
    }

    private func track(_ version: String) -> LocalTrack {
        LocalTrack(path: "/Fixture/\(version).wav", artist: "Fixture", title: version, fileType: "WAV", duration: nil, sourceFolder: "Fixture")
    }
}
