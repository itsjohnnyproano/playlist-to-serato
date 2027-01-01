import SwiftUI

struct Sidebar: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var eventStore: EventStore
    @Binding var route: AppRoute
    @State private var errorMessage: String?

    var body: some View {
        List {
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
                SidebarMenuRow(title: "Music Library", systemImage: "music.note", isCurrent: route == .musicLibrary || route == .scanningLibrary) {
                    route = .musicLibrary
                }
                SidebarMenuRow(title: "Music locations", systemImage: "externaldrive", isCurrent: route == .musicLocations) {
                    route = .musicLocations
                }
            }

            Section("Events") {
                ForEach(eventStore.events) { event in
                    let isCurrent = route.activeEventID == event.id
                    Button {
                        route = .event(event.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.name).fontWeight(.semibold)
                            Text(eventSummary(event))
                                .font(.caption)
                                .foregroundStyle(isCurrent ? theme.selectedDetail : theme.muted)
                        }
                        .foregroundStyle(isCurrent ? theme.selectedText : theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    .listRowBackground(isCurrent ? theme.sel : Color.clear)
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
