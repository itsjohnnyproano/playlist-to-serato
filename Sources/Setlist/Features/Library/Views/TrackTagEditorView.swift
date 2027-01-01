import AppKit
import SwiftUI

struct TrackTagEditorView: View {
    @Environment(\.setlistTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var locations: MusicLocationStore
    @EnvironmentObject private var trackIndex: TrackIndexStore

    let track: LocalTrack
    @State private var snapshot: TrackTagEditor.Snapshot?
    @State private var draft = TrackTags()
    @State private var suggestion: TrackTagSuggestions.Suggestion?
    @State private var isLookingUp = false
    @State private var isSaving = false
    @State private var isLoading = true
    @State private var lookupMessage: String?
    @State private var errorMessage: String?
    @State private var lookupTask: Task<Void, Never>?
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Genre and Year").font(.title2.bold())
            Text(track.artist.isEmpty ? track.title : "\(track.artist) — \(track.title)")
                .foregroundStyle(theme.muted)

            if isLoading {
                ProgressView("Reading file tags…")
            } else if let snapshot {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("Tag").bold()
                        Text("Current").bold()
                        Text("Proposed").bold()
                    }
                    GridRow {
                        Text("Genre")
                        Text(snapshot.tags.genre.isEmpty ? "—" : snapshot.tags.genre)
                        TextField("Proposed genre", text: $draft.genre).labelsHidden()
                    }
                    GridRow {
                        Text("Year")
                        Text(snapshot.tags.year.isEmpty ? "—" : snapshot.tags.year)
                        TextField("Proposed year", text: $draft.year).labelsHidden()
                    }
                }
                .textFieldStyle(.roundedBorder)
                .disabled(isSaving || saved)
                Button("Find suggestions", systemImage: "sparkle.magnifyingglass", action: findSuggestions)
                    .buttonStyle(SetlistButtonStyle(prominent: false))
                    .disabled(isLookingUp || isSaving || saved || track.artist.isEmpty)
                Text("Looks up the track’s artist and title on MusicBrainz and the iTunes Store.")
                    .font(.caption).foregroundStyle(theme.muted)

                if isLookingUp { ProgressView("Looking up tags…").controlSize(.small) }
                if let lookupMessage { Text(lookupMessage).foregroundStyle(theme.muted) }
                if let suggestion {
                    VStack(alignment: .leading, spacing: 8) {
                        if let url = suggestion.url {
                            Link("\(suggestion.artist) — \(suggestion.title)", destination: url)
                        }
                        if let year = suggestion.year {
                            Button("Use \(year)") { draft.year = year }
                        }
                        ForEach(suggestion.genres, id: \.self) { genre in
                            Button("Use \(genre)") { draft.genre = genre }
                        }
                    }
                    .disabled(isSaving || saved)
                    .buttonStyle(.link)
                }
                if !draft.cleaned.valid {
                    Text("Use a four-digit year and a genre of up to 512 bytes.")
                        .font(.caption).foregroundStyle(theme.error)
                }
            }

            if let errorMessage { Text(errorMessage).foregroundStyle(theme.error) }
            if saved {
                Text("Tags saved. In Serato, use Re-scan File Info to refresh this track.")
                    .foregroundStyle(theme.success)
            }

            HStack {
                Spacer()
                Button(saved ? "Done" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                if !saved {
                    Button("Save tags…", action: authorizeAndSave)
                        .buttonStyle(SetlistButtonStyle())
                        .disabled(isSaving || snapshot == nil || !draft.cleaned.valid || draft.cleaned == snapshot?.tags)
                }
            }
        }
        .padding(24)
        .frame(width: 550)
        .background(theme.bg)
        .interactiveDismissDisabled(isSaving)
        .task { await load() }
        .onDisappear { lookupTask?.cancel() }
    }

    private func load() async {
        defer { isLoading = false }
        do {
            let approved = locations.locations
            let value = try await Task.detached(priority: .userInitiated) {
                try LibraryScanner.inspectEditableTags(track, locations: approved)
            }.value
            snapshot = value
            draft = value.tags
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func findSuggestions() {
        isLookingUp = true
        lookupMessage = nil
        suggestion = nil
        lookupTask = Task {
            defer { isLookingUp = false }
            do {
                guard let result = try await TrackTagSuggestions.shared.lookup(artist: track.artist, title: track.title) else {
                    lookupMessage = "No unambiguous recording found. You can enter tags manually."
                    return
                }
                try Task.checkCancellation()
                suggestion = result
                if let year = result.year, draft.year == snapshot?.tags.year { draft.year = year }
                if result.genres.count == 1, draft.genre == snapshot?.tags.genre { draft.genre = result.genres[0] }
            } catch is CancellationError {
                return
            } catch {
                lookupMessage = "MusicBrainz couldn’t complete the lookup. You can still enter tags manually."
            }
        }
    }

    private func authorizeAndSave() {
        guard let snapshot else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.directoryURL = snapshot.file.deletingLastPathComponent()
        panel.prompt = "Allow and Save"
        panel.message = "Choose the folder containing this track to authorize saving Genre and Year."
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        do {
            try SeratoCrate.requireSeratoClosed()
        } catch {
            errorMessage = "Quit Serato before saving file tags."
            return
        }
        lookupTask?.cancel()
        let tags = draft.cleaned
        let revision = trackIndex.revision
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try TrackTagEditor.save(tags, from: snapshot, in: folder)
                }.value
                saved = true
                let updated = try await LibraryScanner.readDownloadedTrack(snapshot.file, locations: locations.locations)
                try await trackIndex.upsertDownloadedTrack(updated, expectedRevision: revision)
            } catch {
                errorMessage = saved
                    ? "The tags were saved. Refresh Music Library to update the index."
                    : error.localizedDescription
            }
        }
    }
}
