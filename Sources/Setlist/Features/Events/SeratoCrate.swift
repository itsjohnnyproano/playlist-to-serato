import Foundation
import AppKit
import Darwin

/// Encodes a crate for tracks on one mounted volume. The crate contains
/// references only; encoding does not open or change any audio files.
enum SeratoCrate {
    struct VolumeGroup: Equatable {
        let root: URL
        var paths: [String]
    }
    enum Error: LocalizedError, Equatable {
        case noTracks
        case unsupportedPath(String)
        case unavailableTrack
        case unapprovedTrack
        case invalidName
        case invalidDestination
        case seratoRunning
        case recoveryRequired
        case invalidJournal
        case writerBusy
        case unsupportedDrive(String)
        case reconnect(String)
        case unverified(String)
        case interruptedCreation(String)
        case expiredMusicLocation(String)
        case volumesChanged
        case crateNameChanged

        var errorDescription: String? {
            switch self {
            case .noTracks: "Choose at least one track before creating a crate."
            case .unsupportedPath: "A selected track has an unsupported location. Reconnect its drive and select the track again."
            case .unavailableTrack: "A selected music file is unavailable. Reconnect its location and choose it again."
            case .unapprovedTrack: "A selected track is outside your approved music locations. Add its folder or choose another track."
            case .invalidName: "Choose a shorter crate name without slashes, colons, control characters, %% or the prefixes .setlist- and ._."
            case .invalidDestination: "Select the Subcrates folder in _Serato_ on the same drive as the selected tracks."
            case .seratoRunning: "Quit Serato completely before creating or recovering a crate, then try again."
            case .recoveryRequired: "Keep Serato closed. Choose Recover interrupted crate to check the previous export before creating another crate."
            case .invalidJournal: "Setlist can’t verify its recovery record. Keep Serato closed. Preserve Setlist/Crate Recovery in Application Support and your Subcrates folders for manual review."
            case .writerBusy: "Another crate operation is in progress. Wait for it to finish, then try again."
            case .unsupportedDrive(let path): "This drive doesn’t support safe crate creation at \(path). Keep Serato closed and choose Recover interrupted crate to clear verified temporary files. Use Export M3U playlist for this drive."
            case .reconnect(let path): "Keep Serato closed. Reconnect the original drive at its original location and authorize this folder again, then choose Recover interrupted crate. Setlist needs to verify \(path)."
            case .unverified(let path): "Setlist can’t verify \(path). Keep Serato closed. Check the original drive and permissions. Press Command-Shift-Period in Finder to see hidden files. Preserve changed files and the recovery record for manual review."
            case .interruptedCreation(let folder): "Unrecognized Setlist files in \(folder). Keep Serato closed. Press Command-Shift-Period in Finder to inspect hidden .setlist- items. Preserve them for manual review. A crate name alone can’t verify ownership."
            case .expiredMusicLocation(let name): "Setlist can’t access ‘\(name)’. Reconnect the drive if needed, then add that folder again in Music locations."
            case .volumesChanged: "Connected drives changed. Keep Serato closed, reconnect the original drives and choose Recover interrupted crate before trying again."
            case .crateNameChanged: "Another crate has the same name on a connected drive. Keep Serato closed. Check all Subcrates folders for conflicts before choosing Recover interrupted crate."
            }
        }
    }

