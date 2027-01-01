import Foundation
import SQLite3

struct SeratoLibraryReader: Sendable {
    struct Crate: Identifiable, Sendable {
        let components: [String]
        let paths: Set<String>
        var isSmart = false
        var orderedReferences: [String] = []
        var id: String { components.joined(separator: "%%") }
    }

    struct TrackDetails: Sendable {
        let title: String
        let artist: String
        let genre: String
        let year: String
        let bpm: Double?
        let duration: TimeInterval?
    }

    struct Result: Sendable {
        let crates: [Crate]
        let knownTracks: Set<String>
        let completeVolumeRoots: Set<String>
        let skipped: Int
        let genres: Set<String>
        var trackDetails: [String: TrackDetails] = [:]
        var libraryReferences: [String] = []

        func references(for crateID: String) -> [String] {
            var refs: [String] = []
            var seen: Set<String> = []
            for crate in crates where crate.id == crateID || crate.id.hasPrefix(crateID + "%%") {
                let ordered = crate.orderedReferences.isEmpty ? crate.paths.sorted() : crate.orderedReferences
                for reference in ordered where seen.insert(reference).inserted { refs.append(reference) }
            }
            return refs
        }

        private static func normalized(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }

        func isOutsideImportedLibrary(_ path: String) -> Bool {
            let parts = URL(fileURLWithPath: path).pathComponents
            let root = parts.count > 2 && parts[1] == "Volumes" ? "/Volumes/" + parts[2] : "/"
            return completeVolumeRoots.contains(root) && !knownTracks.contains(Self.normalized(path))
        }
    }

