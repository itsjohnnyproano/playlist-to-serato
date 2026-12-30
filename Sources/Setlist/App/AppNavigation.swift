import Foundation

enum AppRoute: Equatable {
    case eventsHome
    case newEvent
    case songsToFind
    case musicLocations
    case event(SetlistEvent.ID)
    case scanning(SetlistEvent)
    case matching(SetlistEvent.ID)
}
