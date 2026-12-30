import SwiftUI

struct ImportRequestView: View {
    @EnvironmentObject private var eventStore: EventStore
    let existingEvent: SetlistEvent?
    let onSave: (SetlistEvent) -> Void
    let onCheckLibrary: (SetlistEvent) -> Void

    @State private var name = ""
    @State private var hasDate = false
    @State private var date = Date()
    @State private var source: RequestSource = .paste
    @State private var requestText = ""
    @State private var confirmation: String?
    @State private var errorMessage: String?

    init(
        event: SetlistEvent?,
        onSave: @escaping (SetlistEvent) -> Void,
        onCheckLibrary: @escaping (SetlistEvent) -> Void
    ) {
        existingEvent = event
        self.onSave = onSave
        self.onCheckLibrary = onCheckLibrary
        _name = State(initialValue: event?.name ?? "")
        _hasDate = State(initialValue: event?.date != nil)
        _date = State(initialValue: event?.date ?? .now)
        _requestText = State(initialValue: event?.requestSongs.map(\.displayName).joined(separator: "\n") ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(existingEvent == nil ? "NEW EVENT" : "EVENT REQUEST")
                        .font(.headline)
                        .foregroundStyle(Color.setlistBlue)
                    Text("Bring in the request.")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                    Text("Name the event, then import the request in whatever form your client sent it.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                GroupBox("Event details") {
                    VStack(spacing: 14) {
                        TextField("Event name", text: $name)
                            .textFieldStyle(.roundedBorder)
                        Toggle("Add event date", isOn: $hasDate)
                        if hasDate {
                            DatePicker("", selection: $date, displayedComponents: .date)
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(4)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Import source").font(.headline)
                    Picker("Import source", selection: $source) {
                        ForEach(RequestSource.allCases) { source in
                            Text(source.title).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(.horizontal, 48)
            .padding(.top, 48)
            .padding(.bottom, 24)
            .frame(maxWidth: 920, alignment: .leading)

            Divider()

            importBody
                .padding(.horizontal, 48)
                .padding(.vertical, 20)
                .frame(maxWidth: 920, maxHeight: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Read-only setup. Music files and existing Serato crates stay untouched.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button(existingEvent == nil ? "Save event" : "Save changes") {
                        save()
                    }
                    Button("Check my library") {
                        guard let event = save() else { return }
                        onCheckLibrary(event)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let confirmation {
                    Text(confirmation)
                        .foregroundStyle(.green)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 18)
            .frame(maxWidth: 920, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private var importBody: some View {
        switch source {
        case .paste:
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $requestText)
                    .font(.body)
                    .padding(10)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
                    .frame(maxHeight: .infinity)
                    .layoutPriority(1)

                Text("One request per line. Use “Artist — Title” when possible; Setlist keeps the original text when it cannot confidently split it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxHeight: .infinity)
            .layoutPriority(1)
        case .spotify, .appleMusic, .spreadsheet:
            ContentUnavailableView(
                "Coming in a later build",
                systemImage: source.systemImage,
                description: Text("We’re beginning with pasted requests so the core local workflow is solid before adding external services and file formats."))
                .frame(maxWidth: .infinity, minHeight: 180)
        }
    }

    @discardableResult
    private func save() -> SetlistEvent? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let parsedSongs = source == .paste ? RequestParser.parse(requestText) : existingEvent?.requestSongs ?? []
        let songs = RequestParser.reconcile(parsedSongs, against: existingEvent?.requestSongs ?? [])
        let activeRequestIDs = Set(songs.map { $0.id.uuidString })
        let event = SetlistEvent(
            id: existingEvent?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            date: hasDate ? date : nil,
            requestSongs: songs,
            selectedTrackPaths: (existingEvent?.selectedTrackPaths ?? [:]).filter { activeRequestIDs.contains($0.key) },
            autoMatchedRequestIDs: (existingEvent?.autoMatchedRequestIDs ?? []).intersection(activeRequestIDs),
            substituteNames: (existingEvent?.substituteNames ?? [:]).filter { activeRequestIDs.contains($0.key) },
            createdAt: existingEvent?.createdAt ?? .now
        )
        do {
            try eventStore.save(event)
            errorMessage = nil
            confirmation = "Saved \(songs.count) request\(songs.count == 1 ? "" : "s")."
            onSave(event)
            return event
        } catch {
            confirmation = nil
            errorMessage = "Setlist could not save this event. Please try again."
            return nil
        }
    }
}

private enum RequestSource: CaseIterable, Identifiable {
    case paste, spotify, appleMusic, spreadsheet

    var id: Self { self }
    var title: String {
        switch self {
        case .paste: "Paste text"
        case .spotify: "Spotify playlist"
        case .appleMusic: "Apple Music"
        case .spreadsheet: "Spreadsheet / CSV"
        }
    }
    var systemImage: String {
        switch self {
        case .paste: "doc.on.clipboard"
        case .spotify: "music.note"
        case .appleMusic: "music.note"
        case .spreadsheet: "tablecells"
        }
    }
}