    static func read(_ folders: [URL]) throws -> Result {
        var crates: [[String]: Set<String>] = [:]
        var knownTracks: Set<String> = []
        var orderedCrates: [Crate] = []
        var trackDetails: [String: TrackDetails] = [:]
        var libraryReferences: [String] = []
        var completeVolumeRoots: Set<String> = []
        var skipped = 0
        var genres: Set<String> = []
        for granted in folders {
            try Task.checkCancellation()
            let scoped = granted.startAccessingSecurityScopedResource()
            defer { if scoped { granted.stopAccessingSecurityScopedResource() } }
            let folder = granted.resolvingSymlinksInPath().standardizedFileURL
            let parts = folder.pathComponents
            let root = URL(fileURLWithPath: parts.count > 2 && parts[1] == "Volumes" ? "/Volumes/" + parts[2] : "/")
            if folder.lastPathComponent == "Library" {
                let library: Result
                do {
                    library = try readDatabase(folder.appendingPathComponent("master.sqlite"))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    library = try readDatabase(folder.appendingPathComponent("root.sqlite"))
                    skipped += 1
                }
                orderedCrates.append(contentsOf: library.crates)
                libraryReferences.append(contentsOf: library.libraryReferences)
                for crate in library.crates {
                    crates[crate.components, default: []].formUnion(crate.paths)
                }
                trackDetails.merge(library.trackDetails) { existing, _ in existing }
                genres.formUnion(library.genres)
                knownTracks.formUnion(library.knownTracks)
                completeVolumeRoots.formUnion(library.completeVolumeRoots)
                continue
            }
            guard folder.lastPathComponent == "_Serato_" else { throw ReadError.wrongFolder }
            let crateFolder = folder.appendingPathComponent("Subcrates", isDirectory: true)
            let files = try FileManager.default.contentsOfDirectory(at: crateFolder, includingPropertiesForKeys: nil)
            var complete = true
            for file in files where file.pathExtension.lowercased() == "crate" {
                try Task.checkCancellation()
                let names = file.deletingPathExtension().lastPathComponent.components(separatedBy: "%%")
                do {
                    let paths = try trackPaths(in: Data(contentsOf: file, options: .mappedIfSafe), pathTag: "ptrk", root: root)
                    crates[names, default: []].formUnion(paths)
                    knownTracks.formUnion(paths)
                } catch {
                    skipped += 1
                    complete = false
                }
            }
            do {
                let file = folder.appendingPathComponent("database V2")
                let paths = try trackPaths(in: Data(contentsOf: file, options: .mappedIfSafe), pathTag: "pfil", root: root)
                knownTracks.formUnion(paths)
                libraryReferences.append(contentsOf: paths.sorted())
                if complete && !paths.isEmpty { completeVolumeRoots.insert(root.path) }
            } catch {
                skipped += 1
            }
        }
        var sorted: [Crate] = []
        for var crate in orderedCrates {
            guard let paths = crates.removeValue(forKey: crate.components) else { continue }
            let supplemental = paths.subtracting(crate.paths).sorted()
            crate = Crate(components: crate.components, paths: paths, isSmart: crate.isSmart,
                          orderedReferences: crate.orderedReferences + supplemental)
            sorted.append(crate)
        }
        sorted += crates.map { Crate(components: $0.key, paths: $0.value) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return Result(crates: sorted, knownTracks: knownTracks, completeVolumeRoots: completeVolumeRoots, skipped: skipped, genres: genres, trackDetails: trackDetails, libraryReferences: unique(libraryReferences))
    }

    static func displayName(_ name: String) -> String {
        name.replacingOccurrences(of: #"\p{Co}[a-fA-F0-9]{32}$"#, with: "", options: .regularExpression)
    }

    private struct Container {
        let name: String
        let type: Int
    }

    static func readDatabase(_ file: URL) throws -> Result {
        var database: OpaquePointer?
        let opened = sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_PRIVATECACHE, nil)
        defer { sqlite3_close(database) }
        guard opened == SQLITE_OK, let database else { throw ReadError.invalidRecords }

        // Keep all three reads in the same snapshot. Read-only access is enforced by SQLite.
        guard sqlite3_exec(database, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw ReadError.invalidRecords }
        defer { _ = sqlite3_exec(database, "ROLLBACK", nil, nil, nil) }

        var children: [Int64: [(Int64, Container)]] = [:]
        var libraryRoot: Int64?
        try select("SELECT id, name, parent_id, type FROM container ORDER BY list_order, id", in: database) { row in
            guard let name = string(row, 1), !name.isEmpty else { return }
            let id = sqlite3_column_int64(row, 0)
            let type = Int(sqlite3_column_int(row, 3))
            if type == 0, name == "Serato Library root" { libraryRoot = id }
            if sqlite3_column_type(row, 2) != SQLITE_NULL {
                let parent = sqlite3_column_int64(row, 2)
                children[parent, default: []].append((id, Container(name: name, type: type)))
            }
        }
        guard let libraryRoot else { throw ReadError.invalidRecords }

        var references: [Int64: String] = [:]
        var knownTracks: Set<String> = []
        var details: [String: TrackDetails] = [:]
        var genres: Set<String> = []
        try select("SELECT id, portable_id, genre, name, artist, year, bpm, length_ms FROM asset", in: database) { row in
            guard let raw = string(row, 1), !raw.isEmpty, !raw.contains("\0"),
                  !raw.split(separator: "/").contains("..") else { return }
            let reference: String
            if raw.contains("://") {
                reference = raw
            } else {
                let path = URL(fileURLWithPath: raw.hasPrefix("/") ? raw : "/" + raw).standardizedFileURL
                reference = path.path.precomposedStringWithCanonicalMapping
                if LibraryScanner.isSupportedAudioFile(path) { knownTracks.insert(reference) }
            }
            references[sqlite3_column_int64(row, 0)] = reference
            let genre = string(row, 2) ?? ""
            if !genre.isEmpty, reference.hasPrefix("/") { genres.insert(genre) }
            details[reference] = TrackDetails(
                title: string(row, 3) ?? "", artist: string(row, 4) ?? "", genre: genre,
                year: string(row, 5) ?? "", bpm: number(row, 6),
                duration: number(row, 7).map { $0 / 1000 }
            )
        }

        var membership: [Int64: [String]] = [:]
        let membershipQuery = file.lastPathComponent == "master.sqlite"
            ? """
              SELECT lc.container_id, ca.asset_id
              FROM container_asset AS ca JOIN location_container AS lc ON ca.location_container_id = lc.id
              ORDER BY ca.list_order, ca.id
              """
            : """
              SELECT ca.container_id, sa.asset_id
              FROM container_asset AS ca JOIN space_asset AS sa ON sa.id = ca.space_asset_id
              ORDER BY ca.list_order, ca.id
              """
        try select(membershipQuery, in: database) { row in
            if let reference = references[sqlite3_column_int64(row, 1)] {
                membership[sqlite3_column_int64(row, 0), default: []].append(reference)
            }
        }

        var crates: [Crate] = []
        var visited: Set<Int64> = [libraryRoot]
        func visit(_ parent: Int64, components: [String]) {
            for (id, container) in children[parent] ?? [] {
                guard container.type == 1 || container.type == 2, visited.insert(id).inserted else { continue }
                let path = components + [container.name]
                let members = membership[id] ?? []
                crates.append(Crate(components: path, paths: Set(members.filter { $0.hasPrefix("/") }),
                                    isSmart: container.type == 2, orderedReferences: members))
                visit(id, components: path)
            }
        }
        visit(libraryRoot, components: [])
        var allReferences: [String] = []
        try select("""
            SELECT sa.asset_id FROM space_asset AS sa
            JOIN container AS root ON sa.space_id = root.space_id
            WHERE root.id = \(libraryRoot)
            ORDER BY sa.id
            """, in: database) { row in
            if let reference = references[sqlite3_column_int64(row, 0)] { allReferences.append(reference) }
        }
        allReferences += crates.flatMap(\.orderedReferences)
        let libraryPaths = unique(allReferences)
        return Result(crates: crates, knownTracks: knownTracks.intersection(libraryPaths),
                      completeVolumeRoots: knownTracks.isEmpty ? [] : ["/"], skipped: 0, genres: genres,
                      trackDetails: details, libraryReferences: libraryPaths)
    }

    private static func unique(_ references: [String]) -> [String] {
        var seen: Set<String> = []
        return references.filter { seen.insert($0).inserted }
    }

    private static func select(_ query: String, in database: OpaquePointer, read: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, let statement
        else { throw ReadError.invalidRecords }
        while true {
            try Task.checkCancellation()
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return }
            guard step == SQLITE_ROW else { throw ReadError.invalidRecords }
            read(statement)
        }
    }

