import SwiftUI
import UniformTypeIdentifiers

struct CSVRequestImportView: View {
    @Environment(\.setlistTheme) private var theme
    struct Draft {
        var filename: String?
        var document: CSVRequestDocument?
        var hasHeader = true
        var titleColumn: Int?
        var artistColumn: Int?
        var preview: CSVRequestDocument.Preview?
        var isConfirmed = false
        var isLoading = false
        var error: String?

        var confirmedSongs: [RequestedSong]? {
            isConfirmed && !isLoading ? preview?.songs : nil
        }

        mutating func suggestColumns() {
            let columns = document?.suggestedColumns(hasHeader: hasHeader)
            titleColumn = columns?.title
            artistColumn = columns?.artist
            updatePreview()
        }

        mutating func updatePreview() {
            isConfirmed = false
            guard let titleColumn, titleColumn != artistColumn else {
                preview = nil
                return
            }
            preview = document?.preview(title: titleColumn, artist: artistColumn, hasHeader: hasHeader)
        }
    }

    @Binding var draft: Draft
    @State private var showsFileImporter = false
    @State private var isDropTargeted = false
    @State private var importTask: Task<Void, Never>?
    @State private var pendingImportID: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                dropArea

                if draft.isLoading {
                    ProgressView("Reading CSV…")
                }

                if let error = draft.error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(theme.error)
                }

                if let document = draft.document {
                    Group {
                        columnMapping(document)
                        if let preview = draft.preview {
                            previewList(preview)
                        }
                    }
                    .disabled(draft.isLoading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [.commaSeparatedText]) { result in
            switch result {
            case .success(let url): load(url, for: beginImport())
            case .failure(let error): draft.error = error.localizedDescription
            }
        }
        .onChange(of: draft.hasHeader) { draft.suggestColumns() }
        .onChange(of: draft.titleColumn) { draft.updatePreview() }
        .onChange(of: draft.artistColumn) { draft.updatePreview() }
        .onDisappear { cancelImport() }
    }

    private var dropArea: some View {
        HStack(spacing: 12) {
            Image(systemName: "tablecells")
                .font(.title2)
                .foregroundStyle(isDropTargeted ? theme.selectedText : theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(draft.filename ?? "Drop a CSV here")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(draft.filename == nil ? "CSV UTF-8 · up to 5 MB" : "Drop another CSV to replace this file.")
                    .font(.caption)
                    .foregroundStyle(isDropTargeted ? theme.selectedText : theme.muted)
            }
            Spacer()
            Button(draft.filename == nil ? "Choose CSV…" : "Choose Another CSV…") {
                cancelImport()
                showsFileImporter = true
            }
        }
        .foregroundStyle(isDropTargeted ? theme.selectedText : theme.text)
        .padding(14)
        .background(isDropTargeted ? theme.sel : theme.card,
                    in: RoundedRectangle(cornerRadius: theme.smallRadius))
        .overlay {
            RoundedRectangle(cornerRadius: theme.smallRadius)
                .strokeBorder(isDropTargeted ? theme.selectedText : theme.line, style: StrokeStyle(dash: [5, 4]))
                .allowsHitTesting(false)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: acceptDrop)
    }

    private func columnMapping(_ document: CSVRequestDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("First row contains column names", isOn: $draft.hasHeader)
            HStack(alignment: .top, spacing: 16) {
                Picker("Title", selection: $draft.titleColumn) {
                    Text("Select column").tag(nil as Int?)
                    columns(document)
                }
                Picker("Artist", selection: $draft.artistColumn) {
                    Text("No artist column").tag(nil as Int?)
                    columns(document)
                }
            }
            if let title = draft.titleColumn, title == draft.artistColumn {
                Text("Choose different columns for title and artist.")
                    .foregroundStyle(theme.muted)
            } else if draft.titleColumn == nil {
                Text("Choose the title column to preview the songs.")
                    .foregroundStyle(theme.muted)
            }
        }
    }

    private func columns(_ document: CSVRequestDocument) -> some View {
        ForEach(0..<document.columnCount, id: \.self) { column in
            Text(document.columnLabel(column, hasHeader: draft.hasHeader)).tag(Optional(column))
        }
    }

    private func previewList(_ preview: CSVRequestDocument.Preview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Song preview (\(preview.songs.count))").font(.headline)
                Spacer()
                if draft.isConfirmed {
                    Label("Columns confirmed", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(theme.success)
                } else {
                    Button("Confirm columns") { draft.isConfirmed = true }
                        .buttonStyle(SetlistButtonStyle())
                        .disabled(preview.songs.isEmpty)
                }
            }

            if preview.skippedRows > 0 {
                Text("Rows skipped because the title is empty: \(preview.skippedRows)")
                    .font(.caption)
                    .foregroundStyle(theme.muted)
            }

            if preview.songs.isEmpty {
                Text("No song titles found in this column.")
                    .foregroundStyle(theme.muted)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(preview.songs) { song in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).fontWeight(.medium)
                            if !song.artist.isEmpty {
                                Text(song.artist).font(.caption).foregroundStyle(theme.muted)
                            }
                        }
                        SetlistDivider()
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard providers.count == 1, let provider = providers.first,
              provider.canLoadObject(ofClass: URL.self) else {
            draft.error = "Drop one CSV file at a time."
            return false
        }
        let importID = beginImport()
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            Task { @MainActor in
                guard pendingImportID == importID else { return }
                guard let url else {
                    cancelImport()
                    draft.error = "Setlist could not open the dropped file."
                    return
                }
                load(url, for: importID)
            }
        }
        return true
    }

    private func beginImport() -> UUID {
        cancelImport()
        let id = UUID()
        pendingImportID = id
        draft.error = nil
        draft.isLoading = true
        return id
    }

    private func cancelImport() {
        pendingImportID = nil
        importTask?.cancel()
        importTask = nil
        draft.isLoading = false
    }

    private func load(_ url: URL, for importID: UUID) {
        importTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CSVRequestDocument.read(from: url) }
            }.value
            guard !Task.isCancelled, pendingImportID == importID else { return }
            pendingImportID = nil
            importTask = nil
            draft.isLoading = false
            switch result {
            case .success(let document):
                draft = Draft(filename: url.lastPathComponent, document: document)
                draft.suggestColumns()
            case .failure(let error):
                draft.error = error.localizedDescription
            }
        }
    }
}
