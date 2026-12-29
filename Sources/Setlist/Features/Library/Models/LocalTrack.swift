import Foundation

struct LocalTrack: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var path: String
    var artist: String
    var title: String
    var fileType: String
    var duration: TimeInterval?
    var bitrateKbps: Int?
    var sourceFolder: String
    var fileSize: Int64?
    var modificationDate: Date?
    var modificationTimeNanoseconds: Int64?

    init(path: String, artist: String, title: String, fileType: String, duration: TimeInterval?, bitrateKbps: Int? = nil, sourceFolder: String, fileSize: Int64? = nil, modificationDate: Date? = nil, modificationTimeNanoseconds: Int64? = nil) {
        id = UUID()
        self.path = path
        self.artist = artist
        self.title = title
        self.fileType = fileType
        self.duration = duration
        self.bitrateKbps = bitrateKbps
        self.sourceFolder = sourceFolder
        self.fileSize = fileSize
        self.modificationDate = modificationDate
        self.modificationTimeNanoseconds = modificationTimeNanoseconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, path, artist, title, fileType, duration, bitrateKbps, sourceFolder, fileSize, modificationDate, modificationTimeNanoseconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        path = try container.decode(String.self, forKey: .path)
        artist = try container.decode(String.self, forKey: .artist)
        title = try container.decode(String.self, forKey: .title)
        fileType = try container.decode(String.self, forKey: .fileType)
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
        bitrateKbps = try container.decodeIfPresent(Int.self, forKey: .bitrateKbps)
        sourceFolder = try container.decode(String.self, forKey: .sourceFolder)
        fileSize = try container.decodeIfPresent(Int64.self, forKey: .fileSize)
        modificationDate = try container.decodeIfPresent(Date.self, forKey: .modificationDate)
        modificationTimeNanoseconds = try container.decodeIfPresent(Int64.self, forKey: .modificationTimeNanoseconds)
    }
}
