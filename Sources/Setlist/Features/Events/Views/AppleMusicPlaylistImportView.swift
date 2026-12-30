import SwiftUI

struct AppleMusicPlaylistImportView: View {
    struct Draft {
        var link = ""
        var preview: AppleMusicPlaylistImport.Preview?
    }

    @Binding var draft: Draft
    @State private var loadTask: Task<Void, Never>?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Apple Music playlist link", text: linkBinding,
                          prompt: Text("https://music.apple.com/…/playlist/…"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(loadPlaylist)

                Button("Load playlist", action: loadPlaylist)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canLoad)
            }

            if loadTask != nil {
                ProgressView("Loading Apple Music playlist…")
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            } else if draft.preview == nil {
                Text("Paste a shared playlist link to preview its songs.")
                    .foregroundStyle(.secondary)
            }

            if let preview = draft.preview {
                VStack(alignment: .leading, spacing: 6) {
                    Text(preview.name)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Label("\(preview.songs.count) songs loaded from Apple Music", systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Save the event or check your library to add these songs to its Request list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if preview.skippedTracks > 0 {
                        Text("Unavailable or non-song items skipped: \(preview.skippedTracks)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(preview.songs) { song in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).fontWeight(.medium)
                                if !song.artist.isEmpty {
                                    Text(song.artist).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Divider()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { cancelLoad() }
    }

    private var canLoad: Bool {
        loadTask == nil && !draft.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var linkBinding: Binding<String> {
        Binding(
            get: { draft.link },
            set: { text in
                guard text != draft.link else { return }
                cancelLoad()
                draft.link = text
                draft.preview = nil
                errorMessage = nil
            }
        )
    }

    private func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
    }

    private func loadPlaylist() {
        guard canLoad else { return }
        let link: AppleMusicPlaylistLink
        do {
            link = try AppleMusicPlaylistLink(draft.link)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        draft.preview = nil
        errorMessage = nil
        loadTask = Task {
            defer {
                if !Task.isCancelled { loadTask = nil }
            }
            do {
                let preview = try await AppleMusicPlaylistImport.fetch(link)
                try Task.checkCancellation()
                draft.preview = preview
            } catch {
                guard !Task.isCancelled else { return }
                if let importError = error as? AppleMusicPlaylistImport.ImportError {
                    errorMessage = importError.localizedDescription
                } else {
                    errorMessage = "Setlist could not load this playlist. Check your connection and try again."
                }
            }
        }
    }
}
