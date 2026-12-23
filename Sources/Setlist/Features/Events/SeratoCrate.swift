import Foundation

/// Encodes a crate for tracks on the Mac's startup volume. The crate contains
/// references only; encoding does not open or change any audio files.
enum SeratoCrate {
    enum Error: Swift.Error, Equatable {
        case noTracks
        case unsupportedPath(String)
    }

    /// Creates a new, uniquely named temporary directory for review. No Serato
    /// folder is accessed and no existing file is replaced.
    static func createTemporaryTestCrate(event: SetlistEvent) throws -> URL {
        let data = try encode(event: event)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Setlist-Crate-Test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let destination = directory.appendingPathComponent("Setlist Test.crate")
        try data.write(to: destination, options: .withoutOverwriting)
        return destination
    }

    static func encode(event: SetlistEvent) throws -> Data {
        let paths = event.requestSongs.compactMap { event.selectedTrackPaths[$0.id.uuidString] }
        guard !paths.isEmpty else { throw Error.noTracks }
        var output = record("vrsn", Data("1.0/Serato ScratchLive Crate".utf16BigEndian))
        for path in paths {
            guard path.hasPrefix("/"), !path.hasPrefix("/Volumes/"),
                  URL(fileURLWithPath: path).standardizedFileURL.path == path,
                  !path.contains("\0") else { throw Error.unsupportedPath(path) }
            let relativePath = String(path.dropFirst())
            output.append(record("otrk", record("ptrk", Data(relativePath.utf16BigEndian))))
        }
        return output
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
