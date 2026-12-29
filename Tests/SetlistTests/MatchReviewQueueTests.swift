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
}
