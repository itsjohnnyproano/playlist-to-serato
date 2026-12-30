import Foundation
import MusicKit

struct AppleMusicPlaylistLink: Sendable {
    let storefront: String?
    let id: String

    init(_ text: String) throws {
        guard let url = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host?.lowercased() == "music.apple.com",
              url.user == nil, url.password == nil, url.port == nil else {
            throw AppleMusicPlaylistImport.ImportError.invalidLink
        }

        let path = url.path.split(separator: "/").map(String.init)
        if path.first == "album" || (path.count >= 2 && Self.isStorefront(path[0]) && path[1] == "album") {
            throw AppleMusicPlaylistImport.ImportError.albumLink
        }
        if path.first == "playlist" {
            storefront = nil
        } else if path.count >= 3, path[1] == "playlist", Self.isStorefront(path[0]) {
            storefront = path[0].lowercased()
        } else {
            throw AppleMusicPlaylistImport.ImportError.invalidLink
        }

        guard path.count == (storefront == nil ? 2 : 3) || path.count == (storefront == nil ? 3 : 4),
              let id = path.last, id.hasPrefix("pl."), id.count > 3,
              id.utf8.allSatisfy({ Self.isLetter($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 }) else {
            throw AppleMusicPlaylistImport.ImportError.invalidLink
        }
        self.id = id
    }

    fileprivate static func isStorefront(_ value: String) -> Bool {
        value.utf8.count == 2 && value.utf8.allSatisfy(isLetter)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte)
    }
}

enum AppleMusicPlaylistImport {
    struct Preview: Sendable {
        let name: String
        let songs: [RequestedSong]
        let skippedTracks: Int
    }

    enum ImportError: LocalizedError {
        case invalidLink, albumLink, accessDenied, notAvailable, serviceAuthorization, invalidResponse, noSongs

        var errorDescription: String? {
            switch self {
            case .invalidLink: "Paste an Apple Music playlist link from music.apple.com."
            case .albumLink: "This is an Apple Music album link. Open a playlist in Apple Music and copy its share link."
            case .accessDenied: "Allow Apple Music access for Setlist in System Settings to import playlists."
            case .notAvailable: "Apple Music could not open this playlist. Check that the link is shared and available in its region."
            case .serviceAuthorization: "Apple Music couldn’t authorize this Setlist build. Use a build signed with MusicKit enabled, or import the songs as text or CSV."
            case .invalidResponse: "Apple Music returned an incomplete playlist. Try importing it again."
            case .noSongs: "This playlist has no songs available to import."
            }
        }
    }

    static func fetch(_ link: AppleMusicPlaylistLink) async throws -> Preview {
        guard await MusicAuthorization.request() == .authorized else { throw ImportError.accessDenied }
        try Task.checkCancellation()
        do {
            let storefront: String
            if let region = link.storefront {
                storefront = region
            } else {
                storefront = try await MusicDataRequest.currentCountryCode
            }

            return try await fetch(link, storefront: storefront) { url in
                let request = URLRequest(url: url, timeoutInterval: 30)
                return try await MusicDataRequest(urlRequest: request).response().data
            }
        } catch MusicTokenRequestError.developerTokenRequestFailed {
            throw ImportError.serviceAuthorization
        } catch let error as MusicDataRequest.Error {
            switch error.status {
            case 401, 403: throw ImportError.serviceAuthorization
            case 404: throw ImportError.notAvailable
            default: throw error
            }
        }
    }

    static func fetch(
        _ link: AppleMusicPlaylistLink,
        storefront: String,
        request: (URL) async throws -> Data
    ) async throws -> Preview {
        guard AppleMusicPlaylistLink.isStorefront(storefront) else { throw ImportError.invalidResponse }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "api.music.apple.com"
        endpoint.path = "/v1/catalog/\(storefront.lowercased())/playlists/\(link.id)"
        endpoint.queryItems = [URLQueryItem(name: "include", value: "tracks")]
        guard let playlistURL = endpoint.url else { throw ImportError.invalidResponse }

        let decoder = JSONDecoder()
        let response = try await decoder.decode(PlaylistResponse.self, from: request(playlistURL))
        guard let playlist = response.data.first else { throw ImportError.notAvailable }

        endpoint.path += "/tracks"
        endpoint.queryItems = nil
        guard let tracksURL = endpoint.url else { throw ImportError.invalidResponse }
        var page: TrackPage
        if let included = playlist.relationships?.tracks {
            page = included
        } else {
            page = try await decoder.decode(TrackPage.self, from: request(tracksURL))
        }

        var songs: [RequestedSong] = []
        var skippedTracks = 0
        var visited = Set<URL>()
        while true {
            try Task.checkCancellation()
            for item in page.data {
                guard item.type == "songs", let attributes = item.attributes,
                      let name = attributes.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                    skippedTracks += 1
                    continue
                }
                songs.append(RequestedSong(
                    artist: attributes.artistName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    title: name
                ))
            }

            guard let next = page.next else { break }
            guard let url = URL(string: next, relativeTo: tracksURL)?.absoluteURL,
                  url.scheme == "https", url.host == tracksURL.host,
                  url.port == nil, url.user == nil, url.password == nil, url.fragment == nil,
                  url.path == tracksURL.path, visited.insert(url).inserted else {
                throw ImportError.invalidResponse
            }
            try Task.checkCancellation()
            page = try await decoder.decode(TrackPage.self, from: request(url))
        }

        guard !songs.isEmpty else { throw ImportError.noSongs }
        return Preview(name: playlist.attributes.name, songs: songs, skippedTracks: skippedTracks)
    }

    private struct PlaylistResponse: Decodable {
        struct Playlist: Decodable {
            struct Attributes: Decodable { let name: String }
            struct Relationships: Decodable { let tracks: TrackPage? }
            let attributes: Attributes
            let relationships: Relationships?
        }
        let data: [Playlist]
    }

    private struct TrackPage: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable {
                let name: String?
                let artistName: String?
            }
            let type: String
            let attributes: Attributes?
        }
        let data: [Item]
        let next: String?
    }
}
