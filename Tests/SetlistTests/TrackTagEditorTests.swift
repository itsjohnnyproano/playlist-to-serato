import Foundation
import XCTest
@testable import Setlist

final class TrackTagEditorTests: XCTestCase {
    func testBatchProposalFillsBlankFieldsAndPreservesExistingTagsByDefault() {
        let proposal = TrackTags(genre: "Hip Hop", year: "2004")
        let customGenre = TrackTags(genre: "Peak Time")
        XCTAssertEqual(customGenre.applying(proposal, replacingExisting: false), TrackTags(genre: "Peak Time", year: "2004"))
        XCTAssertEqual(customGenre.applying(proposal, replacingExisting: true), proposal)
        XCTAssertEqual(proposal.applying(TrackTags(), replacingExisting: true), proposal)
    }

    func testSaveKeepsOtherFramesAndAudioBytes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Fixture.mp3")
        let bpm = frame("TBPM", [0, 49, 50, 52])
        let cue = frame("PRIV", Array("Serato Markers2".utf8) + [0, 1, 2, 3])
        let art = frame("APIC", [0, 1, 2, 3, 4])
        let oldTags = frame("TCON", [0] + Array("House".utf8)) + frame("TYER", [0] + Array("2001".utf8))
        let body = oldTags + bpm + cue + art
        let audio = Data([0xFF, 0xFB, 0x90, 0x64] + Array(repeating: 0, count: 413))
        let header = Data([73, 68, 51, 3, 0, 0, 0, 0, 0, UInt8(body.count)])
        try (header + body + audio).write(to: file)

        let snapshot = try TrackTagEditor.inspect(file)
        XCTAssertEqual(snapshot.tags, TrackTags(genre: "House", year: "2001"))
        try TrackTagEditor.save(TrackTags(genre: "Électro", year: "2004"), from: snapshot, in: folder)

        XCTAssertEqual(try TrackTagEditor.inspect(file).tags, TrackTags(genre: "Électro", year: "2004"))
        let updated = try Data(contentsOf: file)
        XCTAssertNotNil(updated.range(of: bpm + cue + art))
        XCTAssertEqual(updated.suffix(audio.count), audio)
        XCTAssertThrowsError(try TrackTagEditor.save(TrackTags(genre: "Other"), from: snapshot, in: folder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Fixture.mp3"])
    }

    func testEditsLegacyID3v22WithoutConvertingOtherFrames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Legacy.mp3")
        let privateFrame = Data([85, 70, 73, 0, 0, 4, 1, 2, 3, 4])
        let yearFrame = Data([84, 89, 69, 0, 0, 5, 0, 50, 48, 48, 50])
        let audio = Data([0xFF, 0xFB, 0x90, 0x64] + Array(repeating: 0, count: 413))
        let header = Data([73, 68, 51, 2, 0, 0, 0, 0, 0, UInt8(privateFrame.count + yearFrame.count)])
        try (header + privateFrame + yearFrame + audio).write(to: file)

        let snapshot = try TrackTagEditor.inspect(file)
        XCTAssertEqual(snapshot.tags, TrackTags(year: "2002"))
        let proposal = TrackTags(genre: "Électro", year: "2003")
        try TrackTagEditor.save(proposal, from: snapshot, in: folder)
        XCTAssertEqual(try TrackTagEditor.inspect(file).tags, proposal)
        let updated = try Data(contentsOf: file)
        XCTAssertEqual(updated[3], 2)
        XCTAssertNotNil(updated.range(of: privateFrame))
        XCTAssertEqual(updated.suffix(audio.count), audio)
    }

    func testHybridID3KeepsLegacyYearWhenAddingGenre() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Hybrid.mp3")
        let title = frame("TIT2", [0] + Array("Test Title".utf8))
        let header = Data([73, 68, 51, 3, 0, 0, 0, 0, 0, UInt8(title.count)])
        let audio = Data([0xFF, 0xFB, 0x90, 0x64] + Array(repeating: 0, count: 413))
        var legacy = Data(repeating: 0, count: 128)
        legacy.replaceSubrange(0..<3, with: "TAG".utf8)
        legacy.replaceSubrange(93..<97, with: "2026".utf8)
        legacy[127] = 255
        try (header + title + audio + legacy).write(to: file)

        let first = try TrackTagEditor.inspect(file)
        XCTAssertEqual(first.tags, TrackTags(year: "2026"))
        try TrackTagEditor.save(TrackTags(genre: "Peak Time", year: "2026"), from: first, in: folder)
        let second = try TrackTagEditor.inspect(file)
        XCTAssertEqual(second.tags, TrackTags(genre: "Peak Time", year: "2026"))
        XCTAssertEqual(try Data(contentsOf: file).suffix(audio.count + 128), audio + legacy)
        try TrackTagEditor.save(TrackTags(genre: "Peak Time", year: "2025"), from: second, in: folder)
        legacy.replaceSubrange(93..<97, with: "2025".utf8)
        XCTAssertEqual(try Data(contentsOf: file).suffix(audio.count + 128), audio + legacy)
        XCTAssertEqual(try TrackTagEditor.inspect(file).tags.year, "2025")
        let beforeClear = try TrackTagEditor.inspect(file)
        try TrackTagEditor.save(TrackTags(genre: "Peak Time"), from: beforeClear, in: folder)
        let yearCleared = try TrackTagEditor.inspect(file)
        XCTAssertEqual(yearCleared.tags, TrackTags(genre: "Peak Time"))
        try TrackTagEditor.save(TrackTags(), from: yearCleared, in: folder)
        XCTAssertEqual(try TrackTagEditor.inspect(file).tags, TrackTags())
    }

    private func frame(_ name: String, _ payload: [UInt8]) -> Data {
        Data(Array(name.utf8) + [0, 0, 0, UInt8(payload.count), 0, 0] + payload)
    }
}
