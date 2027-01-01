import AudioToolbox
import AVFoundation
import Foundation

struct ScanUpdate: Sendable {
    var phase: String
    var completed: Int
    var total: Int
    var currentFileName: String?
}

struct LibraryScanResult: Sendable {
    var tracks: [LocalTrack]
    var skippedPaths: [String]
}

enum LibraryScanner {
    static let audioExtensions: Set<String> = ["aac", "aif", "aiff", "alac", "flac", "m4a", "mp3", "wav"]
    static let excludedFolderNames: Set<String> = ["_serato_", "_serato_backup", "serato studio"]

    static func isExcludedFolder(named name: String) -> Bool {
        excludedFolderNames.contains(name.lowercased())
    }

    static func isSupportedAudioFile(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }

    static func readDownloadedTrack(_ selectedURL: URL, locations: [MusicLocation]) async throws -> LocalTrack {
        let scoped = selectedURL.startAccessingSecurityScopedResource()
        defer { if scoped { selectedURL.stopAccessingSecurityScopedResource() } }

        let file = selectedURL.resolvingSymlinksInPath().standardizedFileURL
        guard isSupportedAudioFile(file) else { throw LibraryScannerError.unsupportedTrack }
        for location in locations.sorted(by: { $0.path.count > $1.path.count }) {
            guard let resolved = try? resolve([location]).first else { continue }
            defer { resolved.stopAccessing() }
            let folder = resolved.url.resolvingSymlinksInPath().standardizedFileURL
            guard file.pathComponents.starts(with: folder.pathComponents) else { continue }
            let relative = file.pathComponents.dropFirst(folder.pathComponents.count)
            guard !relative.isEmpty, !relative.contains(where: { $0.hasPrefix(".") || isExcludedFolder(named: $0) })
            else { throw LibraryScannerError.trackOutsideApprovedFolders }
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey, .fileSizeKey, .contentModificationDateKey])
            guard values.isRegularFile == true, values.isReadable == true else { throw LibraryScannerError.unsupportedTrack }
            let modified = values.contentModificationDate
            let indexedURL = relative.reduce(resolved.url.standardizedFileURL) { $0.appendingPathComponent($1) }
            let descriptor = AudioFileDescriptor(
                url: indexedURL, fileSize: values.fileSize.map(Int64.init), modificationDate: modified,
                modificationTimeNanoseconds: modified.map { Int64(($0.timeIntervalSince1970 * 1_000_000_000).rounded()) }
            )
            guard let track = await readTrack(at: descriptor, sourceFolders: [resolved.url.standardizedFileURL], requireAudio: true) else {
                throw LibraryScannerError.unsupportedTrack
            }
            try Task.checkCancellation()
            return track
        }
        throw LibraryScannerError.trackOutsideApprovedFolders
    }

    static func inspectEditableTags(_ track: LocalTrack, locations: [MusicLocation]) throws -> TrackTagEditor.Snapshot {
        try withApprovedTrackFile(track, locations: locations, read: TrackTagEditor.inspect)
    }

    static func withApprovedTrackFile<Value>(
        _ track: LocalTrack, locations: [MusicLocation], read: (URL) throws -> Value
    ) throws -> Value {
        let file = URL(fileURLWithPath: track.path)
        for location in locations {
            guard let resolved = try? resolve([location]).first else { continue }
            defer { resolved.stopAccessing() }
            let root = resolved.url.resolvingSymlinksInPath().standardizedFileURL
            let canonical = file.resolvingSymlinksInPath().standardizedFileURL
            guard canonical.pathComponents.starts(with: root.pathComponents) else { continue }
            let relative = canonical.pathComponents.dropFirst(root.pathComponents.count)
            guard !relative.isEmpty, !relative.contains(where: { $0.hasPrefix(".") || isExcludedFolder(named: $0) })
            else { throw LibraryScannerError.trackOutsideApprovedFolders }
            return try read(file)
        }
        throw LibraryScannerError.trackOutsideApprovedFolders
    }

    static func scan(
        locations: [MusicLocation],
        existingTracks: [LocalTrack],
        progress: @escaping @Sendable (ScanUpdate) async -> Void
    ) async throws -> LibraryScanResult {
        let resolvedLocations = try resolve(locations)
        defer { resolvedLocations.forEach { $0.stopAccessing() } }
        let folders = resolvedLocations.map(\.url)
        await progress(ScanUpdate(phase: "Finding supported audio files", completed: 0, total: 0, currentFileName: nil))
        let fileCollectionTask = Task.detached(priority: .userInitiated) {
            try collectAudioFiles(in: folders)
        }
        let collection = try await withTaskCancellationHandler(operation: {
            try await fileCollectionTask.value
        }, onCancel: {
            fileCollectionTask.cancel()
        })
        let files = uniqueFiles(collection.files)
        let existingByPath = Dictionary(existingTracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let reusableTracks = files.compactMap { file -> LocalTrack? in
            guard let track = existingByPath[file.url.path], track.matches(file) else { return nil }
            return track
        }
        let filesToRead = files.filter { file in
            guard let track = existingByPath[file.url.path] else { return true }
            return !track.matches(file)
        }

        await progress(ScanUpdate(
            phase: filesToRead.isEmpty ? "Library is up to date" : "Reading changed audio metadata",
            completed: reusableTracks.count,
            total: files.count,
            currentFileName: nil
        ))
        let scannedTracks = try await readTracks(
            filesToRead,
            sourceFolders: folders,
            completedBeforeReading: reusableTracks.count,
            total: files.count,
            progress: progress
        )
        let tracksByPath = Dictionary((reusableTracks + scannedTracks).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let tracks = files.compactMap { tracksByPath[$0.url.path] }

        await progress(ScanUpdate(phase: "Finishing index", completed: files.count, total: files.count, currentFileName: nil))
        return LibraryScanResult(tracks: tracks, skippedPaths: collection.skippedPaths)
    }

    private static func resolve(_ locations: [MusicLocation]) throws -> [ResolvedLocation] {
        var resolved: [ResolvedLocation] = []
        do {
          for location in locations {
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: location.bookmarkData,
                options: location.usesSecurityScope ? [.withSecurityScope] : [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            guard !isStale else {
                throw LibraryScannerError.reapproveLocation(location.displayName)
            }
            if location.usesSecurityScope {
                guard url.startAccessingSecurityScopedResource() else {
                    throw LibraryScannerError.reapproveLocation(location.displayName)
                }
            }
            resolved.append(ResolvedLocation(url: url, usesSecurityScope: location.usesSecurityScope))
          }
          return resolved
        } catch {
            resolved.forEach { $0.stopAccessing() }
            throw error
        }
    }

    private static func collectAudioFiles(in folders: [URL]) throws -> FileCollection {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey]
        var results: [AudioFileDescriptor] = []
        var skippedPaths: [String] = []

        for folder in folders {
            try Task.checkCancellation()
            guard let enumerator = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { url, _ in
                    skippedPaths.append(url.path)
                    return true
                }
            ) else {
                skippedPaths.append(folder.path)
                continue
            }

            for case let url as URL in enumerator {
                try Task.checkCancellation()
                let values = try? url.resourceValues(forKeys: keys)
                if values?.isDirectory == true {
                    if isExcludedFolder(named: url.lastPathComponent) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values?.isRegularFile == true, isSupportedAudioFile(url) else { continue }
                results.append(AudioFileDescriptor(
                    url: url,
                    fileSize: values?.fileSize.map(Int64.init),
                    modificationDate: values?.contentModificationDate,
                    modificationTimeNanoseconds: values?.contentModificationDate.map { Int64(($0.timeIntervalSince1970 * 1_000_000_000).rounded()) }
                ))
            }
        }
        return FileCollection(files: results, skippedPaths: skippedPaths)
    }

    /// A user can approve both a folder and one of its descendants. Keep the
    /// first descriptor so downstream index entries remain unique and stable.
    private static func uniqueFiles(_ files: [AudioFileDescriptor]) -> [AudioFileDescriptor] {
        var seenPaths = Set<String>()
        return files.filter { seenPaths.insert($0.url.standardizedFileURL.path).inserted }
    }

    private static func readTracks(
        _ files: [AudioFileDescriptor],
        sourceFolders: [URL],
        completedBeforeReading: Int,
        total: Int,
        progress: @escaping @Sendable (ScanUpdate) async -> Void
    ) async throws -> [LocalTrack] {
        guard !files.isEmpty else { return [] }
        let concurrency = min(6, ProcessInfo.processInfo.activeProcessorCount)
        var iterator = files.makeIterator()
        var completed = 0
        var tracks: [LocalTrack] = []
        tracks.reserveCapacity(files.count)

        try await withThrowingTaskGroup(of: LocalTrack?.self) { group in
            for _ in 0..<concurrency {
                guard let file = iterator.next() else { break }
                group.addTask { await readTrack(at: file, sourceFolders: sourceFolders) }
            }

            while let track = try await group.next() {
                try Task.checkCancellation()
                completed += 1
                if let track { tracks.append(track) }
                if completed.isMultiple(of: 100) || completed == files.count {
                    await progress(ScanUpdate(
                        phase: "Reading changed audio metadata",
                        completed: completedBeforeReading + completed,
                        total: total,
                        currentFileName: track.map { URL(fileURLWithPath: $0.path).lastPathComponent }
                    ))
                }
                if let file = iterator.next() {
                    group.addTask { await readTrack(at: file, sourceFolders: sourceFolders) }
                }
            }
        }
        return tracks
    }

    private static func readTrack(at file: AudioFileDescriptor, sourceFolders: [URL], requireAudio: Bool = false) async -> LocalTrack? {
        let url = file.url
        let asset = AVURLAsset(url: url)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        let duration = try? await asset.load(.duration)
        let audioTracks = try? await asset.loadTracks(withMediaType: .audio)
        if requireAudio && audioTracks?.isEmpty != false { return nil }
        let dataRate: Float?
        if let audioTrack = audioTracks?.first {
            dataRate = try? await audioTrack.load(.estimatedDataRate)
        } else {
            dataRate = nil
        }
        let title = await metadataString(for: metadata.first(where: { $0.commonKey?.rawValue == "title" }))
            ?? url.deletingPathExtension().lastPathComponent
        let artist = await metadataString(for: metadata.first(where: { $0.commonKey?.rawValue == "artist" })) ?? ""
        let items = (try? await asset.load(.metadata)) ?? []
        let bpm = await taggedBPM(in: items) ?? audioFileBPM(at: url)
        let genre = await metadataString(for: items.first { item in
            let key = (item.key as? String)?.lowercased() ?? ""
            return item.identifier == .id3MetadataContentType || item.identifier == .iTunesMetadataUserGenre
                || ["tco", "tcon", "©gen", "genre"].contains(key)
        })
        let date = await metadataString(for: items.first { item in
            let key = (item.key as? String)?.lowercased() ?? ""
            return item.identifier == .id3MetadataYear || item.identifier == .id3MetadataRecordingTime
                || item.identifier == .iTunesMetadataReleaseDate
                || ["tye", "tyer", "tdrc", "©day", "date", "year"].contains(key)
        })
        let year = String((date ?? "").prefix(4))
        var tags = TrackTags(genre: genre ?? "", year: TrackTags(year: year).valid ? year : "").cleaned
        if (tags.genre.isEmpty || tags.year.isEmpty), TrackTagEditor.supports(url.pathExtension),
           let onDisk = try? TrackTagEditor.inspect(url).tags {
            tags = tags.applying(onDisk.cleaned, replacingExisting: false)
        }
        let sourceFolder = sourceFolders.first(where: { url.path.hasPrefix($0.path) })?.lastPathComponent ?? "Music"

        return LocalTrack(
            path: url.path,
            artist: artist,
            title: title,
            fileType: url.pathExtension.uppercased(),
            duration: duration?.seconds.isFinite == true ? duration?.seconds : nil,
            bitrateKbps: dataRate.map { Int(($0 / 1_000).rounded()) },
            sourceFolder: sourceFolder,
            bpm: bpm,
            didReadBPM: true,
            fileSize: file.fileSize,
            modificationDate: file.modificationDate,
            modificationTimeNanoseconds: file.modificationTimeNanoseconds,
            indexedTags: tags
        )
    }

    private static func taggedBPM(in items: [AVMetadataItem]) async -> Double? {
        for item in items {
            let key = (item.key as? String)?.lowercased() ?? ""
            guard item.identifier == .id3MetadataBeatsPerMinute
                || item.identifier == .iTunesMetadataBeatsPerMin
                || ["tbpm", "tmpo", "bpm", "tempo"].contains(key) else { continue }
            if let number = try? await item.load(.numberValue),
               let bpm = parseBPM(number.stringValue) { return bpm }
            if let text = try? await item.load(.stringValue),
               let bpm = parseBPM(text) { return bpm }
        }
        return nil
    }

    private static func audioFileBPM(at url: URL) -> Double? {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return nil }
        defer { AudioFileClose(file) }

        var metadata: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout.size(ofValue: metadata))
        guard AudioFileGetProperty(file, kAudioFilePropertyInfoDictionary, &size, &metadata) == noErr,
              let fields = metadata?.takeRetainedValue() as? [String: String],
              let value = fields[kAFInfoDictionary_Tempo] ?? fields["BPM"] ?? fields["bpm"] else { return nil }
        return parseBPM(value)
    }

    static func parseBPM(_ tag: String) -> Double? {
        let text = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let number = text.hasSuffix("bpm")
            ? text.dropLast(3).trimmingCharacters(in: .whitespacesAndNewlines)
            : text
        guard let bpm = Double(number), bpm.isFinite, bpm > 0 else { return nil }
        return bpm
    }

    private static func metadataString(for item: AVMetadataItem?) async -> String? {
        guard let item else { return nil }
        return try? await item.load(.stringValue)
    }
}

