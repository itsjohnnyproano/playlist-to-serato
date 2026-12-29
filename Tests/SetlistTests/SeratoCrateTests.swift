import Foundation
import XCTest
@testable import Setlist

final class SeratoCrateTests: XCTestCase {
    private let journal = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: journal.path) {
            try FileManager.default.removeItem(at: journal)
        }
    }

    private var writer: CrateWriter {
        CrateWriter(journalDirectory: journal, checkRunning: { false })
    }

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

    func testExternalVolumeEncodingUsesVolumeRelativePathsAndRejectsMixedDrives() throws {
        let first = RequestedSong(artist: "A", title: "One")
        let second = RequestedSong(artist: "B", title: "Two")
        var event = SetlistEvent(name: "Test", requestSongs: [first, second])
        event.selectedTrackPaths[first.id.uuidString] = "/Volumes/Test Disk/Test Music/One.mp3"
        event.selectedTrackPaths[second.id.uuidString] = "/Volumes/Test Disk/Test Music/Two.mp3"
        let root = URL(fileURLWithPath: "/Volumes/Test Disk", isDirectory: true)
        let records = try parse(SeratoCrate.encodeSingleVolume(event: event, volumeRoot: root))
        let paths = try records.filter { $0.0 == "otrk" }.map { record in
            try XCTUnwrap(parse(record.1).first.flatMap { String(data: $0.1, encoding: .utf16BigEndian) })
        }
        XCTAssertEqual(paths, ["Test Music/One.mp3", "Test Music/Two.mp3"])
        event.selectedTrackPaths[second.id.uuidString] = "/Volumes/Test Disk Extra/Two.mp3"
        XCTAssertThrowsError(try SeratoCrate.encodeSingleVolume(event: event, volumeRoot: root))
        event.selectedTrackPaths[second.id.uuidString] = "/Users/DJ/Music/Two.mp3"
        XCTAssertThrowsError(try SeratoCrate.encodeSingleVolume(event: event, volumeRoot: root))
    }

    func testVolumePlanningPreservesOrderAndSeparatesMixedTracks() throws {
        let requests = (0..<4).map { RequestedSong(artist: "", title: "\($0)") }
        var event = SetlistEvent(name: "Test", requestSongs: requests)
        let paths = ["/Users/DJ/Music/A.mp3", "/Volumes/USB/Test/B.mp3", "/Users/DJ/Music/C.mp3", "/Volumes/USB/Test/D.mp3"]
        for (request, path) in zip(requests, paths) { event.selectedTrackPaths[request.id.uuidString] = path }
        let groups = try SeratoCrate.planVolumes(event: event) { file in
            URL(fileURLWithPath: file.path.hasPrefix("/Volumes/USB/") ? "/Volumes/USB" : "/", isDirectory: true)
        }
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].paths, [paths[0], paths[2]])
        XCTAssertEqual(groups[1].paths, [paths[1], paths[3]])
        for group in groups {
            let records = try parse(SeratoCrate.encodePaths(group.paths, volumeRoot: group.root))
            XCTAssertEqual(records.filter { $0.0 == "otrk" }.count, 2)
        }
        XCTAssertThrowsError(try SeratoCrate.planVolumes(event: event) { _ in URL(fileURLWithPath: "/") })
    }

    func testVolumePlanningNormalizesTemporaryFolderAlias() throws {
        let song = RequestedSong(artist: "A", title: "B")
        var event = SetlistEvent(name: "Test", requestSongs: [song])
        let path = "/private/tmp/Test Song.mp3"
        event.selectedTrackPaths[song.id.uuidString] = path
        let groups = try SeratoCrate.planVolumes(event: event) { _ in URL(fileURLWithPath: "/") }
        XCTAssertEqual(groups.first?.paths, [URL(fileURLWithPath: path).standardizedFileURL.path])
        XCTAssertNoThrow(try SeratoCrate.encodePaths(groups[0].paths, volumeRoot: groups[0].root))
    }

    func testDriveDiscoveryIncludesCustomMountsButExcludesSystemVolumes() {
        XCTAssertTrue(SeratoCrate.isSearchableMountedVolume(URL(fileURLWithPath: "/Volumes/USB")))
        XCTAssertTrue(SeratoCrate.isSearchableMountedVolume(URL(fileURLWithPath: "/private/mounts/Library")))
        XCTAssertFalse(SeratoCrate.isSearchableMountedVolume(URL(fileURLWithPath: "/System/Volumes/Data/home")))
        XCTAssertFalse(SeratoCrate.isSearchableMountedVolume(URL(fileURLWithPath: "/Volumes/com.apple.TimeMachine.localsnapshots/backup")))
        XCTAssertFalse(SeratoCrate.isSearchableMountedVolume(URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes/iOS")))
    }

    func testExternalEncodingAgainstSeratoReferenceWhenRequested() throws {
        guard let reference = ProcessInfo.processInfo.environment["SETLIST_USB_REFERENCE_CRATE"],
              let root = ProcessInfo.processInfo.environment["SETLIST_USB_VOLUME_ROOT"] else {
            throw XCTSkip("USB reference verification is explicitly enabled locally.")
        }
        let records = try parse(Data(contentsOf: URL(fileURLWithPath: reference)))
        let expected = try records.filter { $0.0 == "otrk" }.map { record in
            try XCTUnwrap(parse(record.1).first(where: { $0.0 == "ptrk" }).flatMap { String(data: $0.1, encoding: .utf16BigEndian) })
        }
        XCTAssertFalse(expected.isEmpty)
        let requests = expected.map { RequestedSong(artist: "", title: $0) }
        var event = SetlistEvent(name: "USB format test", requestSongs: requests)
        for (request, path) in zip(requests, expected) {
            event.selectedTrackPaths[request.id.uuidString] = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(path).path
        }
        let encoded = try parse(SeratoCrate.encodeSingleVolume(event: event, volumeRoot: URL(fileURLWithPath: root)))
        let actual = try encoded.filter { $0.0 == "otrk" }.map { record in
            try XCTUnwrap(parse(record.1).first.flatMap { String(data: $0.1, encoding: .utf16BigEndian) })
        }
        XCTAssertEqual(actual, expected)
    }

    func testTemporaryCrateRejectsUnavailableTrack() {
        let song = RequestedSong(artist: "A", title: "B")
        var event = SetlistEvent(name: "Test", requestSongs: [song])
        event.selectedTrackPaths[song.id.uuidString] = "/tmp/\(UUID().uuidString)/missing.mp3"
        XCTAssertThrowsError(try SeratoCrate.createTemporaryTestCrate(event: event)) { error in
            XCTAssertEqual(error as? SeratoCrate.Error, .unavailableTrack)
        }
    }

    func testSelectedTracksMustRemainWithinApprovedLocations() throws {
        let song = RequestedSong(artist: "A", title: "B")
        var event = SetlistEvent(name: "Test", requestSongs: [song])
        event.selectedTrackPaths[song.id.uuidString] = "/Music/Approved/song.mp3"
        XCTAssertNoThrow(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: [URL(fileURLWithPath: "/Music/Approved")]))
        XCTAssertThrowsError(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: [URL(fileURLWithPath: "/Music/Approve")])) { error in
            XCTAssertEqual(error as? SeratoCrate.Error, .unapprovedTrack)
        }
        XCTAssertThrowsError(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: []))
    }

    func testOverlappingExpiredLocationOnlyBlocksUncoveredTracks() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let child = parent.appendingPathComponent("DJ")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let sibling = parent.appendingPathComponent("DJ Extras")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
        let first = child.appendingPathComponent("one.mp3")
        let second = sibling.appendingPathComponent("two.mp3")
        try Data().write(to: first, options: .withoutOverwriting)
        try Data().write(to: second, options: .withoutOverwriting)
        let songs = [RequestedSong(artist: "A", title: "One"), RequestedSong(artist: "B", title: "Two")]
        var event = SetlistEvent(name: "Mix", requestSongs: songs)
        event.selectedTrackPaths[songs[0].id.uuidString] = first.path
        let expiredParent = [(parent.standardizedFileURL.path, "Music")]
        let expiredChild = [(child.standardizedFileURL.path, "DJ")]
        XCTAssertNoThrow(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: [child], expiredLocations: expiredParent))
        XCTAssertNoThrow(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: [parent], expiredLocations: expiredChild))

        event.selectedTrackPaths[songs[1].id.uuidString] = second.path
        XCTAssertThrowsError(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: [child], expiredLocations: expiredParent)) {
            XCTAssertEqual($0 as? SeratoCrate.Error, .expiredMusicLocation("Music"))
        }
        XCTAssertThrowsError(try SeratoCrate.validateApprovedTracks(event: event, approvedRoots: [child], expiredLocations: expiredChild)) {
            XCTAssertEqual($0 as? SeratoCrate.Error, .unapprovedTrack)
        }
    }

    func testDuplicateNamesNeverOverwriteAndRunningSeratoBlocksWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("Wedding.crate")
        let second = directory.appendingPathComponent("Wedding (1).crate")
        try Data("original".utf8).write(to: original)
        try Data("second".utf8).write(to: second)
        XCTAssertThrowsError(try CrateWriter(journalDirectory: journal, checkRunning: { true }).writeNew(data: Data("new".utf8), name: "Wedding", directory: directory))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
        let result = try writer.writeNew(data: Data("new".utf8), name: "Wedding", directory: directory)
        XCTAssertEqual(result.lastPathComponent, "Wedding (2).crate")
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("second".utf8))
    }

    func testWritingOnFATFixtureWhenRequested() throws {
        guard let fixture = ProcessInfo.processInfo.environment["SETLIST_FAT_FIXTURE"] else {
            throw XCTSkip("FAT filesystem verification is explicitly enabled locally.")
        }
        let directory = URL(fileURLWithPath: fixture, isDirectory: true).appendingPathComponent("test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let existing = directory.appendingPathComponent("Test.crate")
        try Data("existing".utf8).write(to: existing)
        let created = try writer.writeNew(data: Data("new".utf8), name: "Test", directory: directory)
        XCTAssertEqual(created.lastPathComponent, "Test (1).crate")
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: created), Data("new".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
    }

    func testMixedDriveNamesAndInterruptedPreparation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = second.appendingPathComponent("Test.crate")
        try Data("existing".utf8).write(to: existing)
        let parts = [(Data("internal".utf8), first), (Data("external".utf8), second)]
        var checks = 0
        var interrupted = writer
        interrupted.checkRunning = {
            checks += 1
            return checks == 5
        }
        XCTAssertThrowsError(try interrupted.writeNewParts(parts, name: "Test"))
        let record = try XCTUnwrap(writer.pending())
        XCTAssertFalse(record.ready)
        XCTAssertEqual(try writer.recover(record, destinations: [first, second], collisionDirectories: [first, second]), [])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: first.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        let created = try writer.writeNewParts(parts, name: "Test")
        XCTAssertEqual(created.map(\.lastPathComponent), ["Test (1).crate", "Test (1).crate"])
        XCTAssertEqual(try Data(contentsOf: created[0]), Data("internal".utf8))
        XCTAssertEqual(try Data(contentsOf: created[1]), Data("external".utf8))
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
    }

    func testNamesOnOtherDrivesAreCheckedAndMountChangesBlockCreation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        let other = root.appendingPathComponent("other")
        for folder in [first, second, other] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = other.appendingPathComponent("TEST.crate")
        try Data("keep".utf8).write(to: existing)
        let parts = [(Data("one".utf8), first), (Data("two".utf8), second)]
        var checks = 0
        var interrupted = writer
        interrupted.validateEnvironment = {
            checks += 1
            if checks == 3 { throw SeratoCrate.Error.volumesChanged }
        }
        XCTAssertThrowsError(try interrupted.writeNewParts(parts, name: "Test", collisionDirectories: [first, second, other])) { error in XCTAssertEqual(error as? SeratoCrate.Error, .volumesChanged) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: first.path).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: second.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep".utf8))
        let result = try writer.writeNewParts(parts, name: "Test", collisionDirectories: [first, second, other])
        XCTAssertEqual(result.map(\.lastPathComponent), ["Test (1).crate", "Test (1).crate"])
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep".utf8))
    }

    func testNewCollisionDuringPreflightPreservesOtherCrate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        let other = root.appendingPathComponent("other")
        for folder in [first, second, other] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        let parts = [(Data("one".utf8), first), (Data("two".utf8), second)]
        let otherCrate = other.appendingPathComponent("Test.crate")
        var checks = 0
        var interrupted = writer
        interrupted.validateEnvironment = {
            checks += 1
            if checks == 3 { try Data("other".utf8).write(to: otherCrate) }
        }
        XCTAssertThrowsError(try interrupted.writeNewParts(parts, name: "Test", collisionDirectories: [first, second, other])) { error in XCTAssertEqual(error as? SeratoCrate.Error, .crateNameChanged) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: first.path).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: second.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: otherCrate), Data("other".utf8))
    }

    func testInterruptedCreationIsNotOverwrittenOrRemoved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let stage = directory.appendingPathComponent(".setlist-previous")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let evidence = stage.appendingPathComponent("crate.tmp")
        try Data("previous".utf8).write(to: evidence)
        XCTAssertThrowsError(try writer.writeNew(data: Data("new".utf8), name: "Test", directory: directory)) { error in
            XCTAssertEqual(error as? SeratoCrate.Error, .interruptedCreation(directory.standardizedFileURL.path))
        }
        XCTAssertEqual(try Data(contentsOf: evidence), Data("previous".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Test.crate").path))
    }

    func testSeratoStartingDuringPreparationLeavesNoCrateOrStagingFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var checks = 0
        var interrupted = writer
        interrupted.checkRunning = {
            checks += 1
            return checks >= 3
        }
        XCTAssertThrowsError(try interrupted.writeNew(data: Data("test".utf8), name: "Test", directory: directory)) { error in
            XCTAssertEqual(error as? SeratoCrate.Error, .seratoRunning)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testCaseInsensitiveDuplicateIsPreserved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("WEDDING.crate")
        try Data("original".utf8).write(to: original)
        let created = try writer.writeNew(data: Data("new".utf8), name: "Wedding", directory: directory)
        XCTAssertEqual(created.lastPathComponent, "Wedding (1).crate")
        XCTAssertEqual(try Data(contentsOf: original), Data("original".utf8))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), ["WEDDING.crate", "Wedding (1).crate"])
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