    @MainActor
    static func create(event: SetlistEvent, name: String, destinations: [URL], approvedRoots: [URL], collisionDirectories: [URL], volumeSnapshot: Set<String>) throws -> [URL] {
        guard !seratoIsRunning() else { throw Error.seratoRunning }
        try validateApprovedTracks(event: event, approvedRoots: approvedRoots)
        try validateTracks(event: event)
        let groups = try planVolumes(event: event, volumeForPath: mountedVolume)
        guard groups.count == destinations.count else { throw Error.invalidDestination }
        var parts: [(Data, URL)] = []
        for (group, destination) in zip(groups, destinations) {
            let expected = try destinationForVolume(group.root)
            guard destination.resolvingSymlinksInPath().standardizedFileURL == expected.resolvingSymlinksInPath().standardizedFileURL else { throw Error.invalidDestination }
            parts.append((try encodePaths(group.paths, volumeRoot: group.root), destination))
        }
        let expectedDirectories = try mountedSearchRoots().map { try destinationForVolume($0).standardizedFileURL.path }
        guard Set(expectedDirectories) == Set(collisionDirectories.map { $0.standardizedFileURL.path }) else { throw Error.invalidDestination }
        return try writer(snapshot: volumeSnapshot).writeNewParts(parts, name: name, collisionDirectories: collisionDirectories)
    }

    @MainActor
    static func writer(snapshot: Set<String>) throws -> CrateWriter {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return CrateWriter(journalDirectory: support.appendingPathComponent("Setlist/Crate Recovery", isDirectory: true),
                           checkRunning: seratoIsRunning, validateEnvironment: {
            guard try Set(mountedSearchRoots().map(\.path)) == snapshot else { throw Error.volumesChanged }
        })
    }

