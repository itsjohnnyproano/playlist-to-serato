import Foundation

/// A UTF-8 playlist references the original files; it contains no audio.
enum M3UPlaylist {
    static func encode(event: SetlistEvent) throws -> Data {
        let paths = event.requestSongs.compactMap { event.selectedTrackPaths[$0.id.uuidString] }
        guard !paths.isEmpty else { throw SeratoCrate.Error.noTracks }
        var normalized: [String] = []
        for path in paths {
            guard path.hasPrefix("/"), path.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil else {
                throw SeratoCrate.Error.unsupportedPath(path)
            }
            normalized.append(URL(fileURLWithPath: path).standardizedFileURL.path)
        }
        return Data((["#EXTM3U"] + normalized).joined(separator: "\n").appending("\n").utf8)
    }
}
