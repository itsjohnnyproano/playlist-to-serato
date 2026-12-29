import CryptoKit
import Darwin
import Foundation

/// There is one outstanding export per installation, including when all of its
/// drives are offline. Nothing read from a removable drive authorizes a write.
struct CrateWriter {
    typealias Error = SeratoCrate.Error

    struct Record: Codable, Equatable {
        let version: Int
        let id: UUID
        let filename: String
        var parts: [Part]

        var stage: String { ".setlist-\(id.uuidString).tmp" }
        var draft: String { ".setlist-\(id.uuidString).draft" }
        var ready = false

        struct Part: Codable, Equatable {
            let path: String
            let volume: String
            let directory: Identity
            let digest: Data
            let size: Int
            var file: FileStamp?
        }

        struct FileStamp: Codable, Equatable {
            let identity: Identity
            let modifiedSeconds: Int
            let modifiedNanoseconds: Int

            init(_ info: stat) {
                identity = Identity(info)
                modifiedSeconds = info.st_mtimespec.tv_sec
                modifiedNanoseconds = info.st_mtimespec.tv_nsec
            }
        }

        struct Identity: Codable, Equatable {
            let inode: ino_t
            let seconds: Int
            let nanoseconds: Int

            init(_ info: stat) {
                inode = info.st_ino
                seconds = info.st_birthtimespec.tv_sec
                nanoseconds = info.st_birthtimespec.tv_nsec
            }
        }
    }

    let journalDirectory: URL
    var checkRunning: () -> Bool
    var validateEnvironment: () throws -> Void = {}
    var synchronizeDestination: (Int32) throws -> Void = fullSync

    private var journal: URL { journalDirectory.appendingPathComponent("pending.json") }

    // Detect torn or corrupted records, including a missing participant.
    private struct Envelope: Codable {
        let payload: Data
        let digest: Data
    }

