import SwiftUI

struct Sidebar: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var eventStore: EventStore
    @Binding var route: AppRoute
    @State private var errorMessage: String?

    var body: some View {
        List(selection: selectedEventID) {
            Section("Library") {
                SidebarMenuRow(title: "Home", systemImage: "house", isCurrent: route == .home) {
                    route = .home
                }
                SidebarMenuRow(title: "Events", systemImage: "calendar", isCurrent: route == .eventsHome) {
                    route = .eventsHome
                }
                SidebarMenuRow(title: "Songs to Find", systemImage: "music.note.list", isCurrent: route == .songsToFind) {
                    route = .songsToFind
                }
                SidebarMenuRow(title: "Music locations", systemImage: "externaldrive", isCurrent: route == .musicLocations) {
                    route = .musicLocations
                }
            }

            Section("Events") {
                ForEach(eventStore.events) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.name).fontWeight(.semibold)
                        Text(eventSummary(event))
                            .font(.caption)
                            .foregroundStyle(route.activeEventID == event.id ? theme.selectedText : theme.muted)
                    }
                    .foregroundStyle(route.activeEventID == event.id ? theme.selectedText : theme.text)
                    .listRowBackground(route.activeEventID == event.id ? theme.sel : Color.clear)
                    .tag(event.id)
                    .contextMenu {
                        Button("Delete event", role: .destructive) {
                            do {
                                try eventStore.delete(event)
                                if case let .event(selectedID) = route, selectedID == event.id {
                                    route = .eventsHome
                                }
                            } catch {
                                errorMessage = "Setlist could not delete this event."
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.side)
        .navigationTitle("Setlist")
        .toolbar {
            Button {
                route = .newEvent
            } label: {
                Label("New event", systemImage: "plus")
            }
        }
        .alert("Setlist couldn’t save your change", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
    }

    private var selectedEventID: Binding<SetlistEvent.ID?> {
        Binding(
            get: {
                guard case let .event(id) = route else { return nil }
                return id
            },
            set: { id in
                if let id { route = .event(id) }
            }
        )
    }

    private func eventSummary(_ event: SetlistEvent) -> String {
        let date = event.date?.formatted(.dateTime.month(.abbreviated).day()) ?? "No date"
        let requests = event.requestSongs.isEmpty ? "Draft" : "\(event.requestSongs.count) requests"
        return "\(date) · \(requests)"
    }
}

private struct SidebarMenuRow: View {
    @Environment(\.setlistTheme) private var theme
    let title: String
    let systemImage: String
    var isCurrent = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label {
                Text(title).foregroundStyle(isCurrent ? theme.selectedText : theme.text)
            } icon: {
                Image(systemName: systemImage)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(isCurrent ? theme.selectedText : theme.accent)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(isCurrent ? theme.sel : isHovered ? theme.hover : .clear)
                .clipShape(RoundedRectangle(cornerRadius: theme.smallRadius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: theme.smallRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onHover { isHovered = $0 }
    }
}
