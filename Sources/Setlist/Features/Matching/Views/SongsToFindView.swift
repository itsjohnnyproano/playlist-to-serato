import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SongsToFindView: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @EnvironmentObject private var musicLocations: MusicLocationStore
    @EnvironmentObject private var playback: PlaybackController

    @AppStorage(SetlistPreferences.skipSongsToFindRemovalConfirmation) private var skipRemovalConfirmation = false
    @AppStorage("songsToFindSortOrder") private var sortOrder: SongsToFindQueue.SortOrder = .soonestEvent
    @State private var selection: SongsToFindQueue.Request.ID?
    @State private var copiedRequest: SongsToFindQueue.Request.ID?
    @State private var showsPicker = false
    @State private var pendingImport: Import?
    @State private var message: String?
    @State private var isLoading = true

    private struct Import: Identifiable {
        let id = UUID()
        let request: SongsToFindQueue.Request
        let urls: [URL]
    }

    var body: some View {
        let rows = SongsToFindQueue.rows(events: eventStore.events, indexedTracks: trackIndexStore.tracksByPath, sort: sortOrder)
        let activeRow = rows.first { $0.id == selection }
        let request = activeRow?.request
        Group {
            if isLoading {
                ProgressView("Loading songs to find…")
            } else if rows.isEmpty {
                ContentUnavailableView(
                    "No songs to find",
                    systemImage: "music.note.list",
                    description: Text("Requests with no suggestions appear here after a library check.").foregroundStyle(theme.muted)
                )
            } else {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Songs to Find")
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Picker("Sort by", selection: $sortOrder) {
                                ForEach(SongsToFindQueue.SortOrder.allCases, id: \.self) { order in
                                    Text(order.title).tag(order)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                        }
                        .padding(16)

                        List(selection: $selection) {
                            ForEach(rows) { row in
                                queueRow(row.request, isReady: !row.versions.isEmpty)
                                    .foregroundStyle(selection == row.id ? theme.selectedText : theme.text)
                                    .listRowBackground(selection == row.id ? theme.sel : theme.card)
                                    .tag(row.id)
                                    .contextMenu {
                                        Button("Remove from Songs to Find", systemImage: "minus.circle") {
                                            remove(row.request)
                                        }
                                    }
                            }
                        }
                        .listStyle(.inset)
                        .scrollContentBackground(.hidden)
                    }
                    .frame(width: 264)
                    .background(theme.card)

                    SetlistDivider(vertical: true)

                    if let activeRow {
                        details(activeRow.request, versions: activeRow.versions)
                            .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar() }
                    }
                }
                .onChange(of: rows.map(\.id), initial: true) { _, ids in
                    if let selection, ids.contains(selection) { return }
                    selection = ids.first
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await trackIndexStore.loadSavedIndex()
            isLoading = false
        }
        .task(id: pendingImport?.id) {
            if let pendingImport { await addVersions(pendingImport) }
        }
        .onChange(of: selection) { copiedRequest = nil }
        .onDisappear { playback.stop() }
        .fileImporter(isPresented: $showsPicker, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                if let request, !urls.isEmpty {
                    pendingImport = Import(request: request, urls: urls)
                }
            case .failure(let error):
                message = error.localizedDescription
            }
        }
        .alert("Songs to Find", isPresented: Binding(
            get: { message != nil || playback.errorMessage != nil },
            set: { if !$0 { message = nil; playback.dismissError() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? playback.errorMessage ?? "")
        }
    }

    private func queueRow(_ request: SongsToFindQueue.Request, isReady: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(request.song.title)
                .font(.headline)
                .lineLimit(2)
            let context = [request.song.artist, request.eventName].filter { !$0.isEmpty }
            Text(context.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(selection == request.id ? theme.selectedText : theme.muted)
                .lineLimit(2)
            if sortOrder == .soonestEvent, let date = request.eventDate {
                Text(date, format: .dateTime.month(.abbreviated).day().year())
                    .font(.caption)
                    .foregroundStyle(selection == request.id ? theme.selectedText : theme.muted)
            }
            status(isReady: isReady, selected: selection == request.id)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func status(isReady: Bool, selected: Bool = false) -> some View {
        Label(isReady ? "Ready to review" : "To find", systemImage: isReady ? "headphones" : "magnifyingglass")
            .font(.caption.weight(.medium))
            .foregroundStyle(selected ? theme.selectedText : theme.muted)
    }

    private func details(_ request: SongsToFindQueue.Request, versions: [LocalTrack]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        status(isReady: !versions.isEmpty)
                        Spacer(minLength: 0)
                        Button("Remove from list", systemImage: "minus.circle") { remove(request) }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(theme.muted)
                            .accessibilityLabel("Remove from Songs to Find")
                    }
                    Text(request.song.title)
                        .font(.system(size: 30, weight: .bold))
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    let context = [request.song.artist, request.eventName].filter { !$0.isEmpty }
                    Text(context.joined(separator: " · "))
                        .foregroundStyle(theme.muted)
                        .textSelection(.enabled)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { requestActions(request) }
                            .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 8) { requestActions(request) }
                    }
                    .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: theme.cardRadius)
                        .fill(theme.card)
                        .overlay { RoundedRectangle(cornerRadius: theme.cardRadius).strokeBorder(theme.line) }
                }

                if pendingImport != nil {
                    ProgressView("Indexing downloaded tracks…")
                }

                if versions.isEmpty {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No versions added yet").font(.headline)
                            Text("Add one or more audio files from an approved music folder.")
                                .foregroundStyle(theme.muted)
                        }
                    } icon: {
                        Image(systemName: "waveform")
                            .foregroundStyle(theme.accent)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 4)
                } else {
                    Text("Versions (\(versions.count))")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 236), spacing: 12, alignment: .top)], spacing: 12) {
                        ForEach(versions, id: \.path) { track in
                            versionCard(track, for: request)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: SetlistTheme.contentWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func requestActions(_ request: SongsToFindQueue.Request) -> some View {
        Button("Add downloaded tracks…", systemImage: "plus") { showsPicker = true }
            .buttonStyle(SetlistButtonStyle())
            .disabled(pendingImport != nil)
        let copied = copiedRequest == request.id
        Button(copied ? "Copied" : "Copy artist and title", systemImage: copied ? "checkmark" : "doc.on.doc") {
            let text = [request.song.artist, request.song.title].filter { !$0.isEmpty }.joined(separator: " ")
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(text, forType: .string) {
                copiedRequest = request.id
            }
        }
        .buttonStyle(SetlistButtonStyle(prominent: false))
    }

    private func versionCard(_ track: LocalTrack, for request: SongsToFindQueue.Request) -> some View {
        let isPlaying = playback.currentTrack?.path == track.path && playback.isPlaying
        let isCurrent = playback.currentTrack?.path == track.path
        let labels = MatchEngine.versionLabels(for: track).map { $0.capitalized }
        let filename = URL(fileURLWithPath: track.path).lastPathComponent
        let duration = track.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    playback.toggle(track: track, locations: musicLocations.locations)
                } label: {
                    PlayPauseIcon(isPlaying: isPlaying, size: 13)
                        .foregroundStyle(isCurrent ? theme.btnText : theme.selectedText)
                        .frame(width: 38, height: 38)
                        .background(isCurrent ? theme.button.style : AnyShapeStyle(theme.sel), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PreviewControlButtonStyle())
                .accessibilityLabel(isPlaying ? "Pause \(track.title)" : "Preview \(track.title)")

                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.headline).textSelection(.enabled)
                    if !track.artist.isEmpty {
                        Text(track.artist).foregroundStyle(theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !labels.isEmpty {
                Text(labels.joined(separator: " · "))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text([track.bpmDisplay.map { "\($0) BPM" }, track.fileType, duration].compactMap { $0 }.joined(separator: " · "))
                Text(filename).lineLimit(1).truncationMode(.middle).help(track.path)
            }
            .font(.caption)
            .foregroundStyle(theme.muted)
            SetlistDivider()
            Button("Use for this event") { assign(track, to: request) }
                .buttonStyle(SetlistButtonStyle(prominent: false))
                .accessibilityLabel("Use \(track.title) for \(request.eventName)")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .strokeBorder(isCurrent ? theme.accent : theme.line)
                .allowsHitTesting(false)
        }
    }

    private func remove(_ request: SongsToFindQueue.Request) {
        var skipNextTime = false
        if !skipRemovalConfirmation {
            let alert = NSAlert()
            alert.messageText = "Remove from Songs to Find?"
            alert.informativeText = "“\(request.song.title)” will stay in \(request.eventName)."
            let confirm = alert.addButton(withTitle: "Remove")
            confirm.keyEquivalent = "\r"
            let cancel = alert.addButton(withTitle: "Cancel")
            cancel.keyEquivalent = "\u{1b}"
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don’t ask again"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            skipNextTime = alert.suppressionButton?.state == .on
        }

        do {
            try eventStore.dismissFromSongsToFind(eventID: request.eventID, requestID: request.song.id)
            if skipNextTime { skipRemovalConfirmation = true }
            if selection == request.id { playback.stop() }
        } catch {
            message = "Setlist couldn’t remove this request from Songs to Find. \(error.localizedDescription)"
        }
    }

    private func assign(_ track: LocalTrack, to request: SongsToFindQueue.Request) {
        guard let event = eventStore.events.first(where: { $0.id == request.eventID }),
              event.requestSongs.contains(where: { $0.id == request.song.id }),
              event.selectedTrackPaths[request.song.id.uuidString] == nil else { return }
        do {
            try eventStore.selectTrack(eventID: request.eventID, requestID: request.song.id, trackPath: track.path)
            playback.stop()
        } catch {
            message = "Setlist couldn’t save your selection. \(error.localizedDescription)"
        }
    }

    private func addVersions(_ batch: Import) async {
        defer { pendingImport = nil }
        let revision = trackIndexStore.revision
        let locations = musicLocations.locations
        var tracks: [LocalTrack] = []
        var failures: [String] = []

        do {
            for url in batch.urls {
                try Task.checkCancellation()
                do {
                    tracks.append(try await LibraryScanner.readDownloadedTrack(url, locations: locations))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !tracks.isEmpty {
                try await trackIndexStore.upsertDownloadedTracks(tracks, expectedRevision: revision)
                try eventStore.saveDownloadedVersions(tracks.map(\.path), eventID: batch.request.eventID, requestID: batch.request.song.id)
            }
            if !failures.isEmpty {
                message = failures.joined(separator: "\n")
            }
        } catch is CancellationError {
            // The user left before the files finished indexing.
        } catch {
            message = "Setlist couldn’t finish adding the downloaded versions. \(error.localizedDescription)"
        }
    }
}
