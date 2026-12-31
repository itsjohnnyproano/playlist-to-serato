import SwiftUI

struct HomeView: View {
    @Environment(\.setlistTheme) private var theme
    let events: [SetlistEvent]
    let lastOpenedEventID: SetlistEvent.ID?
    let onImport: () -> Void
    let onOpenEvent: (SetlistEvent.ID) -> Void
    let onViewEvents: () -> Void

    private var resumeEvent: SetlistEvent? {
        events.first { $0.id == lastOpenedEventID } ?? events.max { $0.createdAt < $1.createdAt }
    }

    private var upcoming: [SetlistEvent] {
        let today = Calendar.current.startOfDay(for: .now)
        return Array(events
            .compactMap { event -> (event: SetlistEvent, date: Date)? in
                guard let date = event.date, date >= today, event.id != resumeEvent?.id else { return nil }
                return (event, date)
            }
            .sorted { $0.date < $1.date }
            .prefix(3)
            .map(\.event))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Home")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                welcome
                if let resumeEvent {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Continue preparing")
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        eventRow(resumeEvent, symbol: "arrow.right.circle.fill", action: "Resume event")
                    }
                }
                if !upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Upcoming events").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button("View all events", action: onViewEvents).buttonStyle(.borderless)
                        }
                        ForEach(upcoming) { event in
                            eventRow(event, symbol: "chevron.right", action: "Open event")
                        }
                    }
                }
            }
            .frame(maxWidth: SetlistTheme.contentWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
        }
        .background(theme.bg)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welcome to Setlist")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text("Bring in a playlist or request list and find the tracks in your music library.")
                .font(.title3)
                .foregroundStyle(theme.muted)
                .frame(maxWidth: 340, alignment: .leading)
            Button(action: onImport) {
                Label("Import requests", systemImage: "plus")
            }
            .buttonStyle(SetlistButtonStyle())
            .controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .trailing) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Color.clear.frame(width: 435)
                    Spacer(minLength: 0)
                    recordArtwork
                }
                Color.clear
            }
        }
        .background {
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .fill(theme.banner.style)
        }
        .clipShape(RoundedRectangle(cornerRadius: theme.cardRadius))
    }

    private var recordArtwork: some View {
        ZStack {
            Circle().fill(theme.art.opacity(0.09))
            Circle().strokeBorder(theme.art.opacity(0.16), lineWidth: 1).padding(13)
            Circle().strokeBorder(theme.art.opacity(0.21), lineWidth: 1).padding(25)
            Circle().fill(theme.art.opacity(0.13)).padding(47)
            Image(systemName: "waveform")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(theme.art)
        }
        .frame(width: 158, height: 158)
        .padding(.trailing, 28)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func eventRow(_ event: SetlistEvent, symbol: String, action: String) -> some View {
        let date = event.date?.formatted(date: .abbreviated, time: .omitted) ?? "No date"
        let count = event.requestSongs.count
        let requests = count == 1 ? "1 request" : "\(count) requests"
        return Button {
            onOpenEvent(event.id)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "calendar")
                    .foregroundStyle(theme.selectedText)
                    .frame(width: 38, height: 38)
                    .background(theme.sel, in: RoundedRectangle(cornerRadius: theme.smallRadius))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.name).font(.headline)
                    Text("\(date) · \(requests)")
                        .font(.subheadline)
                        .foregroundStyle(theme.muted)
                }
                Spacer()
                Label(action, systemImage: symbol)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: theme.cardRadius)
                    .strokeBorder(theme.line)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(action): \(event.name), \(date), \(requests)")
    }
}
