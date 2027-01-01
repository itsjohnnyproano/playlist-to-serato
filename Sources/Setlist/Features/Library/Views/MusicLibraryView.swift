import AppKit
import Combine
import Darwin
import SwiftUI

private struct LibraryPlaybackKey: EnvironmentKey {
    static let defaultValue: PlaybackController? = nil
}

extension EnvironmentValues {
    var libraryPlayback: PlaybackController? {
        get { self[LibraryPlaybackKey.self] }
        set { self[LibraryPlaybackKey.self] = newValue }
    }
}

struct MusicLibraryView: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var trackIndex: TrackIndexStore
    @EnvironmentObject private var locations: MusicLocationStore
    @Environment(\.libraryPlayback) private var playback

    let onRefresh: () -> Void
    let onMusicLocations: () -> Void

    @AppStorage("seratoReadOnlyBookmarks") private var savedCrateBookmarks = Data()
    @State private var showingTagReview = false
    @State private var reviewLocked = false
    @State private var seratoLibrary: SeratoLibraryReader.Result?
    @State private var crateSelection = CrateScope.all
    @State private var crateMessage: String?
    @State private var loadingCrates = false
    @State private var crateRevision = UUID()
    @State private var needsCrateRefresh = false

    private enum CrateScope: Hashable {
        case all, serato, outside, crate(String)
    }

    private struct CrateNode: Identifiable {
        let name: String
        let id: String
        var isSmart = false
        var children: [CrateNode] = []
    }

    private var crateNodes: [CrateNode] {
        guard let seratoLibrary else { return [] }
        var roots: [CrateNode] = []
        for crate in seratoLibrary.crates {
            Self.insert(crate.components[...], prefix: [], isSmart: crate.isSmart, into: &roots)
        }
        return roots
    }

    private static func insert(_ components: ArraySlice<String>, prefix: [String], isSmart: Bool, into nodes: inout [CrateNode]) {
        guard let name = components.first else { return }
        let parts = prefix + [name]
        let id = parts.joined(separator: "%%")
        let index = nodes.firstIndex { $0.id == id } ?? nodes.endIndex
        if index == nodes.endIndex { nodes.append(CrateNode(name: name, id: id)) }
        if components.count == 1 { nodes[index].isSmart = isSmart }
        insert(components.dropFirst(), prefix: parts, isSmart: isSmart, into: &nodes[index].children)
    }

    private func scopeFilter() -> @Sendable (LocalTrack) -> Bool {
        switch crateSelection {
        case .all: return { _ in true }
        case .serato:
            let paths = seratoLibrary?.knownTracks ?? []
            return { paths.contains($0.path) }
        case .outside:
            let library = seratoLibrary
            return { library?.isOutsideImportedLibrary($0.path) == true }
        case .crate(let id):
            let crates = seratoLibrary?.crates ?? []
            let paths = crates.filter { $0.id == id || $0.id.hasPrefix(id + "%%") }
                .reduce(into: Set<String>()) { $0.formUnion($1.paths) }
            return { paths.contains($0.path.precomposedStringWithCanonicalMapping) }
        }
    }
    @State private var editingTrack: LocalTrack?
    @State private var query = ""
    private struct LibraryRow: Identifiable, Sendable {
        let reference: String
        let indexed: LocalTrack?
        var serato: SeratoLibraryReader.TrackDetails?

        var id: String { reference }
        var filename: String { (reference as NSString).lastPathComponent }
        var title: String {
            if let title = serato?.title, !title.isEmpty { return title }
            return indexed?.title ?? filename
        }
        var artist: String {
            if let serato { return serato.artist }
            return indexed?.artist ?? ""
        }
        var status: String {
            if reference.contains("://") { return "Streaming" }
            return indexed == nil ? "Unindexed" : ""
        }
        var tags: TrackTags {
            if let serato { return TrackTags(genre: serato.genre, year: serato.year) }
            return indexed?.indexedTags ?? TrackTags()
        }
        var genreSort: String { tags.genre }
        var yearSort: Int { Int(tags.year) ?? .max }
        var bpmSort: Double { rawBPM ?? .infinity }
        var durationSort: Double { duration ?? .infinity }
        var rawBPM: Double? { serato?.bpm ?? indexed?.bpm }
        var duration: TimeInterval? { serato?.duration ?? indexed?.duration }
        var bpm: String? {
            serato?.bpm?.formatted(.number.precision(.fractionLength(0...2))) ?? indexed?.bpmDisplay
        }
    }

    @State private var results: [LibraryRow] = []
    @State private var scopedTrackCount = 0
    @State private var trackOrder = LibraryTrackOrder.original
    @State private var visibleLimit = 300
    @State private var selectedReference: String?
    @State private var playingReference: String?
    @State private var playbackError: String?
    @State private var columnOrder: [KeyPathComparator<LibraryRow>] = []
    @State private var hasMore = false
    @State private var isLoading = true

    private struct SearchKey: Equatable {
        let query: String
        let revision: UUID
        let scope: CrateScope
        let crateRevision: UUID
        let order: LibraryTrackOrder
        let columns: [KeyPathComparator<LibraryRow>]
    }

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HSplitView {
            crateSidebar
                .frame(minWidth: 145, idealWidth: 185, maxWidth: 300)
                .disabled(reviewLocked)
            if showingTagReview {
                TagReviewView(
                    scopeTitle: scopeTitle, scopeFilter: scopeFilter(), seratoGenres: seratoLibrary?.genres ?? [],
                    seratoDetails: seratoLibrary?.trackDetails ?? [:],
                    locked: $reviewLocked, onClose: { showingTagReview = false }
                )
                .id(crateSelection)
            } else {
                libraryContent
            }
        }
        .background(theme.bg)
        .task { await loadCrates() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if showingTagReview {
                needsCrateRefresh = true
            } else {
                Task { await loadCrates() }
            }
        }
        .onChange(of: showingTagReview) {
            if !showingTagReview && needsCrateRefresh {
                needsCrateRefresh = false
                Task { await loadCrates() }
            }
        }
        .onChange(of: crateSelection) {
            results = []
            isLoading = true
        }
    }

    private var scopeTitle: String {
        switch crateSelection {
        case .all: "All Music"
        case .serato: "Serato Library"
        case .outside: "Outside linked Serato libraries"
        case .crate(let id): SeratoLibraryReader.displayName(id.components(separatedBy: "%%").last ?? id)
        }
    }

    private var crateSidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Serato crates").font(.headline)
                Spacer()
                Menu {
                    Button("Connect Serato…") { chooseCrateFolders() }
                    Button("Choose other crate folders…") { chooseCrateFolders(useDefaultLibrary: false) }
                    Button("Refresh crates") { Task { await loadCrates() } }
                        .disabled(savedCrateBookmarks.isEmpty || loadingCrates)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Serato crate options")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    scopeButton("All Music", icon: "music.note.list", scope: .all)
                    if seratoLibrary != nil {
                        scopeButton("Serato Library", icon: "music.note", scope: .serato)
                    }
                    if seratoLibrary?.completeVolumeRoots.isEmpty == false {
                        scopeButton("Outside linked libraries", icon: "tray", scope: .outside)
                    }
                    Divider()
                    if loadingCrates { ProgressView().controlSize(.small) }
                    if savedCrateBookmarks.isEmpty {
                        Button("Connect Serato…") { chooseCrateFolders() }
                    }
                    ForEach(crateNodes) { node in
                        CrateBranch(node: node, selection: $crateSelection)
                    }
                    if let crateMessage {
                        Text(crateMessage).font(.caption).foregroundStyle(theme.muted)
                    }
                }
            }
        }
        .padding(12)
        .background(theme.side)
    }

    private struct CrateBranch: View {
        let node: CrateNode
        @Binding var selection: CrateScope

        @State private var expanded = false

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    if node.children.isEmpty {
                        Color.clear.frame(width: 16, height: 1).accessibilityHidden(true)
                    } else {
                        Button {
                            expanded.toggle()
                        } label: {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 16, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(expanded ? "Collapse " + title : "Expand " + title)
                    }
                    ScopeButton(title: title, icon: node.isSmart ? "sparkles" : "tray.full",
                                selected: selection == .crate(node.id)) {
                        selection = .crate(node.id)
                    }
                    .accessibilityHint(node.isSmart ? "Smart crate" : "")
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(node.children) { child in
                            CrateBranch(node: child, selection: $selection)
                        }
                    }
                    .padding(.leading, 14)
                }
            }
        }

        private var title: String { SeratoLibraryReader.displayName(node.name) }
    }

    private func scopeButton(_ title: String, icon: String, scope: CrateScope) -> some View {
        ScopeButton(title: title, icon: icon, selected: crateSelection == scope) { crateSelection = scope }
    }

    private struct ScopeButton: View {
        @Environment(\.setlistTheme) private var theme
        let title: String
        let icon: String
        let selected: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Label(title, systemImage: icon)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .foregroundStyle(selected ? theme.selectedText : theme.text)
                    .background(selected ? theme.sel : Color.clear, in: RoundedRectangle(cornerRadius: theme.smallRadius))
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func chooseCrateFolders(useDefaultLibrary: Bool = true) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = !useDefaultLibrary
        panel.prompt = "Connect"
        if let homePath = getpwuid(getuid())?.pointee.pw_dir {
            let home = URL(fileURLWithPath: String(cString: homePath), isDirectory: true)
            let folder = useDefaultLibrary ? "Library/Application Support/Serato/Library" : "Music"
            panel.directoryURL = home.appendingPathComponent(folder, isDirectory: true)
        }
        panel.message = useDefaultLibrary
            ? "Click Connect to show your Serato crates in Setlist."
            : "Choose a Serato Library or _Serato_ folder."
        guard panel.runModal() == .OK else { return }
        do {
            guard panel.urls.allSatisfy({ ["_Serato_", "Library"].contains($0.lastPathComponent) }) else {
                throw SeratoLibraryReader.ReadError.wrongFolder
            }
            let bookmarks = try panel.urls.map {
                try $0.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
            }
            savedCrateBookmarks = try JSONEncoder().encode(bookmarks)
            Task { await loadCrates() }
        } catch {
            crateMessage = error.localizedDescription
        }
    }

    private func loadCrates() async {
        guard !savedCrateBookmarks.isEmpty, !loadingCrates else { return }
        loadingCrates = true
        defer { loadingCrates = false }
        do {
            let bookmarks = try JSONDecoder().decode([Data].self, from: savedCrateBookmarks)
            let folders = try bookmarks.map { bookmark in
                var stale = false
                let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale)
                guard !stale else { throw SeratoLibraryReader.ReadError.wrongFolder }
                return url
            }
            seratoLibrary = try await Task.detached(priority: .userInitiated) {
                try SeratoLibraryReader.read(folders)
            }.value
            if let result = seratoLibrary, result.skipped > 0 {
                crateMessage = "\(result.skipped) Serato files couldn’t be read."
            } else {
                crateMessage = nil
            }
            if case .crate(let id) = crateSelection, seratoLibrary?.crates.contains(where: { $0.id == id }) != true {
                crateSelection = .all
            }
            crateRevision = UUID()
        } catch {
            crateMessage = error.localizedDescription
        }
    }

    private var libraryContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(crateSelection == .all ? "Music Library" : scopeTitle).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(trackCountText)
                        .foregroundStyle(theme.muted)
                }
                Spacer()
                Button("Tag Review", systemImage: "tag") {
                    playback?.stop()
                    showingTagReview = true
                }
                .buttonStyle(SetlistButtonStyle(prominent: false))
                .disabled(locations.locations.isEmpty || trackIndex.tracks.isEmpty)
                Button("Refresh library", systemImage: "arrow.clockwise", action: onRefresh)
                    .buttonStyle(SetlistButtonStyle(prominent: false))
                    .disabled(locations.locations.isEmpty)
            }
            HStack {
            TextField("Search Music Library", text: $query,
                      prompt: Text("Search by title, artist, or filename").foregroundStyle(theme.muted))
                .textFieldStyle(.roundedBorder)
                .disabled(locations.locations.isEmpty && !browsingCrate)
            Picker("Sort by", selection: $trackOrder) {
                ForEach(LibraryTrackOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
            }

            if locations.locations.isEmpty && !browsingCrate {
                ContentUnavailableView {
                    Label("No approved music folders", systemImage: "externaldrive")
                } actions: {
                    Button("Open Music Locations", action: onMusicLocations).buttonStyle(SetlistButtonStyle())
                }
            } else if isLoading {
                ProgressView("Loading tracks…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if trackIndex.tracks.isEmpty && !browsingCrate {
                ContentUnavailableView("Your library isn’t indexed", systemImage: "music.note.list",
                                       description: Text("Refresh the library to index your approved folders."))
            } else if results.isEmpty && searchText.isEmpty {
                ContentUnavailableView("No tracks in this view", systemImage: "tray")
            } else if results.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                if hasMore {
                    Text(searchText.isEmpty
                         ? "Showing the first \(results.count) tracks. Search to find a specific track."
                         : "Showing the first \(results.count) matches. Refine your search for more specific results.")
                        .font(.caption).foregroundStyle(theme.muted)
                }
                if !browsingCrate && results.count > visibleLimit {
                    Button("Show more tracks (\(visibleLimit.formatted()) of \(results.count.formatted()))") {
                        visibleLimit += 300
                    }
                }
                Table(browsingCrate ? results : Array(results.prefix(visibleLimit)), selection: $selectedReference, sortOrder: $columnOrder) {
                    TableColumn("Preview") { row in
                        Group {
                            if let track = row.indexed {
                                let playing = playingReference == track.path
                                Button {
                                    selectedReference = row.id
                                    playback?.toggle(track: track, locations: locations.locations)
                                } label: {
                                    PlayPauseIcon(isPlaying: playing, size: 12).foregroundStyle(row.id == selectedReference ? theme.selectedText : theme.accent)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(playing ? "Pause \(track.title)" : "Play \(track.title)")
                            } else {
                                Color.clear.frame(width: 12, height: 12)
                            }
                        }
                        .background {
                            LibrarySelectionBackground(color: selectedReference == row.id ? NSColor(theme.sel) : nil)
                        }
                    }
                    .width(58)
                    TableColumn("Title", value: \.title) { row in
                        Text(row.title).foregroundStyle(rowTextColor(row)).help(row.reference)
                    }
                    TableColumn("Artist", value: \.artist) { row in
                        Text(row.artist.isEmpty ? "—" : row.artist).foregroundStyle(rowTextColor(row))
                    }
                    TableColumn("BPM", value: \.bpmSort) { row in
                        Text(row.bpm ?? "—").monospacedDigit()
                            .foregroundStyle(rowTextColor(row))
                    }
                    .width(55)
                    TableColumn("Genre", value: \.genreSort) { row in
                        Text(row.serato?.genre ?? row.indexed?.indexedTags?.genre ?? "")
                            .foregroundStyle(rowTextColor(row))
                    }
                    TableColumn("Year", value: \.yearSort) { row in
                        Text(row.serato?.year ?? row.indexed?.indexedTags?.year ?? "")
                            .foregroundStyle(rowTextColor(row))
                    }
                    .width(45)
                    TableColumn("Tags") { row in
                        if let track = row.indexed, TrackTagEditor.supports(track.fileType) {
                            Button {
                                playback?.stop()
                                editingTrack = track
                            } label: {
                                Text("Edit tags").foregroundStyle(rowTextColor(row))
                            }
                            .buttonStyle(.link)
                        } else if !row.status.isEmpty {
                            Text(row.status).foregroundStyle(row.id == selectedReference ? theme.selectedDetail : theme.muted)
                        }
                    }
                    .width(72)
                    TableColumn("Duration", value: \.durationSort) { track in
                        Text(track.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "—")
                            .monospacedDigit()
                            .foregroundStyle(rowTextColor(track))
                    }
                    .width(72)
                }
                .onKeyPress(.leftArrow, phases: .down) { press in
                    guard press.modifiers == .shift, let playback, let selectedReference,
                          let position = results.firstIndex(where: { $0.id == selectedReference }),
                          browsingCrate || position < visibleLimit,
                          let track = results[position].indexed else { return .ignored }
                    playback.toggle(track: track, locations: locations.locations)
                    return .handled
                }
                .scrollContentBackground(.hidden)
                .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cardRadius))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bg)
        .sheet(item: $editingTrack) { TrackTagEditorView(track: $0) }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar() }
        .task(id: SearchKey(query: searchText, revision: trackIndex.revision, scope: crateSelection, crateRevision: crateRevision, order: trackOrder, columns: columnOrder)) { await findTracks() }
        .onChange(of: trackOrder) { columnOrder = [] }
        .onReceive(playingUpdates) { playingReference = $0 }
        .onReceive(playback?.$errorMessage.removeDuplicates().eraseToAnyPublisher()
            ?? Empty<String?, Never>().eraseToAnyPublisher()) { playbackError = $0 }
        .onDisappear { playback?.stop(); playback?.dismissError() }
        .alert("Setlist couldn’t play this track", isPresented: Binding(
            get: { playbackError != nil },
            set: { if !$0 { playback?.dismissError() } }
        )) {
            Button("OK", role: .cancel) { playback?.dismissError() }
        } message: {
            Text(playbackError ?? "")
        }
    }

    private func rowTextColor(_ row: LibraryRow) -> Color {
        row.id == selectedReference ? theme.selectedTitle : theme.text
    }

    private var playingUpdates: AnyPublisher<String?, Never> {
        guard let playback else { return Empty().eraseToAnyPublisher() }
        return playback.$isPlaying.combineLatest(playback.$currentTrack)
            .map { playing, track in playing ? track?.path : nil }
            .removeDuplicates().eraseToAnyPublisher()
    }

    private var browsingCrate: Bool {
        switch crateSelection {
        case .crate, .serato: true
        case .all, .outside: false
        }
    }

    private var trackCountText: String {
        let count = crateSelection == .all ? trackIndex.tracks.count : scopedTrackCount
        return browsingCrate ? "\(count.formatted()) tracks" : "\(count.formatted()) indexed tracks"
    }

    private func findTracks() async {
        isLoading = true
        let query = searchText
        let order = trackOrder
        let columns = columnOrder
        visibleLimit = 300
        let limit = 200
        let scope = crateSelection
        let includes = scopeFilter()
        await trackIndex.loadSavedIndex()
        do {
            try Task.checkCancellation()
            let library = seratoLibrary
            let byPath = trackIndex.tracksByPath
            let indexed = trackIndex.tracks
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
            let catalog = scope == .all && !query.isEmpty && columns.isEmpty ? await trackIndex.matchingCatalog() : nil
            let worker = Task.detached(priority: .userInitiated) {
                var rows: [LibraryRow]
                let total: Int
                switch scope {
                case .crate(let id):
                    let references = library?.references(for: id) ?? []
                    rows = references.map { LibraryRow(reference: $0, indexed: byPath[$0], serato: library?.trackDetails[$0]) }
                    total = rows.count
                case .serato:
                    let references = library?.libraryReferences ?? []
                    rows = references.map { LibraryRow(reference: $0, indexed: byPath[$0], serato: library?.trackDetails[$0]) }
                    total = rows.count
                case .all, .outside:
                    let tracks = scope == .all ? indexed : indexed.filter(includes)
                    total = tracks.count
                    if !query.isEmpty && order == .original && columns.isEmpty {
                        let match = try (catalog ?? MatchCatalog(tracks: tracks)).search(query, limit: limit)
                        let found = match.results.map { LibraryRow(reference: $0.track.path, indexed: $0.track) }
                        return (found, total, match.hasMore)
                    }
                    let listing = order == .original && columns.isEmpty && query.isEmpty ? Array(tracks.prefix(limit)) : tracks
                    rows = listing.map { LibraryRow(reference: $0.path, indexed: $0) }
                }
                try Task.checkCancellation()
                if !query.isEmpty {
                    rows = rows.filter { row in
                        [row.title, row.artist, row.filename].contains { $0.localizedStandardContains(query) }
                    }
                }
                if !columns.isEmpty {
                    rows.sort(using: columns)
                } else if order != .original {
                    rows.sort { left, right in
                        order.precedes(left.tags, right.tags, leftBPM: left.rawBPM, rightBPM: right.rawBPM,
                                       leftLength: left.duration, rightLength: right.duration)
                    }
                }
                return (rows, total, scope == .all && order == .original && columns.isEmpty && query.isEmpty && total > limit)
            }
            let found = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            (results, scopedTrackCount, hasMore) = found
            isLoading = false
        } catch {
            // A later query or navigation replaced this search.
        }
    }
}


