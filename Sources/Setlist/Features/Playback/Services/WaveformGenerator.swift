import AVFoundation
import Foundation

enum WaveformGenerator {
    static func samples(for url: URL, bucketCount: Int) -> [Float] {
        guard bucketCount > 0,
              let file = try? AVAudioFile(forReading: url),
              file.length > 0 else { return [] }

        let framesPerBucket = max(1, Int(file.length) / bucketCount)
        // Inspect each portion of the audio, while capping per-bucket CPU work
        // so long tracks do not make preview interaction feel sluggish.
        let sampleStride = max(1, framesPerBucket / 256)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8_192)!
        var buckets = Array(repeating: Float.zero, count: bucketCount)
        var peak: Float = 0

        while file.framePosition < file.length {
            guard !Task.isCancelled else { return [] }
            let startFrame = file.framePosition
            do {
                try file.read(into: buffer)
            } catch {
                return []
            }
            guard let channelData = buffer.floatChannelData else { return [] }
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { break }

            for offset in stride(from: 0, to: frameLength, by: sampleStride) {
                let absoluteFrame = startFrame + AVAudioFramePosition(offset)
                let bucketIndex = min(bucketCount - 1, Int((absoluteFrame * AVAudioFramePosition(bucketCount)) / file.length))
                for channel in 0..<Int(buffer.format.channelCount) {
                    buckets[bucketIndex] = max(buckets[bucketIndex], abs(channelData[channel][offset]))
                }
                peak = max(peak, buckets[bucketIndex])
            }
        }

        guard peak > 0 else { return [] }
        return buckets.map { max(0.12, $0 / peak) }
    }
}
