import SwiftUI

struct EventsHomeView: View {
    @EnvironmentObject private var eventStore: EventStore
    let onSelectEvent: (SetlistEvent.ID) -> Void
    let onNewEvent: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Events")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("New event", action: onNewEvent)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)

            Divider()

            ScrollView {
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
            }
            .contentMargins(.horizontal, 28, for: .scrollContent)
            .contentMargins(.vertical, 20, for: .scrollContent)
        }
        .frame(maxWidth: 920, maxHeight: .infinity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func eventHomeSummary(_ event: SetlistEvent) -> String {
        let date = event.date?.formatted(.dateTime.month(.abbreviated).day()) ?? "No date"
        return "\(date) · \(event.requestSongs.count) request\(event.requestSongs.count == 1 ? "" : "s")"
    }
}
