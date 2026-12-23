import AppKit
import SwiftUI

struct MatchingView: View {
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var playback: PlaybackController
    let eventID: SetlistEvent.ID
    @State private var selectedRequestID: RequestedSong.ID?
    @State private var candidates: [RequestedSong.ID: [TrackCandidate]] = [:]
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var crateMessage: String?
    @State private var showCrateConfirmation = false

    private var event: SetlistEvent? { eventStore.events.first { $0.id == eventID } }
    private var selectedRequest: RequestedSong? {
        guard let event else { return nil }
        return event.requestSongs.first { $0.id == selectedRequestID } ?? event.requestSongs.first
    }

    var body: some View {
        Group {
            if let event {
                HStack(spacing: 0) {
                    requestList(event)
                        .frame(width: 310)
                    Divider()
                    candidatePanel(event)
                }
            } else {
                ContentUnavailableView("Event not found", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .task { await buildMatches() }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar() }
        .confirmationDialog("Create a temporary test crate?", isPresented: $showCrateConfirmation) {
            Button("Create test crate") {
                guard let event else { return }
                do {
                    let url = try SeratoCrate.createTemporaryTestCrate(event: event)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    crateMessage = "Created a temporary test crate with \(chosenCount(event)) selected tracks. It has not been added to Serato."
                } catch {
                    crateMessage = "Could not create the test crate. Confirm that tracks are on your Mac’s internal drive and try again."
                }
            }
        } message: {
            Text("This creates a file in a temporary folder. Your Serato library and music files will not be changed.")
        }
        .alert("Test crate", isPresented: Binding(
            get: { crateMessage != nil },
            set: { if !$0 { crateMessage = nil } }
        )) {
            Button("OK", role: .cancel) { crateMessage = nil }
        } message: {
            Text(crateMessage ?? "")
        }
        .alert("Setlist couldn’t preview this track", isPresented: Binding(
            get: { playback.errorMessage != nil },
            set: { if !$0 { playback.dismissError() } }
        )) {
            Button("OK", role: .cancel) { playback.dismissError() }
        } message: {
            Text(playback.errorMessage ?? "Please try again.")
        }
    }

    private func requestList(_ event: SetlistEvent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("REQUEST LIST").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                Text("\(event.requestSongs.count) songs · \(chosenCount(event)) selected")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Create test crate…") { showCrateConfirmation = true }
                    .disabled(isLoading || chosenCount(event) == 0)
            }
            .padding(20)

            List(selection: $selectedRequestID) {
                ForEach(event.requestSongs) { request in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(request.displayName).lineLimit(1)
                        if isLoading {
                            Text("Checking library…")
                                .foregroundStyle(.secondary)
                        } else {
                            statusLabel(status(for: request, event: event))
                        }
                    }
                    .padding(.vertical, 5)
                    .tag(request.id)
                }
            }
            .listStyle(.inset)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder private func candidatePanel(_ event: SetlistEvent) -> some View {
        if isLoading {
            VStack(spacing: 14) {
                ProgressView()
                Text("Matching requests to your saved library index…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let request = selectedRequest {
            let matches = candidates[request.id] ?? []
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("CHOOSE TRACK VERSIONS").font(.headline).foregroundStyle(Color.setlistBlue)
                    Text(event.selectedTrackPaths[request.id.uuidString] == nil ? "Possible matches." : "Setlist finds. You choose.")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                    Text(event.selectedTrackPaths[request.id.uuidString] == nil
                         ? "These are suggestions only. This request remains Missing until you choose a version."
                         : "Original or standard clean versions are selected automatically only when the match is highly confident.")
                        .font(.title3).foregroundStyle(.secondary)

                    HStack {
                        Spacer()
                        if event.selectedTrackPaths[request.id.uuidString] != nil {
                            Button("Clear this track") {
                                do {
                                    try eventStore.clearTrackSelection(eventID: event.id, requestID: request.id)
                                    errorMessage = nil
                                } catch { errorMessage = "Setlist could not clear this track choice." }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, SetlistTheme.contentPadding)
                .padding(.top, SetlistTheme.contentPadding)
                .padding(.bottom, 24)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {

                        if matches.isEmpty {
                            ContentUnavailableView("Not in your library", systemImage: "magnifyingglass", description: Text("No local version reached Setlist’s confidence threshold. Keep it in Missing songs or search manually later."))
                                .frame(maxWidth: .infinity, minHeight: 240)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(matches) { candidate in
                                    candidateRow(candidate, request: request, event: event)
                                    if candidate.id != matches.last?.id { Divider() }
                                }
                            }
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                        Text("Choices save locally. Nothing is added to Serato until final crate creation.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(SetlistTheme.contentPadding)
                    .frame(maxWidth: SetlistTheme.contentWidth, alignment: .leading)
                }
            }
        } else {
            ContentUnavailableView("No requests yet", systemImage: "music.note.list")
        }
    }

    private func candidateRow(_ candidate: TrackCandidate, request: RequestedSong, event: SetlistEvent) -> some View {
        let isChosen = event.selectedTrackPaths[request.id.uuidString] == candidate.track.path
        let isPreviewing = playback.currentTrack?.path == candidate.track.path && playback.isPlaying
        return HStack(spacing: 14) {
            Button {
                playback.toggle(track: candidate.track, locations: musicLocationStore.locations)
            } label: {
                PlayPauseIcon(isPlaying: isPreviewing, size: 13)
                    .foregroundStyle(isPreviewing ? .white : Color.setlistBlue)
                    .frame(width: 44, height: 44)
                    .background(isPreviewing ? Color.setlistPreviewActive : Color.setlistBlue.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PreviewControlButtonStyle())
            .contentShape(Circle())
            .accessibilityLabel("Preview \(candidate.track.title)")

            Button {
                guard !isChosen else { return }
                do {
                    try eventStore.selectTrack(eventID: event.id, requestID: request.id, trackPath: candidate.track.path)
                    errorMessage = nil
                } catch { errorMessage = "Setlist could not save this track choice." }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: isChosen ? "checkmark.circle.inset.filled" : "circle")
                        .font(.title2).foregroundStyle(isChosen ? Color.setlistBlue : Color.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(candidate.track.artist.isEmpty ? candidate.track.title : "\(candidate.track.artist) — \(candidate.track.title)")
                        .fontWeight(.semibold)
                    Text("\(qualityText(candidate.track)) · \(durationText(candidate.track.duration)) · \(candidate.track.sourceFolder)")
                        .font(.caption).foregroundStyle(.secondary)
                    if !candidate.versionLabels.isEmpty {
                        Text(candidate.versionLabels.map { $0.capitalized }.joined(separator: " · "))
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                    Spacer()
                    Text("\(candidate.confidence)%")
                        .font(.headline).foregroundStyle(candidate.confidence >= 90 ? .green : .orange)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(isChosen ? Color.setlistBlue.opacity(0.10) : .clear)
    }

    private func status(for request: RequestedSong, event: SetlistEvent) -> RequestMatchStatus {
        MatchEngine.status(for: request, event: event, candidates: candidates[request.id] ?? [])
    }

    @ViewBuilder private func statusLabel(_ status: RequestMatchStatus) -> some View {
        switch status {
        case .autoMatched: Text("✓ Auto-matched").foregroundStyle(.green)
        case .chosen: Text("✓ Version chosen").foregroundStyle(.green)
        case .missing: Text("Missing track").foregroundStyle(.orange)
        }
    }

    private func chosenCount(_ event: SetlistEvent) -> Int { event.selectedTrackPaths.count }
    private func durationText(_ duration: TimeInterval?) -> String {
        guard let duration else { return "Unknown duration" }
        return Duration.seconds(duration).formatted(.time(pattern: .minuteSecond))
    }

    private func qualityText(_ track: LocalTrack) -> String {
        guard let bitrate = track.bitrateKbps else { return "\(track.fileType) · Quality unknown" }
        return "\(track.fileType) · ~\(bitrate) kbps"
    }

    private func buildMatches() async {
        guard let event else { return }
        await trackIndexStore.loadSavedIndex()
        selectedRequestID = selectedRequestID ?? event.requestSongs.first?.id
        let requests = event.requestSongs
        let catalog = await trackIndexStore.matchingCatalog()
        candidates = await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: requests.map { ($0.id, catalog.candidates(for: $0)) })
        }.value
        applyConservativeAutoMatches(for: event)
        isLoading = false
    }

    private func applyConservativeAutoMatches(for event: SetlistEvent) {
        let selections = Dictionary(uniqueKeysWithValues: event.requestSongs.compactMap { request in
            MatchEngine.automaticSelection(from: candidates[request.id] ?? []).map { (request.id.uuidString, $0.track.path) }
        })
        do {
            try eventStore.reconcileAutomaticSelections(
                eventID: event.id,
                requestIDs: event.requestSongs.map(\.id),
                selections: selections
            )
        } catch {
            errorMessage = "Setlist could not save automatic matches."
        }
    }
}
