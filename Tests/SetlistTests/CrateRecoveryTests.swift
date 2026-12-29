import Foundation
import XCTest
@testable import Setlist

final class CrateRecoveryTests: XCTestCase {
    private typealias Record = CrateWriter.Record
    private typealias Failure = SeratoCrate.Error
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let manager = FileManager.default
    private var folders: [URL] = []
    private var journal: URL { root.appendingPathComponent("Journal") }
    private var writer: CrateWriter { CrateWriter(journalDirectory: journal, checkRunning: { false }) }
    private var parts: [(Data, URL)] { folders.enumerated().map { (bytes($0.offset), $0.element) } }
    private func bytes(_ index: Int) -> Data { Data("part-\(index)".utf8) }
    private func target(_ index: Int) -> URL { folders[index].appendingPathComponent("Fiesta.crate") }
    private func exists(_ file: URL) -> Bool { manager.fileExists(atPath: file.path) }

    override func setUpWithError() throws {
        folders = ["One", "Two", "Three"].map { root.appendingPathComponent($0) }
        for folder in folders { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws {
        try manager.removeItem(at: root)
    }

    // Stop at a filesystem state, independent of the number of environment
    // checks. Each subsequent call uses a fresh writer and the on-disk journal.
    private func interrupt(when stop: @escaping (Record) -> Bool) throws -> Record {
        var interrupted = writer
        interrupted.validateEnvironment = { [self] in
            if let record = try writer.pending(), stop(record) { throw Failure.volumesChanged }
        }
        XCTAssertThrowsError(try interrupted.writeNewParts(parts, name: "Fiesta")) {
            XCTAssertEqual($0 as? Failure, .volumesChanged)
        }
        return try XCTUnwrap(writer.pending())
    }

    private func afterPublishing(_ count: Int) throws -> Record {
        try interrupt { [self] record in
            record.ready && folders.indices.filter { exists(target($0)) }.count == count
        }
    }

    @discardableResult
    private func recover(_ record: Record, using instance: CrateWriter? = nil, extra: [URL] = []) throws -> [URL] {
        try (instance ?? writer).recover(record, destinations: folders.reversed(), collisionDirectories: folders + extra)
    }

    private func assertFinished(_ record: Record) throws {
        XCTAssertNil(try writer.pending())
        for index in folders.indices {
            XCTAssertEqual(try Data(contentsOf: target(index)), bytes(index))
            XCTAssertFalse(exists(folders[index].appendingPathComponent(record.stage)))
        }
        XCTAssertThrowsError(try recover(record)) // stale confirmation cannot repeat a completed export
    }

    func testInterruptionBeforeFirstStage() throws {
        let record = try interrupt { _ in true }
        XCTAssertFalse(record.ready)
        XCTAssertEqual(try recover(record), [])
        XCTAssertNil(try writer.pending())
        for folder in folders { XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty) }
    }

    func testStageLostBeforePublicationLeavesPreparationRecoverable() throws {
        var active = writer
        var removed = false
        active.validateEnvironment = { [self] in
            guard !removed, let record = try writer.pending(), !record.ready,
                  folders.allSatisfy({ exists($0.appendingPathComponent(record.stage)) }) else { return }
            try manager.removeItem(at: folders[2].appendingPathComponent(record.stage))
            removed = true
        }
        XCTAssertThrowsError(try active.writeNewParts(parts, name: "Fiesta"))
        XCTAssertTrue(removed)
        let record = try XCTUnwrap(writer.pending())
        XCTAssertFalse(record.ready)
        XCTAssertEqual(try recover(record), [])
        XCTAssertNil(try writer.pending())
        for folder in folders { XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty) }
    }

    func testPreparationCleanupCanItselfBeInterruptedAndNeverTouchesPublicNames() throws {
        let record = try interrupt { $0.parts.filter { $0.file != nil }.count == 2 }
        let stage = folders[0].appendingPathComponent(record.stage)
        let other = Data("unrelated".utf8)
        try other.write(to: target(0))
        var interrupted = writer
        interrupted.checkRunning = { [self] in !exists(stage) }
        XCTAssertThrowsError(try recover(record, using: interrupted)) {
            XCTAssertEqual($0 as? Failure, .seratoRunning)
        }
        XCTAssertFalse(exists(stage))
        XCTAssertTrue(exists(folders[1].appendingPathComponent(record.draft)))
        XCTAssertEqual(try recover(XCTUnwrap(writer.pending())), [])
        XCTAssertEqual(try Data(contentsOf: target(0)), other)
        XCTAssertNil(try writer.pending())
    }

