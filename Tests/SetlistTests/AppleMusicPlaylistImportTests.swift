import XCTest
@testable import Setlist

final class AppleMusicPlaylistImportTests: XCTestCase {
    func testParsesSharedPlaylistLinksAndRejectsNonPlaylistLinks() throws {
        let link = try AppleMusicPlaylistLink(" https://music.apple.com/gb/playlist/wedding/pl.u-abc_DEF?l=en \n")
        XCTAssertEqual(link.storefront, "gb")
        XCTAssertEqual(link.id, "pl.u-abc_DEF")
        XCTAssertNil(try AppleMusicPlaylistLink("https://music.apple.com/playlist/pl.example").storefront)

        for invalid in [
            "https://music.apple.com/us/album/demo/123",
            "https://music.apple.com.example.com/us/playlist/demo/pl.example",
            "https://music.apple.com/us/playlist/demo/pl.foo%2Ftracks",
            "http://music.apple.com/us/playlist/demo/pl.example",
            "https://music.apple.com/us/playlist/demo/missing"
        ] {
            XCTAssertThrowsError(try AppleMusicPlaylistLink(invalid), invalid)
        }
    }

    func testAlbumLinksHaveASpecificError() {
        XCTAssertThrowsError(try AppleMusicPlaylistLink("https://music.apple.com/us/album/example/123")) {
            guard case AppleMusicPlaylistImport.ImportError.albumLink = $0 else {
                return XCTFail("Expected an album link error, got \($0)")
            }
        }
    }

    func testSavedImportSourcesRoundTripAndLegacyEventsStillDecode() throws {
        for source in [EventImportSource.appleMusic(playlist: "Party Mix"), .csv(filename: "requests.csv"), .pastedText] {
            let event = SetlistEvent(name: "Reception", importSource: source)
            let data = try JSONEncoder().encode(event)
            XCTAssertEqual(try JSONDecoder().decode(SetlistEvent.self, from: data).importSource, source)
        }

        let data = try JSONEncoder().encode(SetlistEvent(name: "Reception"))
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(try JSONDecoder().decode(SetlistEvent.self, from: data).importSource)
        legacy["appleMusicPlaylistName"] = "Party Mix"
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        XCTAssertEqual(try JSONDecoder().decode(SetlistEvent.self, from: legacyData).importSource, .appleMusic(playlist: "Party Mix"))
    }

    func testLoadsAllPagesInPlaylistOrderAndKeepsRepeatedSongs() async throws {
        let link = try AppleMusicPlaylistLink("https://music.apple.com/gb/playlist/demo/pl.example")
        let preview = try await AppleMusicPlaylistImport.fetch(link, storefront: "gb") { url in
            XCTAssertEqual(url.host, "api.music.apple.com")
            switch (url.path, url.query) {
            case ("/v1/catalog/gb/playlists/pl.example", "include=tracks"):
                return Data("""
                    {"data":[{"attributes":{"name":"Reception"},"relationships":{"tracks":{
                      "data":[{"type":"songs","attributes":{"name":"First","artistName":"Artist"}},
                              {"type":"music-videos","attributes":{"name":"Video"}}],
                      "next":"/v1/catalog/gb/playlists/pl.example/tracks?offset=2"
                    }}}]}
                    """.utf8)
            case ("/v1/catalog/gb/playlists/pl.example/tracks", "offset=2"):
                return Data("""
                    {"data":[{"type":"songs","attributes":{"name":"Second","artistName":"Second Artist"}},
                             {"type":"songs","attributes":{"name":"First","artistName":"Artist"}},
                             {"type":"songs"}]}
                    """.utf8)
            default:
                XCTFail("Unexpected playlist request \(url)")
                return Data()
            }
        }
        XCTAssertEqual(preview.name, "Reception")
        XCTAssertEqual(preview.songs.map(\.title), ["First", "Second", "First"])
        XCTAssertEqual(preview.songs.map(\.artist), ["Artist", "Second Artist", "Artist"])
        XCTAssertEqual(preview.skippedTracks, 2)
    }

    func testFetchesTrackRelationshipWhenMissingAndReportsEmptyPlaylist() async throws {
        let link = try AppleMusicPlaylistLink("https://music.apple.com/us/playlist/demo/pl.example")
        do {
            _ = try await AppleMusicPlaylistImport.fetch(link, storefront: "us") { url in
                if url.path.hasSuffix("/tracks") { return Data(#"{"data":[]}"#.utf8) }
                return Data(#"{"data":[{"attributes":{"name":"Empty"}}]}"#.utf8)
            }
            XCTFail("An empty playlist should fail")
        } catch AppleMusicPlaylistImport.ImportError.noSongs {
            // Expected.
        }
    }

    func testRejectsPaginationOutsideThePlaylistTracksEndpoint() async throws {
        let link = try AppleMusicPlaylistLink("https://music.apple.com/us/playlist/demo/pl.example")
        for invalid in [
            "https://example.com/v1/catalog/us/playlists/pl.example/tracks?offset=1",
            "/v1/catalog/us/playlists/pl.other/tracks?offset=1"
        ] {
            do {
                _ = try await AppleMusicPlaylistImport.fetch(link, storefront: "us") { url in
                    XCTAssertFalse(url.path.hasSuffix("/tracks"))
                    return Data("""
                        {"data":[{"attributes":{"name":"Demo"},"relationships":{"tracks":{
                          "data":[{"type":"songs","attributes":{"name":"First","artistName":"Artist"}}],
                          "next":"\(invalid)"
                        }}}]}
                        """.utf8)
                }
                XCTFail("An invalid next page should fail")
            } catch AppleMusicPlaylistImport.ImportError.invalidResponse {
                // Expected.
            }
        }
    }
}
