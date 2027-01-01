@preconcurrency import AVFoundation
import ShazamKit

enum TrackAudioRecognition {
    struct Match: Sendable {
        let title: String
        let artist: String
        let genres: [String]
        let url: URL?
    }

    static func identify(_ track: LocalTrack, locations: [MusicLocation]) async throws -> Match? {
        let session = SHSession()
        let minimum = session.catalog.minimumQuerySignatureDuration
        let maximum = session.catalog.maximumQuerySignatureDuration
        let duration = min(max(12, minimum), maximum)
        guard duration > 0 else { return nil }
        let signature = try LibraryScanner.withApprovedTrackFile(track, locations: locations) {
            try Self.signature(from: $0, duration: duration)
        }
        try Task.checkCancellation()
        guard signature.duration >= minimum else { return nil }
        let result = await session.result(from: signature)
        try Task.checkCancellation()
        switch result {
        case .match(let match):
            guard let item = match.mediaItems.first, let title = item.title, let artist = item.artist else { return nil }
            return Match(title: title, artist: artist, genres: item.genres, url: item.webURL)
        case .noMatch:
            return nil
        case .error(let error, _):
            throw error
        }
    }

    private static func signature(from url: URL, duration: TimeInterval) throws -> SHSignature {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let frames = AVAudioFrameCount(duration * rate)
        // Skip past DJ intros on longer tracks and leave room for the full sample.
        file.framePosition = min(file.length / 5, max(0, file.length - AVAudioFramePosition(frames)))
        guard let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
              let mono = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
              let converter = AVAudioConverter(from: file.processingFormat, to: mono),
              let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(ceil(duration * 44_100)) + 256)
        else { throw CocoaError(.fileReadCorruptFile) }

        try file.read(into: source)
        // AVAudioConverter consumes this block synchronously.
        nonisolated(unsafe) var supplied = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .endOfStream
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return source
        }
        guard status != .error, output.frameLength > 0 else {
            throw conversionError ?? CocoaError(.fileReadCorruptFile) as NSError
        }
        let generator = SHSignatureGenerator()
        try generator.append(output, at: nil)
        return generator.signature()
    }
}
