import Foundation

actor TrackTagSuggestions {
    static let shared = TrackTagSuggestions()
    private var nextRequest = ContinuousClock.now
    private var nextStoreRequest = ContinuousClock.now
    private var musicBrainzRetryAt = ContinuousClock.now
    private var musicBrainzRetryStatus = 503

    struct Suggestion: Sendable {
        let url: URL?
        let artist: String
        let title: String
        let year: String?
        let genres: [String]
        var source = "MusicBrainz"
        var genreSource: String? = nil
        var genreURL: URL? = nil
        var yearSource: String? = nil
    }

    nonisolated static func usableGenres(_ genres: [String]) -> [String] {
        var seen: Set<String> = []
        return genres.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !$0.isEmpty && $0.caseInsensitiveCompare("Music") != .orderedSame
                && TrackTags(genre: $0).valid && seen.insert($0.lowercased()).inserted
        }
    }

    nonisolated static func fillingMissing(_ primary: Suggestion?, with fallback: Suggestion?) -> Suggestion? {
        guard let primary else { return fallback }
        guard let fallback else { return primary }
        let hasGenre = !usableGenres(primary.genres).isEmpty
        return Suggestion(url: primary.url, artist: primary.artist, title: primary.title,
                          year: primary.year ?? fallback.year, genres: hasGenre ? primary.genres : fallback.genres,
                          source: primary.source,
                          genreSource: hasGenre || fallback.genres.isEmpty ? primary.genreSource : fallback.genreSource ?? fallback.source,
                          genreURL: hasGenre || fallback.genres.isEmpty ? primary.genreURL : fallback.genreURL ?? fallback.url,
                          yearSource: primary.year != nil || fallback.year == nil ? primary.yearSource : fallback.yearSource ?? fallback.source)
    }

    enum Lookup: Sendable {
        case suggestion(Suggestion)
        case noMatch
        case multipleMatches
        case tagsUnavailable
        case missingIdentity
        case storeNoMatch(String)

        var message: String {
            switch self {
            case .suggestion: ""
            case .noMatch: "No match"
            case .multipleMatches: "Multiple matches"
            case .tagsUnavailable: "Matched · tags unavailable"
            case .storeNoMatch(let reason): "No iTunes match · \(reason)"
            case .missingIdentity: "Missing artist or title"
            }
        }
    }

    func lookup(artist: String, title: String) async throws -> Suggestion? {
        if case .suggestion(let value) = try await review(artist: artist, title: title, duration: nil) {
            return value
        }
        return nil
    }

    func review(artist: String, title: String, duration: TimeInterval?) async throws -> Lookup {
        guard !normalized(artist).isEmpty, !normalized(title).isEmpty else { return .missingIdentity }
        let musicBrainz: Result<Lookup, Error>
        do {
            musicBrainz = .success(try await reviewMusicBrainz(artist: artist, title: title, duration: duration))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            musicBrainz = .failure(error)
        }
        if case .success(.suggestion(let suggestion)) = musicBrainz,
           suggestion.year != nil, !suggestion.genres.isEmpty { return .suggestion(suggestion) }

        try Task.checkCancellation()
        do {
            let store = try await reviewStore(artist: artist, title: title, duration: duration)
            if case .success(.suggestion(let existing)) = musicBrainz {
                return .suggestion(Self.fillingMissing(existing, with: store) ?? existing)
            }
            if let store { return .suggestion(store) }
            if case .failure(let error) = musicBrainz { return .storeNoMatch(error.localizedDescription) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
        }
        return try musicBrainz.get()
    }

    private func reviewStore(artist: String, title: String, duration: TimeInterval?) async throws -> Suggestion? {
        let title = Self.titleWithoutPoolSuffix(title)
        let primary = artist.range(of: #"(?i)\s+(?:feat\.?|ft\.?|featuring|with|&|and)\s+|,\s+"#, options: .regularExpression)
            .map { String(artist[..<$0.lowerBound]) } ?? artist
        var matches: [StoreSearch.Track] = []
        let fullTerm = "\(artist) \(title)"
        let fallbackTerm = primary == artist ? title : "\(primary) \(title)"
        for term in [fullTerm, fallbackTerm] {
            let url = URL(string: "https://itunes.apple.com/search")!.appending(queryItems: [
                .init(name: "term", value: term), .init(name: "media", value: "music"),
                .init(name: "entity", value: "song"), .init(name: "limit", value: "30"),
                .init(name: "country", value: Locale.current.region?.identifier ?? "US")
            ])
            let response: StoreSearch = try await fetch(url, store: true)
            let titleMatches = response.results.filter {
                normalized(Self.titleWithoutPoolSuffix($0.trackName ?? "")) == normalized(title)
            }
            matches = titleMatches.filter {
                normalizedCredit($0.artistName ?? "") == normalizedCredit(artist)
            }
            if !matches.isEmpty { break }
            if primary != artist, let duration {
                matches = titleMatches.filter {
                    normalizedCredit($0.artistName ?? "") == normalizedCredit(primary)
                        && $0.trackTimeMillis.map { abs(Double($0) / 1000 - duration) <= 3 } == true
                }
                if !matches.isEmpty { break }
            }
        }
        guard let track = matches.first, let address = track.trackViewUrl, let destination = URL(string: address), destination.scheme == "https",
              let name = track.trackName, let credit = track.artistName else { return nil }
        let years = Set(matches.compactMap { Self.releaseYear($0.releaseDate) })
        let genres = Set(matches.compactMap(\.primaryGenreName).filter { !$0.isEmpty })
        guard years.count == 1 || !genres.isEmpty else { return nil }
        return Suggestion(url: destination, artist: credit, title: name, year: years.count == 1 ? years.first : nil,
                          genres: genres.sorted(), source: "iTunes Store")
    }

    private struct StoreSearch: Decodable {
        let results: [Track]
        struct Track: Decodable {
            let trackName: String?
            let artistName: String?
            let trackViewUrl: String?
            let releaseDate: String?
            let primaryGenreName: String?
            let trackTimeMillis: Int?
        }
    }

    private func reviewMusicBrainz(artist: String, title: String, duration: TimeInterval?) async throws -> Lookup {
        let baseTitle = Self.titleWithoutPoolSuffix(title)
        var matches = try await recordings(artist: artist, title: baseTitle)
        guard !matches.isEmpty else { return .noMatch }
        if matches.count > 1, let duration, baseTitle == title {
            let near = matches.filter { record in
                record.length.map { abs(Double($0) / 1000 - duration) <= 2 } ?? false
            }
            if near.count == 1 { matches = near }
        }
        let ids = Set(matches.map(\.id))
        if ids.count > 1 {
            // A shared year can be proposed without attributing one recording’s genres to another.
            let years = matches.compactMap { Self.releaseYear($0.firstReleaseDate) }
            guard years.count == matches.count, Set(years).count == 1,
                  let match = matches.first else { return .multipleMatches }
            let destination = URL(string: "https://musicbrainz.org/search")!.appending(queryItems: [
                .init(name: "query", value: "\(match.artistName) \(match.title)"), .init(name: "type", value: "recording")
            ])
            return .suggestion(Suggestion(url: destination, artist: match.artistName, title: match.title,
                                          year: years.first, genres: []))
        }
        guard let match = matches.first, let id = UUID(uuidString: match.id) else { return .noMatch }
        let recording = URL(string: "https://musicbrainz.org/recording/\(id.uuidString.lowercased())")!
        let genresURL = URL(string: "https://musicbrainz.org/ws/2/recording/\(id.uuidString.lowercased())")!
            .appending(queryItems: [.init(name: "inc", value: "genres"), .init(name: "fmt", value: "json")])
        let year = Self.releaseYear(match.firstReleaseDate)
        let detail: Detail?
        do { detail = try await fetch(genresURL) }
        catch is CancellationError { throw CancellationError() }
        catch {
            guard year != nil else { throw error }
            detail = nil
        }
        let genres = Array((detail?.genres ?? []).filter { $0.count > 0 }
            .sorted { $0.count > $1.count }.prefix(5).map(\.name))
        guard year != nil || !genres.isEmpty else { return .tagsUnavailable }
        return .suggestion(Suggestion(url: recording, artist: match.artistName, title: match.title,
                                      year: year, genres: genres))
    }

    private func recordings(artist: String, title: String) async throws -> [Recording] {
        let search = URL(string: "https://musicbrainz.org/ws/2/recording")!.appending(queryItems: [
            .init(name: "query", value: "recording:\(quoted(title)) AND artist:\(quoted(artist))"),
            .init(name: "limit", value: "50"), .init(name: "fmt", value: "json")
        ])
        let results: Search = try await fetch(search)
        return results.recordings.filter {
            normalized($0.title) == normalized(title) && normalizedCredit($0.artistName) == normalizedCredit(artist)
        }
    }

    nonisolated static func localSuggestions(for pending: [LocalTrack], in library: [LocalTrack]) -> [UUID: Suggestion] {
        struct Identity: Hashable {
            let artist: String
            let title: String

            init(_ track: LocalTrack) {
                let locale = Locale(identifier: "en_US_POSIX")
                artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                    .folding(options: .caseInsensitive, locale: locale)
                title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    .folding(options: .caseInsensitive, locale: locale)
            }
        }

        let identities = Set(pending.map(Identity.init))
        let tagged = Dictionary(grouping: library.lazy.filter {
            $0.indexedTags != nil && identities.contains(Identity($0))
        }, by: Identity.init)
        var suggestions: [UUID: Suggestion] = [:]
        for track in pending {
            let identity = Identity(track)
            guard !identity.artist.isEmpty, !identity.title.isEmpty, let duration = track.duration else { continue }
            let copies = (tagged[identity] ?? []).filter {
                $0.path != track.path && ($0.duration.map { abs($0 - duration) <= 2 } ?? false)
            }
            let genres = Set(copies.compactMap { $0.indexedTags?.genre }.filter { !$0.isEmpty })
            let years = Set(copies.compactMap { $0.indexedTags?.year }.filter { !$0.isEmpty && TrackTags(year: $0).valid })
            let genre = genres.count == 1 ? genres.first : nil
            let year = years.count == 1 ? years.first : nil
            guard genre != nil || year != nil else { continue }
            suggestions[track.id] = Suggestion(url: nil, artist: track.artist, title: track.title,
                                               year: year, genres: genre.map { [$0] } ?? [],
                                               source: "Indexed library")
        }
        return suggestions
    }

    private static func releaseYear(_ date: String?) -> String? {
        guard let date else { return nil }
        let year = String(date.prefix(4))
        return !year.isEmpty && TrackTags(year: year).valid ? year : nil
    }

    nonisolated static func titleWithoutPoolSuffix(_ title: String) -> String {
        title.replacingOccurrences(
            of: #"(?i)(?:\s*[\[(]\s*(?:(?:djcity|intro|clean|dirty|explicit)(?:\s*[-–/]\s*|\s+)?)+[\])]\s*)+$"#,
            with: "", options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct CatalogHTTPError: LocalizedError {
        let provider: String
        let status: Int
        var errorDescription: String? { "\(provider) HTTP \(status)" }
    }

    private func fetch<T: Decodable>(_ url: URL, store: Bool = false) async throws -> T {
        if !store && ContinuousClock.now < musicBrainzRetryAt {
            throw CatalogHTTPError(provider: "MusicBrainz", status: musicBrainzRetryStatus)
        }
        let start = max(.now, store ? nextStoreRequest : nextRequest)
        if store { nextStoreRequest = start + .seconds(3.1) }
        else { nextRequest = start + .seconds(1.1) }
        try await ContinuousClock().sleep(until: start)
        if !store && ContinuousClock.now < musicBrainzRetryAt {
            throw CatalogHTTPError(provider: "MusicBrainz", status: musicBrainzRetryStatus)
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Setlist/0.1 (https://github.com/itsjohnnyproano/playlist-to-serato)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        if !store && (status == 429 || status == 503) {
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")
            musicBrainzRetryStatus = status
            musicBrainzRetryAt = .now + .seconds(max(1, Int(retryAfter ?? "") ?? 30))
        }
        guard status == 200 else { throw CatalogHTTPError(provider: store ? "iTunes" : "MusicBrainz", status: status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func quoted(_ input: String) -> String {
        "\"" + input.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    enum AudioIdentity: Equatable {
        case sameTitle, baseTrack, mismatch
    }

    nonisolated static func audioIdentity(
        artist: String, title: String, matchedArtist: String, matchedTitle: String
    ) -> AudioIdentity {
        func leadCredit(_ value: String) -> String {
            let guest = value.range(of: #"(?i)\s+(?:ft\.?|feat\.?|featuring)\s+"#, options: .regularExpression)
            return normalizedText(guest.map { String(value[..<$0.lowerBound]) } ?? value)
        }
        func titleKey(_ value: String) -> String {
            let stripped = titleWithoutPoolSuffix(value).replacingOccurrences(
                of: #"(?i)\s*[\[(](?:ft\.?|feat\.?|featuring)\s+[^\])]+[\])]$"#,
                with: "", options: .regularExpression
            )
            return normalizedText(stripped)
        }

        let credit = leadCredit(artist)
        let localTitle = titleKey(title)
        let catalogTitle = titleKey(matchedTitle)
        guard !credit.isEmpty, credit == leadCredit(matchedArtist),
              !localTitle.isEmpty, !catalogTitle.isEmpty else { return .mismatch }
        if localTitle == catalogTitle { return .sameTitle }

        let base = titleWithoutPoolSuffix(title).replacingOccurrences(
            of: #"(?i)(?:\s+[-–—]\s+|\s*\()(?=[^\n]*\b(?:remix|edit|bootleg|mashup|flip)\b)[^\n]+$"#,
            with: "", options: .regularExpression
        )
        return titleKey(base) == catalogTitle ? .baseTrack : .mismatch
    }

    private func normalized(_ value: String) -> String { Self.normalizedText(value) }

    private nonisolated static func normalizedText(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    private func normalizedCredit(_ value: String) -> String {
        normalized(value).split(separator: " ")
            .filter { !["and", "feat", "featuring", "ft", "with"].contains(String($0)) }
            .joined(separator: " ")
    }

    private struct Search: Decodable { let recordings: [Recording] }
    private struct Recording: Decodable {
        struct ArtistCredit: Decodable {
            let name: String
            let joinphrase: String?
        }
        let id: String
        let title: String
        let firstReleaseDate: String?
        let length: Int?
        let artistCredit: [ArtistCredit]?
        var artistName: String { (artistCredit ?? []).map { $0.name + ($0.joinphrase ?? "") }.joined() }

        enum CodingKeys: String, CodingKey {
            case id, title, length
            case firstReleaseDate = "first-release-date"
            case artistCredit = "artist-credit"
        }
    }

    private struct Detail: Decodable {
        struct Genre: Decodable { let name: String; let count: Int }
        let genres: [Genre]?
    }
}
