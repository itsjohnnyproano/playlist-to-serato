import Foundation

struct LocalTrack: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var path: String
    var artist: String
    var title: String
    var fileType: String
    var duration: TimeInterval?
    var bitrateKbps: Int?
    var bpm: Double?
    var indexedTags: TrackTags?
    var didReadBPM: Bool
    var sourceFolder: String
    var fileSize: Int64?
    var modificationDate: Date?
    var modificationTimeNanoseconds: Int64?

    init(path: String, artist: String, title: String, fileType: String, duration: TimeInterval?, bitrateKbps: Int? = nil, sourceFolder: String, bpm: Double? = nil, didReadBPM: Bool = false, fileSize: Int64? = nil, modificationDate: Date? = nil, modificationTimeNanoseconds: Int64? = nil, indexedTags: TrackTags? = nil) {
        id = UUID()
        self.path = path
        self.artist = artist
        self.title = title
        self.fileType = fileType
        self.duration = duration
        self.bitrateKbps = bitrateKbps
        self.sourceFolder = sourceFolder
        self.indexedTags = indexedTags
        self.bpm = bpm
        self.didReadBPM = didReadBPM
        self.fileSize = fileSize
        self.modificationDate = modificationDate
        self.modificationTimeNanoseconds = modificationTimeNanoseconds
    }

    var bpmDisplay: String? {
        bpm?.formatted(.number.precision(.fractionLength(0...2)))
    }

    private enum CodingKeys: String, CodingKey {
        case indexedTags, id, path, artist, title, fileType, duration, bitrateKbps, sourceFolder, bpm, didReadBPM, fileSize, modificationDate, modificationTimeNanoseconds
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
        bpm = try container.decodeIfPresent(Double.self, forKey: .bpm)
        indexedTags = try container.decodeIfPresent(TrackTags.self, forKey: .indexedTags)
        didReadBPM = try container.decodeIfPresent(Bool.self, forKey: .didReadBPM) ?? false
        fileSize = try container.decodeIfPresent(Int64.self, forKey: .fileSize)
        modificationDate = try container.decodeIfPresent(Date.self, forKey: .modificationDate)
        modificationTimeNanoseconds = try container.decodeIfPresent(Int64.self, forKey: .modificationTimeNanoseconds)
    }
}

enum LibraryTrackOrder: String, CaseIterable {
    case original = "Original order", genre = "Genre", year = "Year", bpm = "BPM", length = "Length"

    func precedes(_ leftTags: TrackTags, _ rightTags: TrackTags, leftBPM: Double?, rightBPM: Double?,
                  leftLength: TimeInterval?, rightLength: TimeInterval?) -> Bool {
        switch self {
        case .original: false
        case .genre: !leftTags.genre.isEmpty && (rightTags.genre.isEmpty
            || leftTags.genre.localizedStandardCompare(rightTags.genre) == .orderedAscending)
        case .year: (Int(leftTags.year) ?? .max) < (Int(rightTags.year) ?? .max)
        case .bpm: (leftBPM ?? .infinity) < (rightBPM ?? .infinity)
        case .length: (leftLength ?? .infinity) < (rightLength ?? .infinity)
        }
    }
}