/// Styles the native row so mouse and keyboard selection stay managed by Table.
private struct LibrarySelectionBackground: NSViewRepresentable {
    let color: NSColor?

    func makeNSView(context: Context) -> RowAnchor { RowAnchor() }

    func updateNSView(_ view: RowAnchor, context: Context) {
        view.color = color
        view.updateRow()
    }

    final class RowAnchor: NSView {
        var color: NSColor?
        private weak var row: NSTableRowView?
        private var originalBackground: NSColor?
        private var originalHighlightStyle: NSTableView.SelectionHighlightStyle?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateRow()
        }

        func updateRow() {
            var ancestor = superview
            while let view = ancestor, !(view is NSTableRowView) {
                ancestor = view.superview
            }
            let enclosingRow = window == nil ? nil : ancestor as? NSTableRowView
            if row !== enclosingRow || color == nil {
                if let row, let originalBackground, let originalHighlightStyle {
                    row.backgroundColor = originalBackground
                    row.selectionHighlightStyle = originalHighlightStyle
                    row.needsDisplay = true
                }
                originalBackground = nil
                originalHighlightStyle = nil
                row = nil
            }
            guard let enclosingRow, let color else { return }
            if row == nil {
                row = enclosingRow
                originalBackground = enclosingRow.backgroundColor
                originalHighlightStyle = enclosingRow.selectionHighlightStyle
            }
            enclosingRow.selectionHighlightStyle = .none
            enclosingRow.backgroundColor = color
            enclosingRow.needsDisplay = true
        }
    }
}
