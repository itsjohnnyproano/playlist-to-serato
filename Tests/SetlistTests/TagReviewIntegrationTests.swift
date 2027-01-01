import AVFoundation
import Foundation
import SQLite3
import XCTest
@testable import Setlist

final class TagReviewIntegrationTests: XCTestCase {
    func testCrateReaderResolvesPrimaryAndExternalPaths() throws {
        let primary = URL(fileURLWithPath: "/")
        let external = URL(fileURLWithPath: "/Volumes/Fixture")
        for (path, root) in [("/Users/DJ/Music/Example.mp3", primary), ("/Volumes/Fixture/Music/Example.mp3", external)] {
            let data = try SeratoCrate.encodePaths([path], volumeRoot: root)
            XCTAssertEqual(try SeratoLibraryReader.trackPaths(in: data, pathTag: "ptrk", root: root), [path])
            XCTAssertThrowsError(try SeratoLibraryReader.trackPaths(in: data.dropLast(), pathTag: "ptrk", root: root))
        }
    }

    func testReadsSeratoDatabaseCratesMembershipAndGenres() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("root.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        let setup = """
            CREATE TABLE container (id INTEGER, name TEXT, parent_id INTEGER, type INTEGER, list_order INTEGER, space_id INTEGER);
            CREATE TABLE asset (id INTEGER, portable_id TEXT, genre TEXT, name TEXT, artist TEXT, year TEXT, bpm REAL, length_ms INTEGER);
            CREATE TABLE container_asset (id INTEGER PRIMARY KEY, container_id INTEGER, space_asset_id INTEGER, list_order INTEGER);
            CREATE TABLE space_asset (id INTEGER, asset_id INTEGER, space_id INTEGER);
            INSERT INTO container VALUES (1, 'Serato Library root', NULL, 0, 0, 5), (2, 'Parent', 1, 1, 1, 5), (3, 'Child', 2, 2, 0, 5), (4, 'Alphabetically First', 1, 1, 2, 5), (7, 'Studio root', NULL, 0, 0, 6), (8, 'Samples', 7, 1, 0, 6);
            INSERT INTO asset VALUES (5, 'Users/DJ/Music/Example.mp3', 'My Custom Genre', 'Example', 'Test Artist', '2004', 120.0, 180000);
            INSERT INTO space_asset VALUES (6, 5, 5);
            INSERT INTO container_asset VALUES (1, 3, 6, 0);
            """
        let setupStatus = sqlite3_exec(db, setup, nil, nil, nil)
        sqlite3_close(db)
        XCTAssertEqual(setupStatus, SQLITE_OK)
        let original = try Data(contentsOf: file)
        let library = try SeratoLibraryReader.readDatabase(file)
        let crate = try XCTUnwrap(library.crates.first { $0.components == ["Parent", "Child"] })
        XCTAssertEqual(library.crates.map(\.components), [["Parent"], ["Parent", "Child"], ["Alphabetically First"]])
        XCTAssertTrue(crate.isSmart)
        XCTAssertEqual(crate.paths, ["/Users/DJ/Music/Example.mp3"])
        XCTAssertEqual(library.genres, ["My Custom Genre"])
        XCTAssertFalse(library.isOutsideImportedLibrary("/Users/DJ/Music/Example.mp3"))
        XCTAssertTrue(library.isOutsideImportedLibrary("/Users/DJ/Music/Other.mp3"))
        XCTAssertFalse(library.isOutsideImportedLibrary("/Volumes/Offline/Music/Other.mp3"))
        XCTAssertEqual(try Data(contentsOf: file), original)

        let master = folder.appendingPathComponent("master.sqlite")
        try FileManager.default.copyItem(at: file, to: master)
        XCTAssertEqual(sqlite3_open(master.path, &db), SQLITE_OK)
        let migrationStatus = sqlite3_exec(db, """
            PRAGMA journal_mode = WAL;
            DROP TABLE container_asset;
            CREATE TABLE container_asset (id INTEGER PRIMARY KEY, location_container_id INTEGER, asset_id INTEGER, list_order INTEGER);
            CREATE TABLE location_container (id INTEGER PRIMARY KEY, container_id INTEGER);
            INSERT INTO location_container VALUES (55, 3);
            INSERT INTO asset VALUES (7, 'streaming://apple_music/123', '', 'Stream title', '', '', NULL, NULL);
            INSERT INTO container_asset VALUES (1, 55, 5, 2), (2, 55, 7, 1);
            """, nil, nil, nil)
        defer { sqlite3_close(db) }
        XCTAssertEqual(migrationStatus, SQLITE_OK)
        let firstRead = try SeratoLibraryReader.readDatabase(master)
        XCTAssertEqual(firstRead.crates[1].paths, crate.paths)
        XCTAssertEqual(firstRead.references(for: "Parent"), ["streaming://apple_music/123", "/Users/DJ/Music/Example.mp3"])
        XCTAssertEqual(firstRead.trackDetails["streaming://apple_music/123"]?.title, "Stream title")

        XCTAssertEqual(sqlite3_exec(db, """
            BEGIN;
            INSERT INTO container VALUES (9, 'New crate', 1, 1, 4, 5);
            INSERT INTO location_container VALUES (61, 9);
            UPDATE container_asset SET location_container_id = 61 WHERE asset_id = 5;
            UPDATE asset SET portable_id = 'Users/DJ/Music/Moved.mp3' WHERE id = 5;
            COMMIT;
            """, nil, nil, nil), SQLITE_OK)
        let reopened = try SeratoLibraryReader.readDatabase(master)
        XCTAssertEqual(reopened.references(for: "Parent"), ["streaming://apple_music/123"])
        XCTAssertEqual(reopened.references(for: "New crate"), ["/Users/DJ/Music/Moved.mp3"])
        XCTAssertEqual(SeratoLibraryReader.displayName("DJ Mixes\u{105E8A}09890be490b8465a80286ada8e683362"), "DJ Mixes")
    }

    func testPoolSuffixCleanupPreservesRecordingVersions() {
        XCTAssertEqual(TrackTagSuggestions.titleWithoutPoolSuffix("Song [Intro - Clean]"), "Song")
        XCTAssertEqual(TrackTagSuggestions.titleWithoutPoolSuffix("Song (Club Remix) [Dirty]"), "Song (Club Remix)")
        XCTAssertEqual(TrackTagSuggestions.titleWithoutPoolSuffix("Song (Live)"), "Song (Live)")
        XCTAssertEqual(TrackTagSuggestions.titleWithoutPoolSuffix("Song (DJcity Intro - Dirty)"), "Song")
    }

    func testTagRoundTripsOnPlayableLocalFixtures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = folder.appendingPathComponent("Source.wav")
        let sampleData = Data(repeating: 0, count: 44_100 * 2)
        let header = Data([
            82, 73, 70, 70, 172, 88, 1, 0, 87, 65, 86, 69, 102, 109, 116, 32,
            16, 0, 0, 0, 1, 0, 1, 0, 68, 172, 0, 0, 136, 88, 1, 0, 2, 0, 16, 0,
            100, 97, 116, 97, 136, 88, 1, 0
        ])
        try (header + sampleData).write(to: wav)

        var files = [wav]
        for (ext, format, codec) in [("aiff", "AIFF", "BEI16"), ("flac", "flac", "flac"), ("m4a", "m4af", "aac")] {
            let file = folder.appendingPathComponent("Fixture." + ext)
            let converter = Process()
            converter.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            converter.arguments = ["-f", format, "-d", codec, wav.path, file.path]
            try converter.run()
            converter.waitUntilExit()
            guard converter.terminationStatus == 0 else {
                XCTFail("Couldn’t generate \(ext) fixture")
                continue
            }
            files.append(file)
        }

        for file in files {
            let originalLength = try AVAudioFile(forReading: file).length
            let original = try TrackTagEditor.inspect(file)
            let proposed = TrackTags(genre: "Test Genre", year: "2004")
            try TrackTagEditor.save(proposed, from: original, in: folder)
            let updated = try TrackTagEditor.inspect(file)
            XCTAssertEqual(updated.tags, proposed, file.pathExtension)
            XCTAssertEqual(try AVAudioFile(forReading: file).length, originalLength, file.pathExtension)
            let next = TrackTags(genre: "Électro", year: "2005")
            try TrackTagEditor.save(next, from: updated, in: folder)
            XCTAssertEqual(try TrackTagEditor.inspect(file).tags, next, file.pathExtension)
            let beforeClear = try TrackTagEditor.inspect(file)
            let genreCleared = TrackTags(year: next.year)
            try TrackTagEditor.save(genreCleared, from: beforeClear, in: folder)
            let beforeYearClear = try TrackTagEditor.inspect(file)
            XCTAssertEqual(beforeYearClear.tags, genreCleared, file.pathExtension)
            try TrackTagEditor.save(TrackTags(genre: "Keep"), from: beforeYearClear, in: folder)
            XCTAssertEqual(try TrackTagEditor.inspect(file).tags, TrackTags(genre: "Keep"), file.pathExtension)
            XCTAssertEqual(try AVAudioFile(forReading: file).length, originalLength, file.pathExtension)
        }
    }
}
