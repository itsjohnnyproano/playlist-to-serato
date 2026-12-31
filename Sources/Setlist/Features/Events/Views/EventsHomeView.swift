import SwiftUI

struct EventsHomeView: View {
    @Environment(\.setlistTheme) private var theme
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
                    .buttonStyle(SetlistButtonStyle())
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)

            SetlistDivider()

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
                                        .foregroundStyle(theme.accent)
                                        .frame(width: 30)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(event.name).fontWeight(.semibold)
                                        Text(eventHomeSummary(event))
                                            .font(.subheadline)
                                            .foregroundStyle(theme.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(theme.muted)
                                }
                                .padding(18)
                                .background(theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous))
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
        .background(theme.bg)
    }

    private func eventHomeSummary(_ event: SetlistEvent) -> String {
        let date = event.date?.formatted(.dateTime.month(.abbreviated).day()) ?? "No date"
        return "\(date) · \(event.requestSongs.count) request\(event.requestSongs.count == 1 ? "" : "s")"
    }
}