    func testUnrecordedStageAndTornWriteArePreserved() throws {
        let record = try interrupt { [self] in exists(folders[0].appendingPathComponent($0.stage)) }
        let unverified = folders[1].appendingPathComponent(record.draft)
        for data in [Data("part".utf8), bytes(1)] {
            try data.write(to: unverified)
            XCTAssertThrowsError(try recover(record))
            XCTAssertEqual(try Data(contentsOf: unverified), data)
            XCTAssertEqual(try Data(contentsOf: folders[0].appendingPathComponent(record.stage)), bytes(0))
            XCTAssertEqual(try writer.pending(), record)
        }
    }

    func testRecoveryBeforeFirstPublishAndAfterLastRename() throws {
        let record = try afterPublishing(0)
        var interrupted = writer
        interrupted.checkRunning = { [self] in exists(target(2)) }
        XCTAssertThrowsError(try recover(record, using: interrupted))
        let original = try manager.attributesOfItem(atPath: target(0).path)[.systemFileNumber] as? NSNumber
        XCTAssertEqual(try recover(XCTUnwrap(writer.pending())), folders.indices.map { target($0).standardizedFileURL })
        XCTAssertEqual(try manager.attributesOfItem(atPath: target(0).path)[.systemFileNumber] as? NSNumber, original)
        try assertFinished(record)
    }

    func testResumeMixedCrateTwiceAcrossInterruptedRecovery() throws {
        let record = try afterPublishing(1)
        var interrupted = writer
        interrupted.validateEnvironment = { [self] in
            if exists(target(1)) { throw Failure.volumesChanged }
        }
        XCTAssertThrowsError(try recover(record, using: interrupted))
        XCTAssertTrue(exists(target(1)))
        XCTAssertFalse(exists(target(2)))
        try recover(XCTUnwrap(writer.pending()))
        try assertFinished(record)
    }

    func testSingleDrivePublishedBeforeJournalRemovalIsKept() throws {
        folders = [folders[0]]
        let record = try afterPublishing(1)
        try recover(record)
        try assertFinished(record)
    }

    func testDirectorySyncFailureRetainsJournalAndRecoveryFlushesEveryPublishedFolder() throws {
        var active = writer
        let sync = active.synchronizeDestination
        var publishedSyncs = 0
        active.synchronizeDestination = { [self] fd in
            if folders.indices.allSatisfy({ exists(target($0)) }) {
                publishedSyncs += 1
                if publishedSyncs == 2 { throw POSIXError(.EIO) }
            }
            try sync(fd)
        }
        XCTAssertThrowsError(try active.writeNewParts(parts, name: "Fiesta")) {
            XCTAssertEqual(($0 as? POSIXError)?.code, .EIO)
        }
        let record = try XCTUnwrap(writer.pending())
        XCTAssertTrue(record.ready)
        XCTAssertEqual(publishedSyncs, 2)

        var restarted = writer
        var flushed: Set<ino_t> = []
        restarted.synchronizeDestination = { [self] fd in
            XCTAssertEqual(try writer.pending(), record)
            var info = stat()
            XCTAssertEqual(fstat(fd, &info), 0)
            flushed.insert(info.st_ino)
            try sync(fd)
        }
        try recover(record, using: restarted)
        XCTAssertEqual(flushed, Set(record.parts.map { $0.directory.inode }))
        try assertFinished(record)
    }

    func testStagingSyncFailureDoesNotPublishAnyParts() throws {
        var active = writer
        active.synchronizeDestination = { _ in throw POSIXError(.EIO) }
        XCTAssertThrowsError(try active.writeNewParts(parts, name: "Fiesta"))
        let record = try XCTUnwrap(writer.pending())
        XCTAssertFalse(record.ready)
        for index in folders.indices { XCTAssertFalse(exists(target(index))) }
        XCTAssertEqual(try recover(record), [])
        XCTAssertNil(try writer.pending())
    }

