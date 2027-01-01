import Darwin
import Foundation

struct TrackTags: Codable, Hashable, Sendable {
    var genre = ""
    var year = ""

    var cleaned: TrackTags {
        TrackTags(genre: genre.trimmingCharacters(in: .whitespacesAndNewlines),
                  year: year.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func applying(_ proposal: TrackTags, replacingExisting: Bool) -> TrackTags {
        TrackTags(
            genre: !proposal.genre.isEmpty && (replacingExisting || genre.isEmpty) ? proposal.genre : genre,
            year: !proposal.year.isEmpty && (replacingExisting || year.isEmpty) ? proposal.year : year
        )
    }

    var valid: Bool {
        genre.utf8.count <= 512 && !genre.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            && (year.isEmpty || (year.utf8.count == 4 && year.utf8.allSatisfy { (48...57).contains($0) }
                && Int(year).map { $0 >= 1000 } == true))
    }
}

enum TrackTagEditor {
    static func supports(_ fileType: String) -> Bool { ["MP3", "WAV", "AIFF", "AIF", "FLAC", "M4A"].contains(fileType.uppercased()) }

    enum Failure: LocalizedError {
        case unsupported, changed, invalid, wrongFolder

        var errorDescription: String? {
            switch self {
            case .unsupported: "This file can’t be edited safely. Setlist checks the file structure before editing MP3, WAV, AIFF, FLAC, and M4A tags."
            case .changed: "The file changed since you opened the editor. Reopen it before saving."
            case .invalid: "Enter a four-digit year and a genre of up to 512 bytes."
            case .wrongFolder: "Select the folder that directly contains this track."
            }
        }
    }

    struct Snapshot: Sendable {
        let file: URL
        let tags: TrackTags
        fileprivate let fingerprint: Fingerprint
    }

    fileprivate struct Fingerprint: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let changedSeconds: Int
        let changedNanoseconds: Int

        init(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_nlink == 1, info.st_size > 0, info.st_size <= 100 * 1024 * 1024 else {
                throw Failure.unsupported
            }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    static func inspect(_ file: URL) throws -> Snapshot {
        guard supports(file.pathExtension) else { throw Failure.unsupported }
        let fingerprint = try Fingerprint(file)
        let tags = try tagData(in: file).tags
        guard try Fingerprint(file) == fingerprint else { throw Failure.changed }
        return Snapshot(file: file, tags: tags, fingerprint: fingerprint)
    }

    static func save(_ proposal: TrackTags, from snapshot: Snapshot, in folder: URL, includingSubfolders: Bool = false) throws {
        let cleaned = proposal.cleaned
        let tags = TrackTags(
            genre: proposal.genre == snapshot.tags.genre ? snapshot.tags.genre : cleaned.genre,
            year: proposal.year == snapshot.tags.year ? snapshot.tags.year : cleaned.year
        )
        guard tags.valid else { throw Failure.invalid }
        guard tags != snapshot.tags else { return }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let parent = snapshot.file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        guard parent.path == root.path
            || (includingSubfolders && parent.pathComponents.starts(with: root.pathComponents))
        else { throw Failure.wrongFolder }

        var coordinationError: NSError?
        var result: Result<Void, any Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: snapshot.file, options: .forReplacing, error: &coordinationError) { file in
            result = Result {
                guard try Fingerprint(file) == snapshot.fingerprint else { throw Failure.changed }
                let updated = try tagData(in: file).applying(tags)
                let staging = file.deletingLastPathComponent().appendingPathComponent(".setlist-tags-\(UUID().uuidString).\(file.pathExtension)")
                try updated.write(to: staging, options: .withoutOverwriting)
                defer { try? FileManager.default.removeItem(at: staging) }
                guard try Fingerprint(file) == snapshot.fingerprint else { throw Failure.changed }
                _ = try FileManager.default.replaceItemAt(file, withItemAt: staging)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Failure.changed }
        try result.get()
    }

    private protocol TagData {
        var tags: TrackTags { get throws }
        func applying(_ tags: TrackTags) throws -> Data
    }

    private static func tagData(in file: URL) throws -> any TagData {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        switch file.pathExtension.lowercased() {
        case "wav": return try ChunkedAudio(data, littleEndian: true)
        case "aif", "aiff": return try ChunkedAudio(data, littleEndian: false)
        case "flac": return try FLAC(data)
        case "m4a": return try MPEG4(data)
        default: return try ID3(data)
        }
    }

    private struct ChunkedAudio: TagData {
        let data: Data
        let littleEndian: Bool
        let tag: ID3
        let tagRange: Range<Int>?

        init(_ data: Data, littleEndian: Bool) throws {
            guard data.count >= 12,
                  data.starts(with: littleEndian ? Array("RIFF".utf8) : Array("FORM".utf8)),
                  (littleEndian ? ["WAVE"] : ["AIFF", "AIFC"]).contains(String(decoding: data[8..<12], as: UTF8.self)),
                  TrackTagEditor.size(data[4..<8], littleEndian: littleEndian) == data.count - 8
            else { throw Failure.unsupported }
            var offset = 12
            var tagRange: Range<Int>?
            var tag = try ID3(Data(), embedded: true)
            var foundAudio = false
            while offset < data.count {
                guard data.count - offset >= 8 else { throw Failure.unsupported }
                let kind = String(decoding: data[offset..<offset + 4], as: UTF8.self)
                let size = TrackTagEditor.size(data[offset + 4..<offset + 8], littleEndian: littleEndian)
                let start = offset + 8
                guard size + size % 2 <= data.count - start else { throw Failure.unsupported }
                let end = start + size + size % 2
                if kind.lowercased() == "id3 " {
                    guard tagRange == nil, data[start..<start + size].starts(with: [73, 68, 51])
                    else { throw Failure.unsupported }
                    tag = try ID3(Data(data[start..<start + size]), embedded: true)
                    tagRange = offset..<end
                } else if kind == (littleEndian ? "data" : "SSND") {
                    foundAudio = true
                } else if littleEndian, kind == "LIST", size >= 4,
                          data[start..<start + 4].elementsEqual("INFO".utf8) {
                    // Avoid writing competing values when a WAV already stores these fields in RIFF INFO.
                    var field = start + 4
                    while field < start + size {
                        guard start + size - field >= 8 else { throw Failure.unsupported }
                        let name = String(decoding: data[field..<field + 4], as: UTF8.self)
                        guard name != "IGNR", name != "ICRD" else { throw Failure.unsupported }
                        let length = TrackTagEditor.size(data[field + 4..<field + 8], littleEndian: true)
                        field += 8 + length + length % 2
                        guard field <= start + size else { throw Failure.unsupported }
                    }
                }
                offset = end
            }
            guard foundAudio else { throw Failure.unsupported }
            self.data = data
            self.littleEndian = littleEndian
            self.tag = tag
            self.tagRange = tagRange
        }

        var tags: TrackTags { get throws { try tag.tags } }

        func applying(_ tags: TrackTags) throws -> Data {
            let payload = try tag.applying(tags)
            let range = tagRange ?? data.endIndex..<data.endIndex
            var updated = Data(data[..<range.lowerBound])
            updated.append(contentsOf: littleEndian ? "id3 ".utf8 : "ID3 ".utf8)
            updated.append(contentsOf: TrackTagEditor.bytes(payload.count, littleEndian: littleEndian))
            updated.append(payload)
            if !payload.count.isMultiple(of: 2) { updated.append(0) }
            updated.append(data[range.upperBound...])
            updated.replaceSubrange(4..<8, with: TrackTagEditor.bytes(updated.count - 8, littleEndian: littleEndian))
            return updated
        }
    }

    private struct FLAC: TagData {
        let data: Data
        let audioOffset: Int
        let blocks: [(kind: UInt8, payload: Range<Int>)]
        let vendor: Data
        let comments: [String]

        init(_ data: Data) throws {
            guard data.starts(with: "fLaC".utf8) else { throw Failure.unsupported }
            var offset = 4
            var blocks: [(kind: UInt8, payload: Range<Int>)] = []
            var foundLast = false
            while !foundLast {
                guard data.count - offset >= 4 else { throw Failure.unsupported }
                let flags = data[offset]
                let length = TrackTagEditor.size(data[offset + 1..<offset + 4], littleEndian: false)
                offset += 4
                guard length <= data.count - offset, flags & 0x7f != 127 else { throw Failure.unsupported }
                blocks.append((flags & 0x7f, offset..<offset + length))
                offset += length
                foundLast = flags & 0x80 != 0
            }
            guard blocks.first?.kind == 0, blocks.first?.payload.count == 34, data.count - offset >= 2,
                  data[offset] == 0xff, data[offset + 1] & 0xfe == 0xf8 else { throw Failure.unsupported }
            let fields = blocks.filter { $0.kind == 4 }
            guard fields.count <= 1 else { throw Failure.unsupported }
            if let range = fields.first?.payload {
                var cursor = range.lowerBound
                func integer() throws -> Int {
                    guard range.upperBound - cursor >= 4 else { throw Failure.unsupported }
                    defer { cursor += 4 }
                    return TrackTagEditor.size(data[cursor..<cursor + 4], littleEndian: true)
                }
                func field() throws -> Data {
                    let count = try integer()
                    guard count <= range.upperBound - cursor else { throw Failure.unsupported }
                    defer { cursor += count }
                    return Data(data[cursor..<cursor + count])
                }
                vendor = try field()
                let count = try integer()
                guard count <= (range.upperBound - cursor) / 4 else { throw Failure.unsupported }
                comments = try (0..<count).map { _ in
                    guard let value = String(data: try field(), encoding: .utf8), value.contains("=")
                    else { throw Failure.unsupported }
                    return value
                }
                guard cursor == range.upperBound else { throw Failure.unsupported }
            } else {
                vendor = Data("Setlist".utf8)
                comments = []
            }
            self.data = data
            self.audioOffset = offset
            self.blocks = blocks
        }

        private func fieldName(_ comment: String) -> String {
            String(comment.prefix { $0 != "=" }).uppercased()
        }

        private func value(_ keys: Set<String>) throws -> String {
            let values = Set(comments.filter { keys.contains(fieldName($0)) }
                .map { String($0.drop { $0 != "=" }.dropFirst()) })
            guard values.count <= 1 else { throw Failure.unsupported }
            return values.first ?? ""
        }

        var tags: TrackTags {
            get throws {
                let date = try value(["DATE", "YEAR"])
                let year = String(date.prefix(4))
                guard TrackTags(year: year).valid else { throw Failure.unsupported }
                return TrackTags(genre: try value(["GENRE"]), year: year)
            }
        }

        func applying(_ tags: TrackTags) throws -> Data {
            let old = try self.tags
            var retained = comments.filter { comment in
                let key = fieldName(comment)
                return !(key == "GENRE" && tags.genre != old.genre)
                    && !(["DATE", "YEAR"].contains(key) && tags.year != old.year)
            }
            if tags.genre != old.genre, !tags.genre.isEmpty { retained.append("GENRE=" + tags.genre) }
            if tags.year != old.year, !tags.year.isEmpty { retained.append("DATE=" + tags.year) }
            var payload = Data(TrackTagEditor.bytes(vendor.count, littleEndian: true))
            payload.append(vendor)
            payload.append(contentsOf: TrackTagEditor.bytes(retained.count, littleEndian: true))
            for field in retained {
                payload.append(contentsOf: TrackTagEditor.bytes(field.utf8.count, littleEndian: true))
                payload.append(contentsOf: field.utf8)
            }
            guard payload.count <= 0xffffff else { throw Failure.unsupported }
            var updated = Data("fLaC".utf8)
            let existing = blocks.firstIndex { $0.kind == 4 }
            for (index, block) in blocks.enumerated() {
                let last = index == blocks.count - 1 && existing != nil
                let contents = block.kind == 4 ? payload : Data(data[block.payload])
                updated.append(block.kind | (last ? 0x80 : 0))
                updated.append(contentsOf: TrackTagEditor.bytes(contents.count, littleEndian: false).suffix(3))
                updated.append(contents)
            }
            if existing == nil {
                updated.append(0x84)
                updated.append(contentsOf: TrackTagEditor.bytes(payload.count, littleEndian: false).suffix(3))
                updated.append(payload)
            }
            updated.append(data[audioOffset...])
            return updated
        }
    }

    private struct MPEG4: TagData {
        private struct Atom {
            let name: String
            let range: Range<Int>
            var payload: Range<Int> { range.lowerBound + 8..<range.upperBound }
        }

        private let data: Data
        private let movie: Atom
        private let userData: Atom?
        private let metadata: Atom?
        private let items: Atom?
        private let fields: [Atom]

        init(_ data: Data) throws {
            let top = try Self.atoms(in: data, range: data.startIndex..<data.endIndex)
            guard top.first?.name == "ftyp", top.contains(where: { $0.name == "mdat" }),
                  !top.contains(where: { ["moof", "mfra", "sidx"].contains($0.name) }),
                  let movie = try Self.single("moov", in: top) else { throw Failure.unsupported }
            let movieChildren = try Self.atoms(in: data, range: movie.payload)
            guard !movieChildren.contains(where: { ["cmov", "mvex", "meta"].contains($0.name) }),
                  movieChildren.contains(where: { $0.name == "trak" }) else { throw Failure.unsupported }
            let userData = try Self.single("udta", in: movieChildren)
            let metadata = try userData.flatMap {
                try Self.single("meta", in: Self.atoms(in: data, range: $0.payload))
            }
            let items = try metadata.flatMap { meta in
                guard meta.payload.count >= 4 else { throw Failure.unsupported }
                let children = try Self.atoms(in: data, range: meta.payload.lowerBound + 4..<meta.payload.upperBound)
                guard !children.contains(where: { !["ilst", "hdlr", "free"].contains($0.name) })
                else { throw Failure.unsupported }
                return try Self.single("ilst", in: children)
            }
            self.data = data
            self.movie = movie
            self.userData = userData
            self.metadata = metadata
            self.items = items
            fields = try items.map { try Self.atoms(in: data, range: $0.payload) } ?? []
            guard !fields.contains(where: { $0.name == "gnre" }) else { throw Failure.unsupported }
        }

        var tags: TrackTags {
            get throws {
                let year = String(try value("©day").prefix(4))
                guard TrackTags(year: year).valid else { throw Failure.unsupported }
                return TrackTags(genre: try value("©gen"), year: year)
            }
        }

        private func value(_ name: String) throws -> String {
            guard let field = try Self.single(name, in: fields) else { return "" }
            let values = try Self.atoms(in: data, range: field.payload)
            guard values.count == 1, let value = values.first, value.name == "data",
                  value.payload.count >= 8,
                  data[value.payload.lowerBound..<value.payload.lowerBound + 4].elementsEqual([0, 0, 0, 1]),
                  let text = String(data: data[value.payload.lowerBound + 8..<value.payload.upperBound], encoding: .utf8)
            else { throw Failure.unsupported }
            return text
        }

        func applying(_ tags: TrackTags) throws -> Data {
            let old = try self.tags
            let changes = [(name: "©gen", old: old.genre, new: tags.genre),
                           (name: "©day", old: old.year, new: tags.year)].filter { $0.old != $0.new }
            var itemPayload = Data()
            for field in fields where !changes.contains(where: { $0.name == field.name }) {
                itemPayload.append(data[field.range])
            }
            for change in changes where !change.new.isEmpty {
                let contents = Data([0, 0, 0, 1, 0, 0, 0, 0]) + Data(change.new.utf8)
                itemPayload.append(Self.atom(change.name, Self.atom("data", contents)))
            }
            let updatedItems = Self.atom("ilst", itemPayload)
            let updatedMeta: Data
            if let metadata {
                updatedMeta = replacing(items, within: metadata, with: updatedItems)
            } else {
                let header = Data(repeating: 0, count: 8) + Data("mdirappl".utf8) + Data(repeating: 0, count: 9)
                updatedMeta = Self.atom("meta", Data(repeating: 0, count: 4) + Self.atom("hdlr", header) + updatedItems)
            }
            let updatedUserData = userData.map { replacing(metadata, within: $0, with: updatedMeta) }
                ?? Self.atom("udta", updatedMeta)
            let updatedMovie = replacing(userData, within: movie, with: updatedUserData)
            if movie.range.upperBound == data.endIndex {
                return Data(data[..<movie.range.lowerBound]) + updatedMovie
            }
            // Leave media offsets stable for files with moov before mdat.
            var output = data
            output.replaceSubrange(movie.range.lowerBound + 4..<movie.range.lowerBound + 8, with: "free".utf8)
            output.append(updatedMovie)
            return output
        }

        private func replacing(_ child: Atom?, within parent: Atom, with replacement: Data) -> Data {
            let range = child?.range ?? parent.payload.upperBound..<parent.payload.upperBound
            var payload = Data(data[parent.payload.lowerBound..<range.lowerBound])
            payload.append(replacement)
            payload.append(data[range.upperBound..<parent.payload.upperBound])
            return Self.atom(parent.name, payload)
        }

        private static func atom(_ name: String, _ payload: Data) -> Data {
            Data(TrackTagEditor.bytes(8 + payload.count, littleEndian: false))
                + Data(name.unicodeScalars.map { UInt8($0.value) }) + payload
        }

        private static func single(_ name: String, in atoms: [Atom]) throws -> Atom? {
            let matches = atoms.filter { $0.name == name }
            guard matches.count <= 1 else { throw Failure.unsupported }
            return matches.first
        }

        private static func atoms(in data: Data, range: Range<Int>) throws -> [Atom] {
            var offset = range.lowerBound
            var result: [Atom] = []
            while offset < range.upperBound {
                guard range.upperBound - offset >= 8 else { throw Failure.unsupported }
                let length = TrackTagEditor.size(data[offset..<offset + 4], littleEndian: false)
                guard length >= 8, length <= range.upperBound - offset else { throw Failure.unsupported }
                let name = String(String.UnicodeScalarView(data[offset + 4..<offset + 8].map { UnicodeScalar($0) }))
                result.append(Atom(name: name, range: offset..<offset + length))
                offset += length
            }
            return result
        }
    }

    private static func size(_ data: Data.SubSequence, littleEndian: Bool) -> Int {
        if littleEndian { return data.reversed().reduce(0) { ($0 << 8) | Int($1) } }
        return data.reduce(0) { ($0 << 8) | Int($1) }
    }

    private static func bytes(_ size: Int, littleEndian: Bool) -> [UInt8] {
        let value = (0..<4).map { UInt8(truncatingIfNeeded: size >> (8 * $0)) }
        return littleEndian ? value : Array(value.reversed())
    }

    private struct ID3: TagData {
        struct Frame {
            let id: String
            let bytes: Data
            let payload: Data
        }

        let version: UInt8
        let frames: [Frame]
        let audio: Data
        let hasLegacyTag: Bool

        private var legacyYear: String {
            guard hasLegacyTag else { return "" }
            let start = audio.endIndex - 128 + 93
            return String(decoding: audio[start..<start + 4], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        }

        private var legacyGenre: String {
            guard hasLegacyTag, let code = audio.last, code != 255, code != 12 else { return "" }
            return "ID3v1 genre (\(code))"
        }

        var genreKey: String { version == 2 ? "TCO" : "TCON" }
        var yearKey: String {
            switch version {
            case 2: "TYE"
            case 3: "TYER"
            default: "TDRC"
            }
        }

        private var alternateYearKey: String? {
            switch version {
            case 3: "TDRC"
            case 4: "TYER"
            default: nil
            }
        }

        init(_ data: Data, embedded: Bool = false) throws {
            if data.starts(with: [73, 68, 51]) {
                guard data.count >= 10, [2, 3, 4].contains(data[3]), data[4] == 0, data[5] == 0,
                      let length = Self.decodeSize(data[6..<10], syncSafe: true),
                      length <= 16 * 1024 * 1024, 10 + length <= data.count else { throw Failure.unsupported }
                version = data[3]
                let end = 10 + length
                var offset = 10
                var parsed: [Frame] = []
                let idWidth = version == 2 ? 3 : 4
                let sizeWidth = version == 2 ? 3 : 4
                let headerWidth = version == 2 ? 6 : 10
                while offset < end, data[offset] != 0 {
                    guard end - offset >= headerWidth,
                          let id = String(bytes: data[offset..<offset + idWidth], encoding: .ascii),
                          id.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }),
                          let size = Self.decodeSize(data[offset + idWidth..<offset + idWidth + sizeWidth], syncSafe: version == 4),
                          size > 0, size <= end - offset - headerWidth else { throw Failure.unsupported }
                    let next = offset + headerWidth + size
                    if version != 2, ["TCON", "TYER", "TDRC"].contains(id), data[offset + 8] != 0 || data[offset + 9] != 0 {
                        throw Failure.unsupported
                    }
                    parsed.append(Frame(id: id, bytes: Data(data[offset..<next]), payload: Data(data[offset + headerWidth..<next])))
                    offset = next
                }
                guard data[offset..<end].allSatisfy({ $0 == 0 }) else { throw Failure.unsupported }
                frames = parsed
                audio = data[end...]
            } else {
                version = 3
                frames = []
                audio = data
            }
            hasLegacyTag = !embedded && audio.count >= 128 && audio.suffix(128).starts(with: [84, 65, 71])
            if embedded {
                guard audio.allSatisfy({ $0 == 0 }) else { throw Failure.unsupported }
            } else {
                guard audio.count > 4, audio[audio.startIndex] == 0xFF, audio[audio.startIndex + 1] & 0xE0 == 0xE0
                else { throw Failure.unsupported }
            }
        }

        var tags: TrackTags {
            get throws {
                let genre = try text(genreKey)
                let primaryDate = try text(yearKey)
                let alternateDate = try alternateYearKey.map { try text($0) } ?? ""
                let date = primaryDate.isEmpty ? alternateDate : primaryDate
                let year = String(date.prefix(4))
                guard date.isEmpty || (year.count == 4 && year.utf8.allSatisfy({ (48...57).contains($0) })) else {
                    throw Failure.unsupported
                }
                let fallbackYear = TrackTags(year: legacyYear).valid ? legacyYear : ""
                return TrackTags(genre: genre.isEmpty ? legacyGenre : genre, year: year.isEmpty ? fallbackYear : year)
            }
        }

        func applying(_ tags: TrackTags) throws -> Data {
            let old = try self.tags
            let changes = [(id: genreKey, old: old.genre, new: tags.genre), (id: yearKey, old: old.year, new: tags.year)]
                .filter { $0.old != $0.new }
            var body = Data()
            let excluded = Set(changes.map(\.id))
            let clearingAlternateYear = old.year != tags.year
            for frame in frames where !excluded.contains(frame.id)
                && !(clearingAlternateYear && frame.id == alternateYearKey) {
                body.append(frame.bytes)
            }
            for change in changes where !change.new.isEmpty {
                var payload = Data([version == 4 ? 3 : 1])
                if version != 4 {
                    payload.append(contentsOf: [0xFF, 0xFE])
                    payload.append(change.new.data(using: .utf16LittleEndian)!)
                } else {
                    payload.append(contentsOf: change.new.utf8)
                }
                body.append(contentsOf: change.id.utf8)
                let size = Self.encodeSize(payload.count, syncSafe: version == 4)
                if version == 2 {
                    body.append(contentsOf: size.suffix(3))
                } else {
                    body.append(contentsOf: size)
                    body.append(contentsOf: [0, 0])
                }
                body.append(payload)
            }
            var result = Data([73, 68, 51, version, 0, 0])
            result.append(contentsOf: Self.encodeSize(body.count, syncSafe: true))
            result.append(body)
            if hasLegacyTag && (old.genre != tags.genre || old.year != tags.year) {
                var trailer = Data(audio.suffix(128))
                if old.year != tags.year {
                    trailer.replaceSubrange(93..<97, with: tags.year.isEmpty ? [0, 0, 0, 0] : Array(tags.year.utf8))
                }
                // Custom text genres have no lossless ID3v1 representation.
                if old.genre != tags.genre { trailer[127] = 255 }
                result.append(audio.dropLast(128))
                result.append(trailer)
            } else {
                result.append(audio)
            }
            return result
        }

        private func text(_ id: String) throws -> String {
            let matching = frames.filter { $0.id == id }
            guard matching.count <= 1 else { throw Failure.unsupported }
            guard let payload = matching.first?.payload, let indicator = payload.first else { return "" }
            let encoding: String.Encoding
            switch indicator {
            case 0: encoding = .isoLatin1
            case 1: encoding = .utf16
            case 2: encoding = .utf16BigEndian
            case 3: encoding = .utf8
            default: throw Failure.unsupported
            }
            guard let text = String(data: payload.dropFirst(), encoding: encoding) else { throw Failure.unsupported }
            let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            guard !trimmed.contains("\0") else { throw Failure.unsupported }
            return trimmed
        }

        private static func decodeSize(_ bytes: Data.SubSequence, syncSafe: Bool) -> Int? {
            guard !syncSafe || bytes.allSatisfy({ $0 < 128 }) else { return nil }
            return bytes.reduce(0) { ($0 << (syncSafe ? 7 : 8)) | Int($1) }
        }

        private static func encodeSize(_ size: Int, syncSafe: Bool) -> [UInt8] {
            let width = syncSafe ? 7 : 8
            let mask = syncSafe ? 127 : 255
            return (0...3).reversed().map { UInt8((size >> ($0 * width)) & mask) }
        }
    }
}
