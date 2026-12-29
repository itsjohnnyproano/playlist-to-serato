import XCTest
@testable import Setlist

final class M3UPlaylistTests: XCTestCase {
    func testExportsSelectedTracksInOrderAcrossDrives() throws {
        let songs = (0..<3).map { RequestedSong(artist: "Artist", title: "Song \($0)") }
        var event = SetlistEvent(name: "Test", requestSongs: songs)
        event.selectedTrackPaths[songs[0].id.uuidString] = "/Users/DJ/Music/Beyoncé.mp3"
        event.selectedTrackPaths[songs[2].id.uuidString] = "/Volumes/USB Disk/Music/Track.mp3"
        XCTAssertEqual(String(decoding: try M3UPlaylist.encode(event: event), as: UTF8.self),
                       "#EXTM3U\n/Users/DJ/Music/Beyoncé.mp3\n/Volumes/USB Disk/Music/Track.mp3\n")
    }

    func testRejectsEmptyOrUnrepresentablePaths() {
        let song = RequestedSong(artist: "A", title: "B")
        var event = SetlistEvent(name: "Test", requestSongs: [song])
        XCTAssertThrowsError(try M3UPlaylist.encode(event: event))
        event.selectedTrackPaths[song.id.uuidString] = "/Music/line\nbreak.mp3"
        XCTAssertThrowsError(try M3UPlaylist.encode(event: event))
    }

    func testNormalizesSystemTemporaryFolderAlias() throws {
        let song = RequestedSong(artist: "A", title: "B")
        var event = SetlistEvent(name: "Test", requestSongs: [song])
        let path = "/private/tmp/Test Song.mp3"
        event.selectedTrackPaths[song.id.uuidString] = path
        let expected = URL(fileURLWithPath: path).standardizedFileURL.path
        XCTAssertEqual(String(decoding: try M3UPlaylist.encode(event: event), as: UTF8.self), "#EXTM3U\n\(expected)\n")
    }
}