    func testDisconnectedDriveAndReplacementFolderBlockAllProgress() throws {
        let record = try afterPublishing(1)
        let subset = Array(folders.prefix(2))
        XCTAssertThrowsError(try writer.recover(record, destinations: subset, collisionDirectories: subset)) {
            XCTAssertEqual($0 as? Failure, .reconnect(self.folders[2].standardizedFileURL.path))
        }
        let disconnected = root.appendingPathComponent("offline")
        try manager.moveItem(at: folders[2], to: disconnected)
        XCTAssertThrowsError(try recover(record))
        try manager.createDirectory(at: folders[2], withIntermediateDirectories: false)
        try bytes(2).write(to: folders[2].appendingPathComponent(record.stage))
        XCTAssertThrowsError(try recover(record))
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try writer.pending(), record)
        try manager.moveItem(at: folders[2], to: root.appendingPathComponent("replacement"))
        try manager.moveItem(at: disconnected, to: folders[2])
        try recover(record)
        try assertFinished(record)
    }

    func testOfflineOperationBlocksUnrelatedCreationAndRunningSeratoBlocksRecovery() throws {
        let record = try afterPublishing(1)
        let other = root.appendingPathComponent("unrelated")
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        XCTAssertThrowsError(try writer.writeNew(data: bytes(0), name: "Other", directory: other)) {
            XCTAssertEqual($0 as? Failure, .recoveryRequired)
        }
        var running = writer
        running.checkRunning = { true }
        XCTAssertThrowsError(try recover(record, using: running)) { XCTAssertEqual($0 as? Failure, .seratoRunning) }
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try writer.pending(), record)
    }

    func testSameSizeInPlaceChangeToPublishedFileAndIdenticalReplacementAreRejected() throws {
        let record = try afterPublishing(1)
        let changed = Data("EDITED".utf8)
        let file = try FileHandle(forWritingTo: target(0))
        var original = stat()
        XCTAssertEqual(fstat(file.fileDescriptor, &original), 0)
        try file.write(contentsOf: changed)
        // Even with original length, inode and timestamps, the digest must differ.
        XCTAssertEqual(futimens(file.fileDescriptor, [original.st_atimespec, original.st_mtimespec]), 0)
        try file.close()
        XCTAssertThrowsError(try recover(record))
        XCTAssertEqual(try Data(contentsOf: target(0)), changed)
        try bytes(0).write(to: target(0), options: .atomic)
        XCTAssertThrowsError(try recover(record))
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try writer.pending(), record)
    }

    func testMissingChangedLinkedAndSpecialStagesStopBeforePublishing() throws {
        let record = try afterPublishing(1)
        let stage = folders[2].appendingPathComponent(record.stage)
        let backup = root.appendingPathComponent("saved")
        try manager.moveItem(at: stage, to: backup)
        XCTAssertThrowsError(try recover(record))
        try manager.createSymbolicLink(at: stage, withDestinationURL: backup)
        XCTAssertThrowsError(try recover(record))
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: stage.path), backup.path)
        try manager.removeItem(at: stage)
        try manager.linkItem(at: backup, to: stage)
        XCTAssertThrowsError(try recover(record))
        try manager.removeItem(at: stage)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        XCTAssertThrowsError(try recover(record))
        try manager.removeItem(at: stage)
        try manager.moveItem(at: backup, to: stage)
        let file = try FileHandle(forWritingTo: stage)
        try file.write(contentsOf: Data("edited".utf8))
        try file.close()
        XCTAssertThrowsError(try recover(record))
        XCTAssertEqual(try Data(contentsOf: stage), Data("edited".utf8))
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try writer.pending(), record)
    }

    func testNewDuplicateOnOtherDriveAndSameBytesAtDestinationAreNeverAdopted() throws {
        let record = try afterPublishing(1)
        let other = root.appendingPathComponent("other")
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        let conflict = other.appendingPathComponent("FIÉSTA.CRATE")
        try bytes(1).write(to: conflict)
        XCTAssertThrowsError(try recover(record, extra: [other])) { XCTAssertEqual($0 as? Failure, .crateNameChanged) }
        XCTAssertEqual(try Data(contentsOf: conflict), bytes(1))
        XCTAssertFalse(exists(target(1)))
        try bytes(1).write(to: target(1))
        XCTAssertThrowsError(try recover(record)) { XCTAssertEqual($0 as? Failure, .crateNameChanged) }
        XCTAssertEqual(try Data(contentsOf: target(1)), bytes(1))
        XCTAssertTrue(exists(folders[1].appendingPathComponent(record.stage)))
        XCTAssertEqual(try writer.pending(), record)
    }

    func testOrphanCompanionFileIsPreservedBeforePublication() throws {
        let companion = folders[2].appendingPathComponent("._Fiesta.crate")
        try bytes(2).write(to: companion)
        XCTAssertThrowsError(try writer.writeNewParts(parts, name: "Fiesta"))
        XCTAssertEqual(try Data(contentsOf: companion), bytes(2))
        XCTAssertNil(try writer.pending())
        XCTAssertFalse(exists(target(0)))
    }

    func testNewConflictAfterOneRenameKeepsBothFilesAndTheJournal() throws {
        let other = root.appendingPathComponent("Other")
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        let conflict = other.appendingPathComponent("FIESTA.crate")
        var active = writer
        active.validateEnvironment = { [self] in
            if exists(target(0)), !exists(conflict) { try bytes(1).write(to: conflict) }
        }
        XCTAssertThrowsError(try active.writeNewParts(parts, name: "Fiesta", collisionDirectories: folders + [other])) {
            XCTAssertEqual($0 as? Failure, .crateNameChanged)
        }
        let record = try XCTUnwrap(writer.pending())
        XCTAssertThrowsError(try recover(record, extra: [other]))
        XCTAssertEqual(try Data(contentsOf: conflict), bytes(1))
        XCTAssertEqual(try Data(contentsOf: target(0)), bytes(0))
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try writer.pending(), record)
    }

    func testCorruptJournalCannotAuthorizeCleanupOrBeReplaced() throws {
        let record = try afterPublishing(1)
        let url = journal.appendingPathComponent("pending.json")
        let original = try Data(contentsOf: url)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        json["digest"] = Data("invalid".utf8).base64EncodedString()
        for damaged in [Data(original.prefix(10)), try JSONSerialization.data(withJSONObject: json)] {
            try damaged.write(to: url)
            XCTAssertThrowsError(try recover(record)) { XCTAssertEqual($0 as? Failure, .invalidJournal) }
            XCTAssertThrowsError(try writer.writeNewParts(parts, name: "Other"))
            XCTAssertEqual(try Data(contentsOf: url), damaged)
            XCTAssertFalse(exists(target(1)))
        }
    }

    func testInvalidNamesAndDirectorySymlinksCannotEscapeDestination() throws {
        for name in ["../escape", "x/y", "x/\u{0301}y", "._other", String(repeating: "a", count: 255), ".setlist-forged", "%%", "  ", "a\0b"] {
            XCTAssertThrowsError(try writer.writeNewParts(parts, name: name)) { XCTAssertEqual($0 as? Failure, .invalidName) }
        }
        let alias = root.appendingPathComponent("alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: folders[0])
        XCTAssertThrowsError(try writer.writeNew(data: bytes(0), name: "Fiesta", directory: alias))
        XCTAssertFalse(exists(target(0)))
        XCTAssertNil(try writer.pending())
    }

    func testUnsupportedExclusiveRenameStopsBeforeAnyPublicFilesWhenRequested() throws {
        guard let fixture = ProcessInfo.processInfo.environment["SETLIST_UNSUPPORTED_RENAME_FIXTURE"] else {
            throw XCTSkip("Requires an isolated image without exclusive rename support.")
        }
        let external = URL(fileURLWithPath: fixture).appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: external, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: external) }
        folders = [folders[0], external]
        XCTAssertThrowsError(try writer.writeNewParts(parts, name: "Fiesta")) {
            XCTAssertEqual($0 as? Failure, .unsupportedDrive(external.standardizedFileURL.path))
        }
        let record = try XCTUnwrap(writer.pending())
        XCTAssertFalse(record.ready)
        XCTAssertFalse(exists(target(0)))
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try recover(record), [])
        for folder in folders { XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty) }
        XCTAssertNil(try writer.pending())
    }

    func testChangedPartDuringRecoveryStopsTheNextRename() throws {
        let record = try afterPublishing(0)
        var interrupted = writer
        interrupted.validateEnvironment = { [self] in
            if exists(target(0)) { try Data("edited".utf8).write(to: target(0)) }
        }
        XCTAssertThrowsError(try recover(record, using: interrupted))
        XCTAssertEqual(try Data(contentsOf: target(0)), Data("edited".utf8))
        XCTAssertFalse(exists(target(1)))
        XCTAssertEqual(try writer.pending(), record)
    }

    func testConcurrentRecoveryCannotDiscardAnActiveWritersFiles() throws {
        var active = writer
        var checked = false
        active.validateEnvironment = { [self] in
            if !checked, let record = try writer.pending() {
                checked = true
                XCTAssertThrowsError(try recover(record)) { XCTAssertEqual($0 as? Failure, .writerBusy) }
            }
        }
        _ = try active.writeNewParts(parts, name: "Fiesta")
        XCTAssertTrue(checked)
        XCTAssertNil(try writer.pending())
    }

    func testMixedVirtualDriveRecoveryWhenRequested() throws {
        guard let fixture = ProcessInfo.processInfo.environment["SETLIST_FAT_FIXTURE"] else {
            throw XCTSkip("Requires an isolated FAT disk image.")
        }
        let external = URL(fileURLWithPath: fixture).appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: external, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: external) }
        folders = [folders[0], external]
        let record = try afterPublishing(1)
        XCTAssertNotEqual(record.parts[0].volume, record.parts[1].volume)
        try recover(record)
        try assertFinished(record)
    }
}
