import Foundation

@MainActor
final class MusicLocationStore: ObservableObject {
    @Published private(set) var locations: [MusicLocation] = []

    init() {
        locations = (try? LocalStorage.load([MusicLocation].self, named: "music-locations.json")) ?? []
    }

    func add(url: URL) throws {
        let location = try MusicLocation(url: url)
        var updatedLocations = locations
        if let index = updatedLocations.firstIndex(where: { $0.path == location.path }) {
            // Choosing the same folder again renews an expired or inaccessible bookmark.
            updatedLocations[index] = location
        } else {
            updatedLocations.append(location)
        }
        do {
            try LocalStorage.save(updatedLocations, named: "music-locations.json")
        } catch {
            throw MusicLocationError.saveLocations(underlying: error)
        }
        locations = updatedLocations
    }

    func remove(_ location: MusicLocation) throws {
        let updatedLocations = locations.filter { $0.id != location.id }
        try LocalStorage.save(updatedLocations, named: "music-locations.json")
        locations = updatedLocations
    }
}
