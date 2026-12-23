import Foundation
import XCTest
@testable import Setlist

final class SeratoCrateTests: XCTestCase {
    func testWritesSelectedPathsInRequestOrderToTemporaryCrate() throws {
        let songs = (0..<5).map { RequestedSong(artist: "Artist", title: "Song \($0)") }
        var event = SetlistEvent(name: "Test", requestSongs: songs)
        for (index, song) in songs.prefix(4).enumerated() {
            event.selectedTrackPaths[song.id.uuidString] = "/Users/DJ/Music/Song \(index).mp3"
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Wedding Test.crate")
        try SeratoCrate.encode(event: event).write(to: file, options: .withoutOverwriting)
        let records = try parse(Data(contentsOf: file))
        XCTAssertEqual(records.map(\.0), ["vrsn", "otrk", "otrk", "otrk", "otrk"])
        XCTAssertEqual(String(data: records[0].1, encoding: .utf16BigEndian), "1.0/Serato ScratchLive Crate")
        for index in 0..<4 {
            let nested = try parse(records[index + 1].1)
            XCTAssertEqual(nested.first?.0, "ptrk")
            XCTAssertEqual(nested.first.flatMap { String(data: $0.1, encoding: .utf16BigEndian) }, "Users/DJ/Music/Song \(index).mp3")
        }
        XCTAssertThrowsError(try SeratoCrate.encode(event: event).write(to: file, options: .withoutOverwriting))
    }

    func testRejectsEmptyAndExternalDriveSelections() throws {
        let song = RequestedSong(artist: "A", title: "B")
        var event = SetlistEvent(name: "Test", requestSongs: [song])
        XCTAssertThrowsError(try SeratoCrate.encode(event: event))
        event.selectedTrackPaths[song.id.uuidString] = "/Volumes/Drive/song.mp3"
        XCTAssertThrowsError(try SeratoCrate.encode(event: event))
    }

    func testSavedWeddingEventInTemporaryDirectoryWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["SETLIST_TEST_EVENTS_PATH"] else {
            throw XCTSkip("Real event verification is explicitly enabled locally.")
        }
        let events = try JSONDecoder.setlist.decode([SetlistEvent].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let event = try XCTUnwrap(events.first { $0.name == "Wedding Test" })
        let paths = event.requestSongs.compactMap { event.selectedTrackPaths[$0.id.uuidString] }
        XCTAssertEqual(paths.count, 4)
        XCTAssertEqual(event.requestSongs.count - paths.count, 1)
        for path in paths { XCTAssertTrue(FileManager.default.fileExists(atPath: path), "A selected test file is unavailable") }

        let crate = try SeratoCrate.createTemporaryTestCrate(event: event)
        defer { try? FileManager.default.removeItem(at: crate.deletingLastPathComponent()) }
        let records = try parse(Data(contentsOf: crate))
        XCTAssertEqual(records.filter { $0.0 == "otrk" }.count, 4)
        let decodedPaths = try records.filter { $0.0 == "otrk" }.map { record in
            try XCTUnwrap(parse(record.1).first.flatMap { String(data: $0.1, encoding: .utf16BigEndian) })
        }
        XCTAssertEqual(decodedPaths, paths.map { String($0.dropFirst()) })
    }

    private func parse(_ data: Data) throws -> [(String, Data)] {
        var records: [(String, Data)] = []
        var offset = 0
        while offset < data.count {
            guard offset + 8 <= data.count else { throw ParseError.invalid }
            let tag = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let length = data[(offset + 4)..<(offset + 8)].reduce(0) { ($0 << 8) | Int($1) }
            offset += 8
            guard length <= data.count - offset else { throw ParseError.invalid }
            records.append((tag, data.subdata(in: offset..<(offset + length))))
            offset += length
        }
        return records
    }

    private enum ParseError: Error { case invalid }
}