    /// Search the startup disk and every visible mounted volume. If a volume is
    /// unreadable, creation fails rather than assuming it has no crates.
    static func mountedSearchRoots() throws -> [URL] {
        guard let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) else { throw Error.invalidDestination }
        let external = volumes.map(\.standardizedFileURL).filter(isSearchableMountedVolume)
        return [URL(fileURLWithPath: "/", isDirectory: true)] + external.sorted { $0.path < $1.path }
    }

    static func isSearchableMountedVolume(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard path != "/" else { return false }
        // These are macOS system mounts, simulator images, and Time Machine
        // snapshots, not independent Serato library volumes.
        return !["/System/Volumes/", "/Library/Developer/CoreSimulator/", "/Volumes/com.apple.TimeMachine.localsnapshots/"].contains { path.hasPrefix($0) }
    }

    static func destinationForVolume(_ root: URL) throws -> URL {
        let expected: URL
        if root.path == "/" {
            guard let home = getpwuid(getuid())?.pointee.pw_dir else { throw Error.invalidDestination }
            expected = URL(fileURLWithFileSystemRepresentation: home, isDirectory: true, relativeTo: nil)
                .appendingPathComponent("Music/_Serato_/Subcrates", isDirectory: true)
        } else {
            expected = root.appendingPathComponent("_Serato_/Subcrates", isDirectory: true)
            guard expected.resolvingSymlinksInPath().standardizedFileURL == expected.standardizedFileURL else { throw Error.invalidDestination }
        }
        return expected
    }

    static func containsTrack(_ path: String, under root: String) -> Bool {
        root == "/" || path == root || path.hasPrefix(root + "/")
    }

    static func validateApprovedTracks(
        event: SetlistEvent,
        approvedRoots: [URL],
        expiredLocations: [(path: String, name: String)] = []
    ) throws {
        let roots = approvedRoots.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        for path in selectedPaths(event: event) {
            let file = URL(fileURLWithPath: path)
            let resolved = file.resolvingSymlinksInPath().standardizedFileURL.path
            if roots.contains(where: { containsTrack(resolved, under: $0) }) { continue }
            // Expired bookmarks only inform the error. They never grant access.
            if let expired = expiredLocations.first(where: { containsTrack(file.standardizedFileURL.path, under: $0.path) }) {
                throw Error.expiredMusicLocation(expired.name)
            }
            throw Error.unapprovedTrack
        }
    }

    @MainActor
    private static func seratoIsRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            let name = app.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
            return name.hasPrefix("serato dj") || (app.bundleIdentifier?.lowercased().contains("serato") == true && name.contains("dj"))
        }
    }

    @MainActor
    static func requireSeratoClosed() throws {
        guard !seratoIsRunning() else { throw Error.seratoRunning }
    }

    /// Creates a new, uniquely named temporary directory for review. No Serato
    /// folder is accessed and no existing file is replaced.
    static func createTemporaryTestCrate(event: SetlistEvent) throws -> URL {
        let data = try encode(event: event)
        try validateTracks(event: event)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Setlist-Crate-Test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let destination = directory.appendingPathComponent("Setlist Test.crate")
        try data.write(to: destination, options: .withoutOverwriting)
        return destination
    }

    static func validateTracks(event: SetlistEvent) throws {
        for path in selectedPaths(event: event) {
            let url = URL(fileURLWithPath: path)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey]),
                  values.isRegularFile == true, values.isReadable == true else { throw Error.unavailableTrack }
        }
    }

    /// Plans one volume-relative group per mounted volume, preserving the
    /// request order within each group. This does not write to any drive.
    static func planVolumes(event: SetlistEvent, volumeForPath: (URL) throws -> URL) throws -> [VolumeGroup] {
        let paths = selectedPaths(event: event)
        guard !paths.isEmpty else { throw Error.noTracks }
        var groups: [VolumeGroup] = []
        for originalPath in paths {
            let file = URL(fileURLWithPath: originalPath).standardizedFileURL
            guard originalPath.hasPrefix("/"), !originalPath.contains("\0") else { throw Error.unsupportedPath(originalPath) }
            let path = file.path
            let root = try volumeForPath(file).standardizedFileURL
            let prefix = root.path == "/" ? "/" : root.path + "/"
            guard path.hasPrefix(prefix), path.count > prefix.count,
                  !(root.path == "/" && path.hasPrefix("/Volumes/")) else { throw Error.unsupportedPath(path) }
            if let index = groups.firstIndex(where: { $0.root == root }) {
                groups[index].paths.append(path)
            } else {
                groups.append(VolumeGroup(root: root, paths: [path]))
            }
        }
        return groups
    }

    static func mountedVolume(for file: URL) throws -> URL {
        guard let root = try file.resourceValues(forKeys: [.volumeURLKey]).volume else { throw Error.unavailableTrack }
        return root
    }

    static func encode(event: SetlistEvent) throws -> Data {
        try encodeSingleVolume(event: event, volumeRoot: URL(fileURLWithPath: "/", isDirectory: true))
    }

    /// Format a single volume's track references. Callers must resolve and
    /// verify the real mounted volume before allowing any external-drive write.
    static func encodeSingleVolume(event: SetlistEvent, volumeRoot: URL) throws -> Data {
        try encodePaths(selectedPaths(event: event), volumeRoot: volumeRoot)
    }

    static func encodePaths(_ paths: [String], volumeRoot: URL) throws -> Data {
        guard !paths.isEmpty else { throw Error.noTracks }
        let root = volumeRoot.standardizedFileURL.path
        guard root.hasPrefix("/"), root == "/" || !root.hasSuffix("/") else { throw Error.invalidDestination }
        var output = record("vrsn", Data("1.0/Serato ScratchLive Crate".utf16BigEndian))
        for path in paths {
            let prefix = root == "/" ? "/" : root + "/"
            guard path.hasPrefix(prefix), path.count > prefix.count,
                  !(root == "/" && path.hasPrefix("/Volumes/")),
                  URL(fileURLWithPath: path).standardizedFileURL.path == path,
                  !path.contains("\0") else { throw Error.unsupportedPath(path) }
            let relativePath = String(path.dropFirst(prefix.count))
            output.append(record("otrk", record("ptrk", Data(relativePath.utf16BigEndian))))
        }
        return output
    }

    private static func selectedPaths(event: SetlistEvent) -> [String] {
        event.requestSongs.compactMap { event.selectedTrackPaths[$0.id.uuidString] }
    }

    private static func record(_ tag: String, _ payload: Data) -> Data {
        var data = Data(tag.utf8)
        var size = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &size) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }
}

private extension String {
    var utf16BigEndian: [UInt8] {
        utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
    }
}
