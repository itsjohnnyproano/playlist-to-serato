import Foundation

struct CSVRequestDocument: Sendable {
    struct Preview {
        let songs: [RequestedSong]
        let skippedRows: Int
    }

    private let rows: [[String]]
    private static let columnLimit = 256
    let columnCount: Int

    init(text: String) throws {
        rows = try Self.parse(text)
        guard let widest = rows.map(\.count).max() else { throw ImportError.empty }
        columnCount = widest
    }

    static func read(from url: URL) throws -> Self {
        guard url.isFileURL, url.pathExtension.lowercased() == "csv" else { throw ImportError.notCSV }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let byteLimit = 5 * 1024 * 1024
        let data = try file.read(upToCount: byteLimit + 1) ?? Data()
        guard data.count <= byteLimit else { throw ImportError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw ImportError.invalidEncoding }
        return try Self(text: text)
    }

    func columnLabel(_ column: Int, hasHeader: Bool) -> String {
        let name = hasHeader ? Self.cell(in: rows[0], at: column) : ""
        return name.isEmpty ? "Column \(column + 1)" : "\(name) · Column \(column + 1)"
    }

    func suggestedColumns(hasHeader: Bool) -> (title: Int?, artist: Int?) {
        guard hasHeader else { return (nil, nil) }
        let names = rows[0].map { $0.lowercased().filter(\.isLetter) }
        let titles = ["title", "tracktitle", "trackname", "track", "song", "songtitle", "songname"]
        let artists = ["artist", "artists", "artistname", "artistnames", "trackartist", "trackartists", "trackartistname", "trackartistnames"]
        return (names.firstIndex(where: titles.contains), names.firstIndex(where: artists.contains))
    }

    func preview(title: Int, artist: Int?, hasHeader: Bool) -> Preview {
        let records = rows.dropFirst(hasHeader ? 1 : 0)
        let songs = records.compactMap { row -> RequestedSong? in
            let title = Self.cell(in: row, at: title)
            guard !title.isEmpty else { return nil }
            let artist = artist.map { Self.cell(in: row, at: $0) } ?? ""
            return RequestedSong(artist: artist, title: title)
        }
        return Preview(songs: songs, skippedRows: records.count - songs.count)
    }

    private static func cell(in row: [String], at column: Int) -> String {
        guard row.indices.contains(column) else { return "" }
        return row[column].split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private enum FieldState {
        case start, unquoted, quoted, afterQuote
    }

    private static func parse(_ text: String) throws -> [[String]] {
        var state = FieldState.start
        var field = ""
        var row: [String] = []
        var rows: [[String]] = []
        var record = 1

        func finishField() throws {
            guard row.count < columnLimit else { throw ImportError.tooManyColumns(record) }
            row.append(field)
            field = ""
            state = .start
        }

        func finishRecord() throws {
            try finishField()
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                rows.append(row)
            }
            row = []
            record += 1
        }

        for character in text.dropFirst(text.first == "\u{FEFF}" ? 1 : 0) {
            switch (state, character) {
            case (.quoted, "\""):
                state = .afterQuote
            case (.quoted, _):
                field.append(character)
            case (.afterQuote, "\""):
                field.append("\"")
                state = .quoted
            case (_, ","):
                try finishField()
            case (_, "\n"), (_, "\r"), (_, "\r\n"):
                try finishRecord()
            case (.start, "\""):
                state = .quoted
            case (_, "\""), (.afterQuote, _):
                throw ImportError.malformed(record)
            default:
                field.append(character)
                state = .unquoted
            }
        }

        guard state != .quoted else { throw ImportError.malformed(record) }
        try finishRecord()
        return rows
    }

    enum ImportError: LocalizedError {
        case empty, notCSV, invalidEncoding, tooLarge, malformed(Int), tooManyColumns(Int)

        var errorDescription: String? {
            switch self {
            case .empty: "The CSV has no rows."
            case .notCSV: "Choose a .csv file."
            case .invalidEncoding: "Save the file as CSV UTF-8 and try again."
            case .tooLarge: "Choose a CSV file smaller than 5 MB."
            case .malformed(let record): "Check the quotation marks in CSV record \(record), then try again."
            case .tooManyColumns(let record): "CSV record \(record) exceeds the \(CSVRequestDocument.columnLimit)-column limit. Remove unused columns and try again."
            }
        }
    }
}
