import SwiftUI

struct ContentView: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @AppStorage("lastOpenedEventID") private var lastOpenedEventID = ""
    @State private var route: AppRoute = .home

    private var selectedEvent: SetlistEvent? {
        guard case let .event(id) = route else { return nil }
        return eventStore.events.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(
                route: $route
            )
            .navigationSplitViewColumnWidth(min: 205, ideal: 230, max: 320)
        } detail: {
            if route == .home {
                HomeView(
                    events: eventStore.events,
                    lastOpenedEventID: UUID(uuidString: lastOpenedEventID),
                    onImport: { route = .newEvent },
                    onOpenEvent: { route = .event($0) },
                    onViewEvents: { route = .eventsHome }
                )
            } else if case let .scanning(scanningEvent) = route {
                LibraryScanView(event: scanningEvent) {
                    route = .matching(scanningEvent.id)
                }
            } else if case let .matching(eventID) = route {
                MatchingView(eventID: eventID) {
                    route = .event(eventID)
                }
            } else if route == .songsToFind {
                SongsToFindView()
            } else if route == .musicLibrary {
                MusicLibraryView(
                    onRefresh: { route = .scanningLibrary },
                    onMusicLocations: { route = .musicLocations }
                )
            } else if route == .scanningLibrary {
                LibraryScanView(event: nil) { route = .musicLibrary }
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
        .tint(theme.accent)
        .background(theme.bg)
        .onChange(of: route.activeEventID) { _, id in
            if let id { lastOpenedEventID = id.uuidString }
        }
    }
}
