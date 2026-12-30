import XCTest
@testable import Setlist

final class MatchReviewQueueTests: XCTestCase {
    func testUnresolvedKeepsRequestOrderAndExcludesBothKindsOfSelections() {
        let requests = (1...4).map { RequestedSong(artist: "Fixture", title: "Request \($0)") }
        var event = SetlistEvent(name: "Review", requestSongs: requests)
        let automatic = requests[0].id.uuidString
        event.selectedTrackPaths[automatic] = "/Fixture/Automatic.wav"
        event.autoMatchedRequestIDs.insert(automatic)
        event.selectedTrackPaths[requests[2].id.uuidString] = "/Fixture/Manual.wav"

        XCTAssertEqual(MatchReviewQueue.unresolved(in: event).map(\.id), [requests[1].id, requests[3].id])
    }

    func testChoosingAVersionAdvancesWrapsAndFinishes() {
        let requests = (1...3).map { RequestedSong(artist: "Fixture", title: "Request \($0)") }
        XCTAssertEqual(MatchReviewQueue.next(after: requests[1].id, in: requests), requests[2].id)
        XCTAssertEqual(MatchReviewQueue.next(after: requests[2].id, in: requests), requests[0].id)
        XCTAssertNil(MatchReviewQueue.next(after: requests[2].id, in: [requests[2]]))
    }

    func testPreviousChoiceUsesManualVersionsForTheSameSong() {
        let old = RequestedSong(artist: "Fixture", title: "Réfrain")
        let current = RequestedSong(artist: "fixture", title: "  Refrain  ")
        let other = RequestedSong(artist: "Another Artist", title: "Refrain")
        let event = SetlistEvent(name: "New", requestSongs: [current, other])
        let track = LocalTrack(path: "/Fixture/Refrain Clean.wav", artist: "Fixture", title: "Refrain Clean", fileType: "WAV", duration: nil, sourceFolder: "Fixture")
        var previous = SetlistEvent(name: "Old", requestSongs: [old], selectedTrackPaths: [old.id.uuidString: track.path])

        XCTAssertEqual(MatchReviewQueue.previousChoices(for: event, in: [previous], indexedTracks: [track]), [current.id: track])
        XCTAssertTrue(MatchReviewQueue.previousChoices(for: event, in: [previous], indexedTracks: []).isEmpty)
        let different = SetlistEvent(name: "Another event", requestSongs: [old], selectedTrackPaths: [old.id.uuidString: "/Fixture/Other.wav"])
        XCTAssertTrue(MatchReviewQueue.previousChoices(for: event, in: [previous, different], indexedTracks: [track]).isEmpty)

        previous.autoMatchedRequestIDs.insert(old.id.uuidString)
        XCTAssertTrue(MatchReviewQueue.previousChoices(for: event, in: [previous], indexedTracks: [track]).isEmpty)
        previous.autoMatchedRequestIDs.removeAll()
        previous.substituteNames[old.id.uuidString] = "A different song"
        XCTAssertTrue(MatchReviewQueue.previousChoices(for: event, in: [previous], indexedTracks: [track]).isEmpty)
    }
}
