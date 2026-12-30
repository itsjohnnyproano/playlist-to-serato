import XCTest
@testable import Setlist

final class MatchCatalogSearchTests: XCTestCase {
    func testManualSearchFindsOtherVersionsByMetadataOrFilename() throws {
        let remix = makeTrack(filename: "Late Night Extended Remix.wav", artist: "Café Azul", title: "After Hours")
        let original = makeTrack(filename: "After Hours Original.wav", artist: "Café Azul", title: "After Hours")
        let otherSong = makeTrack(filename: "Morning Remix.wav", artist: "Café Azul", title: "Morning")
        let cover = makeTrack(filename: "After Hours Remix.wav", artist: "Another DJ", title: "After Hours")
        let catalog = MatchCatalog(tracks: [remix, original, otherSong, cover])

        let search = try catalog.search("REMIX cafe")
        XCTAssertEqual(search.results.map(\.track.id), [remix.id, otherSong.id])
        XCTAssertTrue(search.results[0].versionLabels.contains("extended"))
        XCTAssertEqual(try catalog.search("another DJ").results.map(\.track.id), [cover.id])
        XCTAssertTrue(try catalog.search("   ").results.isEmpty)
    }

    func testVersionActionRequiresSongAndArtistEvidence() {
        let tracks = [
            makeTrack(filename: "Mi Gente Intro.wav", artist: "J Balvin", title: "Mi Gente (Intro)"),
            makeTrack(filename: "Mi Gente Cover.wav", artist: "Another Artist", title: "Mi Gente"),
            makeTrack(filename: "Other Song.wav", artist: "J Balvin", title: "Other Song")
        ]
        let documents = MatchCatalog(tracks: tracks).documents
        let request = RequestedSong(artist: "J Balvin", title: "Mi Gente")
        let pasted = RequestedSong(artist: "", title: "2 ⭐ Mi Gente J Balvin")
        let ambiguous = RequestedSong(artist: "", title: "Mi Gente")

        XCTAssertEqual(documents.map { MatchCatalog.verifiesSameSong($0, for: request) }, [true, false, false])
        XCTAssertEqual(documents.map { MatchCatalog.verifiesSameSong($0, for: pasted) }, [true, false, false])
        XCTAssertFalse(MatchCatalog.verifiesSameSong(documents[0], for: ambiguous))
    }

    func testVersionActionPreservesNumberedPartsAndTitleQualifiers() {
        let tracks = [
            makeTrack(filename: "Part 1 Intro.wav", artist: "Fixture", title: "Night Drive (Part 1) [Intro Edit]"),
            makeTrack(filename: "Part 2.wav", artist: "Fixture", title: "Night Drive (Part 2)"),
            makeTrack(filename: "Reprise.wav", artist: "Fixture", title: "Night Drive (Reprise)"),
            makeTrack(filename: "Plain.wav", artist: "Fixture", title: "Night Drive")
        ]
        let documents = MatchCatalog(tracks: tracks).documents
        let request = RequestedSong(artist: "Fixture", title: "Night Drive (Part 1)")
        let pasted = RequestedSong(artist: "", title: "1. Night Drive (Part 1) Fixture")

        XCTAssertEqual(documents.map { MatchCatalog.verifiesSameSong($0, for: request) }, [true, false, false, false])
        XCTAssertEqual(documents.map { MatchCatalog.verifiesSameSong($0, for: pasted) }, [true, false, false, false])
    }

    func testSavedSubstituteKeepsOriginalRequestAndExportsChosenPath() throws {
        let request = RequestedSong(artist: "Fixture Artist", title: "Original")
        let key = request.id.uuidString
        let event = SetlistEvent(
            name: "Fixture Event",
            requestSongs: [request],
            selectedTrackPaths: [key: "/Fixture/Substitute.wav"],
            substituteNames: [key: "Substitute — Another Artist"]
        )
        let saved = try JSONDecoder().decode(SetlistEvent.self, from: JSONEncoder().encode(event))

        XCTAssertEqual(saved.requestSongs, [request])
        XCTAssertEqual(saved.substituteNames[key], "Substitute — Another Artist")
        XCTAssertTrue(String(decoding: try M3UPlaylist.encode(event: saved), as: UTF8.self).contains("/Fixture/Substitute.wav"))
    }

    func testManualSearchReportsWhenMoreResultsExist() throws {
        let tracks = (1...3).map { makeTrack(filename: "Song Edit \($0).wav", artist: "DJ", title: "Song (Edit \($0))") }
        let catalog = MatchCatalog(tracks: tracks)

        let limited = try catalog.search("edit", limit: 2)

        XCTAssertEqual(limited.results.map(\.track.id), Array(tracks.prefix(2)).map(\.id))
        XCTAssertTrue(limited.hasMore)
        XCTAssertFalse(try catalog.search("edit", limit: 3).hasMore)
    }

    private func makeTrack(filename: String, artist: String, title: String) -> LocalTrack {
        LocalTrack(path: "/Fixture/\(filename)", artist: artist, title: title, fileType: "WAV", duration: nil, sourceFolder: "Fixture")
    }
}
