import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @State private var route: AppRoute = .newEvent

    private var selectedEvent: SetlistEvent? {
        guard case let .event(id) = route else { return nil }
        return eventStore.events.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(
                route: $route
            )
        } detail: {
            if case let .scanning(scanningEvent) = route {
                LibraryScanView(event: scanningEvent) {
                    route = .matching(scanningEvent.id)
                }
            } else if case let .matching(eventID) = route {
                MatchingView(eventID: eventID) {
                    route = .event(eventID)
                }
            } else if route == .songsToFind {
                SongsToFindView()
            } else if route == .musicLocations {
                MusicLocationsView()
            } else if route == .eventsHome {
                EventsHomeView { eventID in
                    route = .event(eventID)
                } onNewEvent: {
                    route = .newEvent
                }
            } else if route == .newEvent || selectedEvent == nil {
                ImportRequestView(event: nil) { savedEvent in
                    route = .event(savedEvent.id)
                } onCheckLibrary: { savedEvent in
                    route = trackIndexStore.tracks.isEmpty ? .scanning(savedEvent) : .matching(savedEvent.id)
                }
            } else if let selectedEvent {
                ImportRequestView(event: selectedEvent) { _ in } onCheckLibrary: { savedEvent in
                    route = trackIndexStore.tracks.isEmpty ? .scanning(savedEvent) : .matching(savedEvent.id)
                }
                    .id(selectedEvent.id)
            }
        }
        .tint(.setlistBlue)
    }
}
