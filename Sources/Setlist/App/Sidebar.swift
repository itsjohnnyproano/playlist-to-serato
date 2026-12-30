import SwiftUI

struct Sidebar: View {
    @EnvironmentObject private var eventStore: EventStore
    @Binding var route: AppRoute
    @State private var errorMessage: String?

    var body: some View {
        List(selection: selectedEventID) {
            Section("Library") {
                SidebarMenuRow(title: "Events", systemImage: "calendar") {
                    route = .eventsHome
                }
                SidebarMenuRow(title: "Songs to Find", systemImage: "music.note.list") {
                    route = .songsToFind
                }
                SidebarMenuRow(title: "Music locations", systemImage: "externaldrive") {
                    route = .musicLocations
                }
            }

            Section("Events") {
                ForEach(eventStore.events) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.name).fontWeight(.semibold)
                        Text(eventSummary(event))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                route = id.map(AppRoute.event) ?? .eventsHome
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
    let title: String
    let systemImage: String
    var isAvailable = true
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .foregroundStyle(isAvailable ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(isHovered ? Color.primary.opacity(0.08) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .onHover { isHovered = $0 }
    }
}
