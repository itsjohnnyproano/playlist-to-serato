import Foundation

enum AppRoute: Equatable {
    case home
    case eventsHome
    case newEvent
    case songsToFind
    case musicLocations
    case musicLibrary
    case scanningLibrary
    case event(SetlistEvent.ID)
    case scanning(SetlistEvent)
    case matching(SetlistEvent.ID)

    var activeEventID: SetlistEvent.ID? {
        switch self {
        case .event(let id), .matching(let id): id
        case .scanning(let event): event.id
        default: nil
        }
    }
}
