import AVFoundation
import XCTest
@testable import Setlist

@MainActor
final class DownloadedTrackTests: XCTestCase {
    func testReadsOneFileAndRejectsOutsideFilesAndEscapingSymlinks() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let approved = root.appendingPathComponent("Approved", isDirectory: true)
        let outside = root.appendingPathComponent("Approved-other", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: approved, withIntermediateDirectories: true)
        try manager.createDirectory(at: outside, withIntermediateDirectories: true)
        let insideFile = approved.appendingPathComponent("Fixture.wav")
        let outsideFile = outside.appendingPathComponent("Fixture.wav")
        try writeSilence(to: insideFile)
        try manager.copyItem(at: insideFile, to: outsideFile)
        let link = approved.appendingPathComponent("Outside.wav")
        try manager.createSymbolicLink(at: link, withDestinationURL: outsideFile)
        let fake = approved.appendingPathComponent("Fake.wav")
        try Data("invalid audio".utf8).write(to: fake)
        let location = try MusicLocation(url: approved)

        let track = try await LibraryScanner.readDownloadedTrack(insideFile, locations: [location])
        XCTAssertEqual(URL(fileURLWithPath: track.path).resolvingSymlinksInPath(), insideFile.resolvingSymlinksInPath())
        XCTAssertEqual(track.title, "Fixture")
        XCTAssertEqual(track.sourceFolder, "Approved")
        for url in [outsideFile, link] {
            do {
                _ = try await LibraryScanner.readDownloadedTrack(url, locations: [location])
                XCTFail("Indexed a file outside the approved folder")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("inside an approved music folder"))
            }
        }
        do {
            _ = try await LibraryScanner.readDownloadedTrack(fake, locations: [location])
            XCTFail("Indexed a file with no audio track")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("supported audio file"))
        }
    }

    private func writeSilence(to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410))
        buffer.frameLength = buffer.frameCapacity
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