    private static func string(_ row: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_text(row, index).map { String(cString: $0) }
    }

    private static func number(_ row: OpaquePointer, _ index: Int32) -> Double? {
        guard sqlite3_column_type(row, index) != SQLITE_NULL else { return nil }
        let value = sqlite3_column_double(row, index)
        return value.isFinite && value > 0 ? value : nil
    }

    static func trackPaths(in data: Data, pathTag: String, root: URL) throws -> Set<String> {
        let top = try records(in: data, bounds: data.startIndex..<data.endIndex)
        guard top.first?.tag == "vrsn" else { throw ReadError.invalidRecords }
        var paths: Set<String> = []
        for track in top where track.tag == "otrk" {
            let fields = try records(in: data, bounds: track.payload)
            guard let range = fields.first(where: { $0.tag == pathTag })?.payload,
                  let path = String(data: data[range], encoding: .utf16BigEndian),
                  !path.isEmpty, !path.contains("\0") else { throw ReadError.invalidRecords }
            let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
            guard !relative.split(separator: "/").contains("..") else { throw ReadError.invalidRecords }
            let resolved = path.hasPrefix("/Volumes/") ? URL(fileURLWithPath: path)
                : root.appendingPathComponent(relative)
            paths.insert(resolved.standardizedFileURL.path.precomposedStringWithCanonicalMapping)
        }
        return paths
    }

    private static func records(in data: Data, bounds: Range<Int>) throws -> [(tag: String, payload: Range<Int>)] {
        var start = bounds.lowerBound
        var records: [(String, Range<Int>)] = []
        while start < bounds.upperBound {
            guard bounds.upperBound - start >= 8,
                  let tag = String(data: data[start..<start + 4], encoding: .ascii)
            else { throw ReadError.invalidRecords }
            let size = data[start + 4..<start + 8].reduce(0) { ($0 << 8) | Int($1) }
            start += 8
            guard size <= bounds.upperBound - start else { throw ReadError.invalidRecords }
            records.append((tag, start..<start + size))
            start += size
        }
        return records
    }

    enum ReadError: LocalizedError {
        case wrongFolder, invalidRecords
        var errorDescription: String? {
            switch self {
            case .wrongFolder: "Choose Serato’s Library folder or a legacy _Serato_ folder."
            case .invalidRecords: "Setlist couldn’t read this Serato file."
            }
        }
    }
}