private struct FileCollection: Sendable {
    var files: [AudioFileDescriptor]
    var skippedPaths: [String]
}

private struct AudioFileDescriptor: Sendable {
    let url: URL
    let fileSize: Int64?
    let modificationDate: Date?
    let modificationTimeNanoseconds: Int64?
}

private extension LocalTrack {
    func matches(_ file: AudioFileDescriptor) -> Bool {
        guard didReadBPM, indexedTags != nil, let fileSize, let storedFingerprint = modificationTimeNanoseconds, let currentFingerprint = file.modificationTimeNanoseconds else { return false }
        return self.fileSize == fileSize
            && storedFingerprint == currentFingerprint
    }
}

private struct ResolvedLocation {
    let url: URL
    let usesSecurityScope: Bool

    func stopAccessing() {
        if usesSecurityScope {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

private enum LibraryScannerError: LocalizedError {
    case reapproveLocation(String)
    case trackOutsideApprovedFolders
    case unsupportedTrack

    var errorDescription: String? {
        switch self {
        case let .reapproveLocation(name): "Setlist needs you to approve \(name) again before scanning it."
        case .trackOutsideApprovedFolders: "Choose a track inside an approved music folder. Check Music locations if the folder needs approval again."
        case .unsupportedTrack: "Setlist couldn’t read this as a supported audio file."
        }
    }
}