    func pending() throws -> Record? {
        do {
            var info = stat()
            guard lstat(journal.path, &info) == 0 else {
                if errno == ENOENT { return nil }
                throw posixError()
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw Error.invalidJournal }
            let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: journal))
            guard Data(SHA256.hash(data: envelope.payload)) == envelope.digest else { throw Error.invalidJournal }
            let record = try JSONDecoder().decode(Record.self, from: envelope.payload)
            guard record.version == 1, record.filename.hasSuffix(".crate"),
                  Self.validName(String(record.filename.dropLast(6))),
                  !record.parts.isEmpty, Set(record.parts.map(\.path)).count == record.parts.count,
                  record.parts.allSatisfy({ $0.path.hasPrefix("/") && !$0.path.contains("\0") &&
                      !$0.volume.isEmpty && $0.digest.count == SHA256.byteCount && $0.size >= 0 &&
                      (!record.ready || $0.file != nil) })
            else { throw Error.invalidJournal }
            return record
        } catch {
            throw Error.invalidJournal
        }
    }

    private func save(_ record: Record, replacing previous: Record?, journalFD: Int32) throws {
        guard try pending() == previous else { throw Error.recoveryRequired }
        let payload = try JSONEncoder().encode(record)
        let envelope = Envelope(payload: payload, digest: Data(SHA256.hash(data: payload)))
        try JSONEncoder().encode(envelope).write(to: journal, options: .atomic)
        let handle = try FileHandle(forWritingTo: journal)
        defer { try? handle.close() }
        try handle.synchronize()
        // Atomic replacement changes the directory entry as well as the file.
        try fullSync(journalFD)
    }

    // A second window or process must not replay an old confirmation while
    // another writer is staging. The kernel releases the lock on process exit.
    private func locked<T>(_ action: (Int32) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
        let fd = open(journalDirectory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Error.writerBusy }
        return try action(fd)
    }

    private func check() throws {
        guard !checkRunning() else { throw Error.seratoRunning }
        try validateEnvironment()
    }

    private static let maxFilenameBytes = Int(NAME_MAX) - "._".utf8.count

    private static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.lowercased().hasPrefix(".setlist-") &&
        !name.hasPrefix("._") && name.utf8.count + ".crate".utf8.count <= maxFilenameBytes &&
        !name.contains("%%") && name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:"))) == nil
    }

    func writeNew(data: Data, name: String, directory: URL) throws -> URL {
        try writeNewParts([(data, directory)], name: name)[0]
    }

    func writeNewParts(_ parts: [(Data, URL)], name: String, collisionDirectories: [URL]? = nil) throws -> [URL] {
        try locked { journalFD in
            try check()
            guard try pending() == nil else { throw Error.recoveryRequired }
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.validName(clean) else { throw Error.invalidName }
            let directories = parts.map { $0.1.standardizedFileURL }
            let search = (collisionDirectories ?? directories).map(\.standardizedFileURL)
            guard !parts.isEmpty, Set(directories.map(\.path)).count == parts.count,
                  Set(directories.map(\.path)).isSubset(of: Set(search.map(\.path))) else { throw Error.invalidDestination }
            let existing = try names(in: search)
            let filename = try uniqueName(clean, existing: existing)
            try check()
            let folders = try directories.map(Folder.init)
            for folder in folders { try folder.checkCompanion(of: filename) }
            var record = Record(version: 1, id: UUID(), filename: filename, parts: zip(parts, folders).map { part, folder in
                Record.Part(path: folder.url.path, volume: folder.volume, directory: folder.identity,
                            digest: Data(SHA256.hash(data: part.0)), size: part.0.count)
            })
            try check()
            guard !conflict(filename, in: try names(in: search)) else { throw Error.crateNameChanged }
            try save(record, replacing: nil, journalFD: journalFD)
            for index in parts.indices {
                try check()
                let folder = folders[index]
                try folder.validate(record.parts[index])
                let previous = record
                record.parts[index].file = try folder.stage(parts[index].0, as: record.draft)
                try save(record, replacing: previous, journalFD: journalFD)

                // Exercise the exact no-replace operation on every filesystem
                // before publishing anywhere. Some exFAT drivers reject it.
                try check()
                let part = record.parts[index]
                try folder.validate(part)
                guard try folder.verify(record.draft, part: part) else { throw Error.unverified(part.path) }
                try folder.rename(record.draft, to: record.stage)
            }
            try check()
            // Until every staged part is verified, recovery can safely clear
            // the remaining temporary files if a drive loses a stage.
            for (part, folder) in zip(record.parts, folders) {
                try folder.validate(part)
                try synchronizeDestination(folder.fd)
                guard try folder.verify(record.stage, part: part) else { throw Error.unverified(part.path) }
                try folder.checkCompanion(of: filename)
            }
            try verifyNames(record, search: search, published: [])
            let prepared = record
            record.ready = true
            try save(record, replacing: prepared, journalFD: journalFD)
            return try finish(record, folders: folders, search: search)
        }
    }

    /// The UI supplies freshly authorized destinations. Never construct a
    /// filesystem URL from a path in the recovery record.
    func recover(_ record: Record, destinations: [URL], collisionDirectories: [URL]) throws -> [URL] {
        try locked { journalFD in
            try check()
            guard try pending() == record else { throw Error.recoveryRequired }
            try fullSync(journalFD)
            let search = collisionDirectories.map(\.standardizedFileURL)
            let approved = destinations.map(\.standardizedFileURL)
            let folders = try record.parts.map { part in
                guard let url = approved.first(where: { $0.path == part.path }),
                      search.contains(where: { $0.path == part.path }) else { throw Error.reconnect(part.path) }
                return try Folder(url)
            }
            return try finish(record, folders: folders, search: search)
        }
    }

    // Before the ready barrier no public name is ours. Afterwards each part
    // must exist at exactly one of its two names. The exclusive rename itself
    // records progress, including a crash before the next instruction.
    private func finish(_ record: Record, folders: [Folder], search: [URL]) throws -> [URL] {
        let pairs = Array(zip(record.parts, folders))
        let targets = folders.map { $0.url.appendingPathComponent(record.filename) }
        // Each iteration verifies every participant before changing one file.
        // Even if recovery stops mid-cleanup, absent temporary files are safe
        // to skip. A missing published part is never treated as cleaned up.
        for _ in 0...pairs.count {
            try check()
            guard try pending() == record else { throw Error.recoveryRequired }
            var published = Set<String>()
            var next: (folder: Folder, part: Record.Part, name: String)?
            for (part, folder) in pairs {
                try folder.validate(part)
                let staged = try folder.verify(record.stage, part: part)
                let draft = try folder.verify(record.draft, part: part)
                guard !(staged && draft), !(record.ready && draft) else { throw Error.unverified(part.path) }
                if staged || draft {
                    if record.ready { try folder.checkCompanion(of: record.filename) }
                    if next == nil { next = (folder, part, staged ? record.stage : record.draft) }
                } else if record.ready {
                    guard try folder.verify(record.filename, part: part) else { throw Error.unverified(part.path) }
                    published.insert(part.path)
                }
            }
            if next == nil { try flushAndVerify(record, folders: folders) }
            if record.ready { try verifyNames(record, search: search, published: published) }
            guard !checkRunning() else { throw Error.seratoRunning }
            guard let next else {
                guard try pending() == record, unlink(journal.path) == 0 else { throw Error.recoveryRequired }
                return record.ready ? targets : []
            }
            try next.folder.validate(next.part)
            guard try next.folder.verify(next.name, part: next.part) else { throw Error.unverified(next.part.path) }
            if record.ready {
                try next.folder.rename(next.name, to: record.filename)
            } else {
                try next.folder.discard(next.name)
            }
        }
        throw Error.recoveryRequired
    }

    // Recovery can start after the last rename but before any directory was
    // flushed. Keep the journal until all drives confirm the changes.
    private func flushAndVerify(_ record: Record, folders: [Folder]) throws {
        for folder in folders {
            if record.ready {
                try synchronizeDestination(folder.fd)
            } else if fsync(folder.fd) != 0 {
                throw posixError()
            }
        }
        try check()
        for (part, folder) in zip(record.parts, folders) {
            try folder.validate(part)
            if record.ready {
                guard try folder.verify(record.filename, part: part) else { throw Error.unverified(part.path) }
            } else if try folder.verify(record.stage, part: part) || folder.verify(record.draft, part: part) {
                throw Error.unverified(part.path)
            }
        }
    }

    private func names(in directories: [URL], allowing record: Record? = nil, published: Set<String> = []) throws -> [String] {
        var result: [String] = []
        for directory in directories {
            let entries: [String]
            do { entries = try FileManager.default.contentsOfDirectory(atPath: directory.path) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                if record?.parts.contains(where: { $0.path == directory.path }) == true { throw Error.reconnect(directory.path) }
                continue
            }
            for name in entries {
                if name.lowercased().hasPrefix(".setlist-") {
                    guard let record, name == record.stage, !published.contains(directory.path),
                          record.parts.contains(where: { $0.path == directory.path }) else {
                        throw Error.interruptedCreation(directory.path)
                    }
                } else if name != record?.filename || !published.contains(directory.path) {
                    result.append(name)
                }
            }
        }
        return result
    }

    private func conflict(_ filename: String, in names: [String]) -> Bool {
        names.contains { $0.compare(filename, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    private func uniqueName(_ name: String, existing: [String]) throws -> String {
        for suffix in 0...9999 {
            let filename = suffix == 0 ? "\(name).crate" : "\(name) (\(suffix)).crate"
            guard filename.utf8.count <= Self.maxFilenameBytes else { throw Error.invalidName }
            if !conflict(filename, in: existing) { return filename }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private func verifyNames(_ record: Record, search: [URL], published: Set<String>) throws {
        if conflict(record.filename, in: try names(in: search, allowing: record, published: published)) {
            throw Error.crateNameChanged
        }
    }
}

private func posixError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}

// On macOS F_FULLFSYNC requests a device cache flush in addition to fsync.
// Never acknowledge a published crate if a participating drive rejects it.
private func fullSync(_ fd: Int32) throws {
    guard fcntl(fd, F_FULLFSYNC) == 0 else { throw posixError() }
}

// Pin the authorized directory across validation and rename, including if
// its path is replaced or the mount point is reused.
private final class Folder {
    typealias Error = SeratoCrate.Error
    typealias Record = CrateWriter.Record

    let url: URL
    let volume: String
    let identity: Record.Identity
    let fd: Int32

    init(_ url: URL) throws {
        guard let uuid = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
              !uuid.isEmpty else { throw Error.reconnect(url.path) }
        // Foundation standardizes /private/tmp and /private/var to their
        // system symlinks. Resolve only those aliases before rejecting links.
        let path = url.path
        let physical = path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
        let descriptor = open(physical, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard descriptor >= 0 else { throw Error.reconnect(url.path) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            close(descriptor)
            throw Error.reconnect(url.path)
        }
        self.url = url
        volume = uuid
        identity = Record.Identity(info)
        fd = descriptor
    }

    deinit { close(fd) }

    func validate(_ part: Record.Part) throws {
        var info = stat()
        var current = stat()
        guard volume == part.volume, identity == part.directory, fstat(fd, &info) == 0,
              lstat(url.path, &current) == 0, info.st_dev == current.st_dev,
              info.st_ino == current.st_ino else { throw Error.reconnect(url.path) }
    }

    // macOS can move or replace AppleDouble metadata along with a file.
    // Foundation directory listings can omit these companion files.
    func checkCompanion(of name: String) throws {
        var info = stat()
        let companion = "._" + name
        guard fstatat(fd, companion, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
            throw Error.unverified(url.appendingPathComponent(companion).path)
        }
    }

    func stage(_ data: Data, as name: String) throws -> Record.FileStamp {
        try checkCompanion(of: name)
        let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw posixError() }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        var info = stat()
        guard fstat(file, &info) == 0 else { throw posixError() }
        try handle.close()
        return Record.FileStamp(info)
    }

    /// Only ENOENT counts as absence. Do not follow links or open special files.
    func verify(_ name: String, part: Record.Part) throws -> Bool {
        let failure = Error.unverified(url.appendingPathComponent(name).path)
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return false }
            throw failure
        }
        func matches(_ info: stat) -> Bool {
            info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 &&
            info.st_size == part.size && Record.FileStamp(info) == part.file
        }
        guard matches(info) else { throw failure }
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { throw failure }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        guard fstat(file, &info) == 0, matches(info) else { throw failure }
        let data = try handle.read(upToCount: part.size) ?? Data()
        guard data.count == part.size, Data(SHA256.hash(data: data)) == part.digest,
              fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, matches(info) else { throw failure }
        return true
    }

    func rename(_ source: String, to destination: String) throws {
        try checkCompanion(of: destination)
        guard renameatx_np(fd, source, fd, destination, UInt32(RENAME_EXCL)) == 0 else {
            if errno == ENOTSUP { throw Error.unsupportedDrive(url.path) }
            if errno == EEXIST { throw Error.crateNameChanged }
            throw posixError()
        }
    }

    func discard(_ stage: String) throws {
        guard unlinkat(fd, stage, 0) == 0 else { throw posixError() }
    }
}
