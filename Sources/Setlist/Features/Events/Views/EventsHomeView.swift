import SwiftUI

struct EventsHomeView: View {
    @EnvironmentObject private var eventStore: EventStore
    let onSelectEvent: (SetlistEvent.ID) -> Void
    let onNewEvent: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("EVENTS")
                    .font(.headline)
                    .foregroundStyle(Color.setlistBlue)
                Text("Every event, ready to prep.")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                Text("Open an event to review its requests, match tracks, and build its crate.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            if eventStore.events.isEmpty {
                ContentUnavailableView("No events yet", systemImage: "calendar.badge.plus", description: Text("Create your first event to bring in a client request."))
                    .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(eventStore.events) { event in
                        Button { onSelectEvent(event.id) } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "calendar")
                                    .font(.title3)
                                    .foregroundStyle(Color.setlistBlue)
                                    .frame(width: 30)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(event.name).fontWeight(.semibold)
                                    Text(eventHomeSummary(event))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(18)
                            .background(Color.primary.opacity(0.045))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("New event", action: onNewEvent)
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .padding(48)
        .frame(maxWidth: 920, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func eventHomeSummary(_ event: SetlistEvent) -> String {
        let date = event.date?.formatted(.dateTime.month(.abbreviated).day()) ?? "No date"
        return "\(date) · \(event.requestSongs.count) request\(event.requestSongs.count == 1 ? "" : "s")"
    }
}
