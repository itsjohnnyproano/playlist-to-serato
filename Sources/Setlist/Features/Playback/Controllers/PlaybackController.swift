import AVFoundation
import Foundation

@MainActor
final class PlaybackController: NSObject, ObservableObject {
    @Published private(set) var currentTrack: LocalTrack?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var waveform: [Float] = []
    @Published private(set) var errorMessage: String?

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?
    private var scopedFolderURL: URL?
    private var waveformTask: Task<Void, Never>?

    func toggle(track: LocalTrack, locations: [MusicLocation]) {
        if currentTrack?.path == track.path {
            togglePlayback()
        } else {
            loadAndPlay(track: track, locations: locations)
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            progressTimer?.invalidate()
            progressTimer = nil
        } else {
            isPlaying = player.play()
            if isPlaying { startProgressTimer() }
        }
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(time, 0), duration)
        currentTime = player.currentTime
    }

    func stop() {
        waveformTask?.cancel()
        waveformTask = nil
        player?.stop()
        player = nil
        progressTimer?.invalidate()
        progressTimer = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        waveform = []
        currentTrack = nil
        releaseFolderAccess()
    }

    func dismissError() {
        errorMessage = nil
    }

    private func loadAndPlay(track: LocalTrack, locations: [MusicLocation]) {
        stop()
        errorMessage = nil
        do {
            let fileURL = try accessApprovedFile(at: URL(fileURLWithPath: track.path), locations: locations)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { throw PlaybackError.fileUnavailable }
            guard FileManager.default.isReadableFile(atPath: fileURL.path) else { throw PlaybackError.fileUnreadable }
            let newPlayer = try AVAudioPlayer(contentsOf: fileURL)
            player = newPlayer
            currentTrack = track
            duration = newPlayer.duration
            startProgressTimer()
            guard newPlayer.play() else { throw PlaybackError.couldNotStartPlayback }
            isPlaying = true
            loadWaveform(for: fileURL, trackPath: track.path)
        } catch {
            stop()
            errorMessage = "Setlist could not play this local file. \(error.localizedDescription)"
        }
    }

    private func accessApprovedFile(at fileURL: URL, locations: [MusicLocation]) throws -> URL {
        guard let location = locations
            .filter({ fileURL.path.hasPrefix($0.path + "/") || fileURL.path == $0.path })
            .max(by: { $0.path.count < $1.path.count }) else {
            throw PlaybackError.fileOutsideApprovedLocations
        }

        guard location.usesSecurityScope else { return fileURL }
        var isStale = false
        let folderURL = try URL(
            resolvingBookmarkData: location.bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        guard !isStale, folderURL.startAccessingSecurityScopedResource() else {
            throw PlaybackError.reapproveLocation(location.displayName)
        }
        scopedFolderURL = folderURL
        let relative = fileURL.pathComponents.dropFirst(URL(fileURLWithPath: location.path).pathComponents.count)
        let resolvedFile = relative.reduce(folderURL) { $0.appendingPathComponent($1) }
        guard resolvedFile.resolvingSymlinksInPath().pathComponents.starts(with: folderURL.resolvingSymlinksInPath().pathComponents)
        else { throw PlaybackError.fileOutsideApprovedLocations }
        return resolvedFile
    }

    private func releaseFolderAccess() {
        scopedFolderURL?.stopAccessingSecurityScopedResource()
        scopedFolderURL = nil
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
                if !player.isPlaying, self.currentTime >= self.duration - 0.05 {
                    self.isPlaying = false
                    self.currentTime = self.duration
                    self.progressTimer?.invalidate()
                    self.progressTimer = nil
                }
            }
        }
    }

    private func loadWaveform(for fileURL: URL, trackPath: String) {
        waveformTask?.cancel()
        waveform = []
        waveformTask = Task.detached(priority: .utility) { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            let samples = WaveformGenerator.samples(for: fileURL, bucketCount: 96)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard self?.currentTrack?.path == trackPath else { return }
                self?.waveform = samples
            }
        }
    }
}

private enum PlaybackError: LocalizedError {
    case fileOutsideApprovedLocations
    case reapproveLocation(String)
    case fileUnavailable
    case fileUnreadable
    case couldNotStartPlayback

    var errorDescription: String? {
        switch self {
        case .fileOutsideApprovedLocations:
            "This file is no longer inside an approved music location."
        case let .reapproveLocation(name):
            "Please approve \(name) again in Music locations."
        case .fileUnavailable:
            "The file isn’t at its indexed location. Reconnect its drive or refresh the library."
        case .fileUnreadable:
            "macOS can’t read this file. Check the folder in Music locations."
        case .couldNotStartPlayback:
            "This audio file could not be started."
        }
    }
}
