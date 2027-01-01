import AppKit
import Combine
import SwiftUI

struct TagReviewView: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var index: TrackIndexStore
    @EnvironmentObject private var locations: MusicLocationStore

    @Environment(\.libraryPlayback) private var playback
    @State private var playingPath: String?
    @State private var previewError: String?
    @AppStorage("tagReviewWriteBookmarks") private var writeBookmarks = Data()
    @AppStorage("tagReviewIdentifyByAudio") private var identifyByAudio = true

    let scopeTitle: String
    let scopeFilter: @Sendable (LocalTrack) -> Bool
    let seratoGenres: Set<String>
    let seratoDetails: [String: SeratoLibraryReader.TrackDetails]
    @Binding var locked: Bool
    let onClose: () -> Void

    private enum Filter: String, CaseIterable {
        case missing = "Missing tags", genre = "Missing genre", year = "Missing year", all = "All editable tracks", ready = "Suggestions ready"

        func includes(_ tags: TrackTags) -> Bool {
            switch self {
            case .missing: tags.genre.isEmpty || tags.year.isEmpty
            case .genre: tags.genre.isEmpty
            case .year: tags.year.isEmpty
            case .all, .ready: true
            }
        }
    }

    private enum FieldChoice: String, CaseIterable {
        case batch = "Follow batch", keep = "Keep", change = "Change", clear = "Clear"
    }

    private struct Row: Identifiable, Sendable {
        let track: LocalTrack
        let snapshot: TrackTagEditor.Snapshot?
        var readIssue: String? = nil
        var serato = TrackTags()
        var fallbackFileTags: TrackTags? = nil
        var fileTags: TrackTags { snapshot?.tags ?? fallbackFileTags ?? track.indexedTags ?? TrackTags() }
        var current: TrackTags { fileTags.applying(serato, replacingExisting: false) }
        var suggestion: TrackTagSuggestions.Suggestion?
        var lookupStatus = ""
        var genreChoice = FieldChoice.batch
        var yearChoice = FieldChoice.batch
        var customGenre = ""
        var customYear = ""
        var include = true
        var title: String { track.title }
        var artist: String { track.artist }
        var genreSort: String { current.genre }
        var yearSort: Int { Int(current.year) ?? .max }
        var bpmSort: Double { track.bpm ?? .infinity }
        var lengthSort: Double { track.duration ?? .infinity }
        var id: UUID { track.id }
    }

    private struct Change: Sendable {
        let row: Row
        let snapshot: TrackTagEditor.Snapshot
        let tags: TrackTags
    }

    @State private var filter = Filter.missing
    @State private var trackOrder = LibraryTrackOrder.original
    @State private var browseColumns: [KeyPathComparator<LocalTrack>] = []
    @State private var reviewColumns: [KeyPathComparator<Row>] = []
    @State private var batchOrder: [UUID: Int] = [:]
    @State private var query = ""
    @State private var selection = Set<UUID>()
    @State private var page = 0
    @State private var catalog: [LocalTrack] = []
    @State private var genres: [String] = []
    @State private var unknownCount = 0
    @State private var rows: [Row] = []
    @State private var reviewing = false
    @State private var busy = false
    @State private var saved = false
    @State private var replaceExisting = false
    @State private var useGenres = true
    @State private var useYears = true
    @State private var genre = ""
    @State private var choosingBatchGenre = false
    @State private var choosingTrackGenre = false
    @State private var sourceGenre = ""
    @State private var inspecting: UUID?
    @State private var counts = [Filter: Int]()
    @State private var prepTask: Task<([Row], [String]), Never>?
    @State private var year = ""
    @State private var status = ""
    @State private var issues: [String] = []
    @State private var showIssues = false
    @State private var lookupTask: Task<Void, Never>?
    @State private var lookups: [UUID: TrackTagSuggestions.Suggestion] = [:]

    private let pageSize = 25
    private var matches: [LocalTrack] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = catalog.filter { track in
            guard (filter == .all || indexedCurrent(track).map(filter.includes) == true),
                  filter != .ready || lookups[track.id] != nil else { return false }
            return search.isEmpty || track.title.localizedStandardContains(search)
                || track.artist.localizedStandardContains(search)
                || indexedCurrent(track)?.genre.localizedStandardContains(search) == true
        }
        if !browseColumns.isEmpty { return filtered.sorted(using: browseColumns) }
        guard trackOrder != .original else { return filtered }
        return filtered.sorted { left, right in
            trackOrder.precedes(indexedCurrent(left) ?? TrackTags(), indexedCurrent(right) ?? TrackTags(),
                                leftBPM: left.bpm, rightBPM: right.bpm, leftLength: left.duration, rightLength: right.duration)
        }

    }

    private var valid: Bool {
        TrackTags(genre: useGenres ? genre : "", year: useYears ? year : "").cleaned.valid
            && !rows.contains { row in
                guard row.include, row.snapshot != nil else { return false }
                return (row.genreChoice == .change && row.customGenre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    || (row.yearChoice == .change && row.customYear.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    || !proposal(for: row).valid
            }
    }

    private var previewUpdates: AnyPublisher<String?, Never> {
        guard let playback else { return Empty().eraseToAnyPublisher() }
        return playback.$isPlaying.combineLatest(playback.$currentTrack)
            .map { playing, track in playing ? track?.path : nil }
            .removeDuplicates().eraseToAnyPublisher()
    }

    private func previewButton(_ track: LocalTrack, select: @escaping () -> Void) -> some View {
        let playing = playingPath == track.path
        return Button {
            select()
            _ = togglePreview(track)
        } label: {
            PlayPauseIcon(isPlaying: playing, size: 12).foregroundStyle(theme.accent)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(playing ? "Pause \(track.title)" : "Play \(track.title)")
    }

    private func togglePreview(_ track: LocalTrack) -> KeyPress.Result {
        guard let playback else { return .ignored }
        playback.toggle(track: track, locations: locations.locations)
        return .handled
    }

    private func indexedCurrent(_ track: LocalTrack) -> TrackTags? {
        Self.currentTags(track.indexedTags, serato: seratoDetails[track.path])
    }

    private nonisolated static func currentTags(_ file: TrackTags?, serato: SeratoLibraryReader.TrackDetails?) -> TrackTags? {
        guard let serato else { return file }
        return (file ?? TrackTags()).applying(TrackTags(genre: serato.genre, year: serato.year), replacingExisting: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Tag Review").font(.largeTitle.bold())
                    Label(scopeTitle, systemImage: "tray.full").foregroundStyle(theme.muted)
                }
                Spacer()
                Button("Browse music", systemImage: "music.note.list", action: onClose).disabled(busy || reviewing)
            }

            if reviewing {
                reviewControls
                reviewTable
                HStack {
                    Button("Back to tracks") { reviewing = false; saved = false; status = ""; issues = [] }
                    Spacer()
                    let changes = rows.compactMap { row -> Change? in
                        let tags = proposal(for: row)
                        guard let snapshot = row.snapshot, row.include, tags != snapshot.tags, tags.valid else { return nil }
                        return Change(row: row, snapshot: snapshot, tags: tags)
                    }
                    if !valid { Text("Enter a four-digit year and a valid genre.").foregroundStyle(theme.error) }
                    Text("\(rows.filter(\.include).count.formatted()) included").foregroundStyle(theme.muted)
                    Button("Apply to \(changes.count) tracks…") { authorizeAndApply(changes) }
                        .buttonStyle(SetlistButtonStyle())
                        .disabled(changes.isEmpty || !valid || saved)
                }
                .disabled(busy)
            } else {
                chooseTracks
            }

            if busy || !status.isEmpty || !issues.isEmpty {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(status).foregroundStyle(theme.muted)
                    Spacer()
                    if let prepTask { Button("Stop reading") { prepTask.cancel() } }
                    if let lookupTask, busy { Button("Stop lookup") { lookupTask.cancel() } }
                    if !issues.isEmpty {
                        Button("View issues (\(issues.count))") { showIssues.toggle() }
                            .popover(isPresented: $showIssues) {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(issues.indices, id: \.self) { Text(issues[$0]).textSelection(.enabled) }
                                    }.padding()
                                }.frame(width: 420, height: 230)
                            }
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bg)
        .onChange(of: trackOrder) {
            browseColumns = []
            reviewColumns = []
            if reviewing && !busy { sortReview() }
        }
        .onChange(of: browseColumns) { page = 0 }
        .onChange(of: reviewColumns) { if !busy { sortReview() } }
        .onChange(of: reviewing || busy) { _, value in locked = value }
        .task(id: index.revision) {
            let tracks = index.tracks
            let scopeFilter = scopeFilter
            let seratoGenres = seratoGenres
            let seratoDetails = seratoDetails
            let summary = await Task.detached(priority: .userInitiated) {
                let editable = tracks.filter { scopeFilter($0) && TrackTagEditor.supports($0.fileType) }
                let genres = Set(seratoGenres.union(tracks.compactMap { $0.indexedTags?.genre })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.contains(where: \.isLetter) && !$0.hasPrefix("ID3v1 genre (") && TrackTags(genre: $0).valid })
                var counts: [Filter: Int] = [:]
                for track in editable {
                    guard let tags = Self.currentTags(track.indexedTags, serato: seratoDetails[track.path]) else { continue }
                    for filter in [Filter.genre, .year, .missing] where filter.includes(tags) {
                        counts[filter, default: 0] += 1
                    }
                }
                return (editable, genres.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                        editable.count(where: { Self.currentTags($0.indexedTags, serato: seratoDetails[$0.path]) == nil }), counts)
            }.value
            guard !Task.isCancelled else { return }
            (catalog, genres, unknownCount, counts) = summary
            selection.formIntersection(Set(catalog.map(\.id)))
            page = 0
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { PlaybackBar() }
        .onReceive(previewUpdates) { playingPath = $0 }
        .onReceive(playback?.$errorMessage.removeDuplicates().eraseToAnyPublisher()
            ?? Empty<String?, Never>().eraseToAnyPublisher()) { previewError = $0 }
        .alert("Setlist couldn’t play this track", isPresented: Binding(
            get: { previewError != nil },
            set: { if !$0 { playback?.dismissError() } }
        )) {
            Button("OK", role: .cancel) { playback?.dismissError() }
        } message: {
            Text(previewError ?? "")
        }
        .onDisappear {
            playback?.stop()
            playback?.dismissError()
            prepTask?.cancel()
            lookupTask?.cancel()
            locked = false
        }
    }

    private var chooseTracks: some View {
        let matches = matches
        let visible = Array(matches.dropFirst(page * pageSize).prefix(pageSize))
        let visibleIDs = Set(visible.map(\.id))
        let pageSelection = Binding(
            get: { selection.intersection(visibleIDs) },
            set: { selection = selection.subtracting(visibleIDs).union($0) }
        )
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                stat(.genre, icon: "tag", count: counts[.genre, default: 0])
                stat(.year, icon: "calendar", count: counts[.year, default: 0])
                stat(.ready, icon: "sparkles", count: lookups.count)
            }
            HStack {
                orderPicker
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
                }.fixedSize()
                TextField("Search artist, title, or genre", text: $query).textFieldStyle(.roundedBorder)
            }
            if unknownCount > 0 {
                Text("Refresh Music Library to read Genre and Year for \(unknownCount.formatted()) tracks.")
                    .foregroundStyle(theme.muted)
            }
            Table(visible, selection: pageSelection, sortOrder: $browseColumns) {
                TableColumn("Preview") { track in
                    previewButton(track) { selection.insert(track.id) }
                }.width(54)
                TableColumn("Track", value: \.title)
                TableColumn("Artist", value: \.artist)
                TableColumn("Genre", value: \.reviewGenreSort) { Text(display(indexedCurrent($0)?.genre ?? "")) }
                TableColumn("Year", value: \.reviewYearSort) { Text(display(indexedCurrent($0)?.year ?? "")) }.width(65)
                TableColumn("BPM", value: \.reviewBPMSort) { Text($0.bpmDisplay ?? "—") }.width(52)
                TableColumn("Length", value: \.reviewLengthSort) { Text(durationText($0.duration)) }.width(55)
            }
            .onKeyPress(.leftArrow, phases: .down) { press in
                guard press.modifiers == .shift, selection.count == 1,
                      let track = visible.first(where: { selection.contains($0.id) }) else { return .ignored }
                return togglePreview(track)
            }
            HStack {
                Menu("Select") {
                    Button("Select this page") { selection.formUnion(visibleIDs) }.disabled(visible.isEmpty)
                    Button("Select all filtered tracks") { selection = Set(matches.map(\.id)) }.disabled(matches.isEmpty)
                    Button("Clear selection") { selection.removeAll() }.disabled(selection.isEmpty)
                }.fixedSize()
                Text("\(selection.count) selected · \(matches.count.formatted()) tracks")
                    .foregroundStyle(theme.muted)
                Spacer()
                Button("Previous") { page -= 1 }.disabled(page == 0)
                Button("Next") { page += 1 }.disabled((page + 1) * pageSize >= matches.count)
                Button("Review selected") { prepare(matches.filter { selection.contains($0.id) }) }
                    .buttonStyle(SetlistButtonStyle())
                    .disabled(selection.isEmpty)
            }
        }
        .onChange(of: filter) { page = 0; selection.removeAll() }
        .onChange(of: query) { page = 0; selection.removeAll() }
        .onChange(of: trackOrder) { page = 0 }

        .disabled(busy)
    }

    private func stat(_ target: Filter, icon: String, count: Int) -> some View {
        Button {
            filter = target
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label(target.rawValue, systemImage: icon).font(.caption)
                Text(count.formatted()).font(.title2.bold().monospacedDigit())
            }
            .foregroundStyle(filter == target ? theme.selectedText : theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(filter == target ? theme.sel : theme.card, in: RoundedRectangle(cornerRadius: theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: theme.cardRadius).strokeBorder(theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(filter == target ? .isSelected : [])
    }

    private var orderPicker: some View {
        Picker("Sort by", selection: $trackOrder) {
            ForEach(LibraryTrackOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.fixedSize()
    }

    private func sortReview() {
        if !reviewColumns.isEmpty {
            rows.sort(using: reviewColumns)
        } else if trackOrder == .original {
            rows.sort { batchOrder[$0.id, default: 0] < batchOrder[$1.id, default: 0] }
        } else {
            rows.sort { left, right in
                trackOrder.precedes(left.current, right.current, leftBPM: left.track.bpm,
                                    rightBPM: right.track.bpm, leftLength: left.track.duration, rightLength: right.track.duration)
            }
        }
    }

    private func durationText(_ duration: TimeInterval?) -> String {
        duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "—"
    }

    private var reviewControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                orderPicker
                Toggle("Genre", isOn: $useGenres)
                Toggle("Year", isOn: $useYears)
                Toggle("Correct existing tags", isOn: $replaceExisting)
                Spacer()
                Button("Find suggestions", systemImage: "sparkle.magnifyingglass", action: findSuggestions)
                    .disabled(rows.isEmpty)
            }
            HStack {
                TextField("Batch genre", text: $genre).disabled(!useGenres)
                Button("Choose genre…") { choosingBatchGenre = true }
                    .disabled(!useGenres)
                    .popover(isPresented: $choosingBatchGenre) {
                        GenreChooser(library: genres, suggested: []) { genre = $0 }
                    }
                TextField("Batch year", text: $year).frame(width: 100).disabled(!useYears)
            }.textFieldStyle(.roundedBorder)
            if replaceExisting && useGenres {
                TextField("Only replace this exact genre (optional)", text: $sourceGenre)
                    .textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 14) {
                Toggle("Try Shazam when catalogs don’t match", isOn: $identifyByAudio)
                    .help("Setlist uses a short fingerprint from the local track to identify it with Shazam.")
                Text(replaceExisting ? "Review proposed replacements alongside your current tags."
                     : "Fills missing tags. Turn on Correct existing tags to review replacements.")
                    .font(.caption).foregroundStyle(theme.muted)
            }
        }
        .disabled(busy || saved)
    }

    @ViewBuilder private var reviewTable: some View {
        Table(rows, selection: $inspecting, sortOrder: $reviewColumns) {
            TableColumn("Apply") { row in
                Toggle("Include \(row.track.title)", isOn: Binding(
                    get: { row.include },
                    set: { include in
                        if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index].include = include }
                    }
                ))
                    .labelsHidden().disabled(busy || saved || row.snapshot == nil)
            }.width(45)
            TableColumn("Track", value: \.title) { row in
                HStack(spacing: 8) {
                    previewButton(row.track) { inspecting = row.id }
                    Text(row.track.title).lineLimit(1)
                }.help(row.track.path)
            }
            TableColumn("Artist", value: \.artist) { row in Text(row.artist) }
            TableColumn("Current Genre", value: \.genreSort) { row in currentCell(file: row.fileTags.genre, serato: row.serato.genre) }
            TableColumn("Proposed Genre") { row in
                let tags = proposal(for: row)
                if useGenres, row.genreChoice == .batch, genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   (replaceExisting || row.current.genre.isEmpty),
                   TrackTagSuggestions.usableGenres(row.suggestion?.genres ?? []).count > 1 {
                    Text("Choose genre…").foregroundStyle(theme.accent)
                } else {
                    proposedCell(tags.genre, file: row.fileTags.genre, current: row.current.genre)
                }
            }
            TableColumn("Current Year", value: \.yearSort) { row in currentCell(file: row.fileTags.year, serato: row.serato.year) }.width(85)
            TableColumn("Proposed Year") { row in
                let tags = proposal(for: row)
                proposedCell(tags.year, file: row.fileTags.year, current: row.current.year)
            }.width(90)
            TableColumn("BPM", value: \.bpmSort) { row in Text(row.track.bpmDisplay ?? "—") }.width(52)
            TableColumn("Length", value: \.lengthSort) { row in Text(durationText(row.track.duration)) }.width(55)
            TableColumn("Lookup") { row in
                Text(row.readIssue != nil ? "Read-only" : row.suggestion?.source ?? row.lookupStatus)
                    .foregroundStyle(theme.muted)
            }.width(min: 100, ideal: 130)
        }
        .onKeyPress(.leftArrow, phases: .down) { press in
            guard press.modifiers == .shift,
                  let track = rows.first(where: { $0.id == inspecting })?.track else { return .ignored }
            return togglePreview(track)
        }
        if let inspecting, let position = rows.firstIndex(where: { $0.id == inspecting }) {
            trackInspector($rows[position])
        }
    }

    private func trackInspector(_ row: Binding<Row>) -> some View {
        let value = row.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(value.track.title).font(.headline)
                    Text(value.track.artist).font(.caption).foregroundStyle(theme.muted)
                }
                Spacer()
                if let suggestion = value.suggestion {
                    if let url = suggestion.url {
                        Link(suggestion.source, destination: url)
                    } else {
                        Text(suggestion.source).foregroundStyle(theme.muted)
                    }
                    if let genreSource = suggestion.genreSource {
                        if let genreURL = suggestion.genreURL {
                            Link("Genre from \(genreSource)", destination: genreURL)
                        } else {
                            Text("Genre from \(genreSource)").foregroundStyle(theme.muted)
                        }
                    }
                    if suggestion.source == "Shazam" {
                        Text("Matched \(suggestion.artist) — \(suggestion.title)")
                            .lineLimit(1).foregroundStyle(theme.muted)
                        if !value.lookupStatus.isEmpty {
                            Text(value.lookupStatus).foregroundStyle(theme.muted)
                        }
                    } else if let year = suggestion.year {
                        Text(suggestion.yearSource.map { "\(year) from \($0)" } ?? year)
                            .monospacedDigit().foregroundStyle(theme.muted)
                    }
                    if suggestion.source != "Shazam", value.lookupStatus.hasPrefix("Shazam") {
                        Text(value.lookupStatus).lineLimit(1).foregroundStyle(theme.muted)
                    }
                } else if !value.lookupStatus.isEmpty {
                    Text(value.lookupStatus).foregroundStyle(theme.muted)
                }
            }
            if let issue = value.readIssue {
                Text(value.fallbackFileTags == nil ? issue + " Showing last indexed tags where available." : issue)
                    .font(.caption).foregroundStyle(theme.muted)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        fieldPicker("Genre", selection: row.genreChoice, canClear: !value.fileTags.genre.isEmpty)
                        if value.genreChoice == .batch,
                           TrackTagSuggestions.usableGenres(value.suggestion?.genres ?? []).count > 1 {
                            Button("Choose suggested genre…") {
                                row.genreChoice.wrappedValue = .change
                                choosingTrackGenre = true
                            }
                        }
                        if value.genreChoice == .change {
                            Button(value.customGenre.isEmpty ? "Choose genre…" : value.customGenre) { choosingTrackGenre = true }
                                .popover(isPresented: $choosingTrackGenre) {
                                    GenreChooser(library: genres, suggested: TrackTagSuggestions.usableGenres(value.suggestion?.genres ?? [])) {
                                        row.customGenre.wrappedValue = $0
                                    }
                                }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        fieldPicker("Year", selection: row.yearChoice, canClear: !value.fileTags.year.isEmpty)
                        if value.yearChoice == .change {
                            HStack {
                                TextField("Year", text: row.customYear)
                                    .textFieldStyle(.roundedBorder).frame(width: 75)
                                if let year = value.suggestion?.year {
                                    Button("Use \(year)") { row.customYear.wrappedValue = year }
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .disabled(busy || saved)
            }
        }
        .padding(10)
        .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cardRadius))
    }

    private func display(_ value: String) -> String { value.isEmpty ? "—" : value }

    private func currentCell(file: String, serato: String) -> some View {
        let fromSerato = file.isEmpty && !serato.isEmpty
        return Text(fromSerato ? "\(serato) · Serato" : display(file))
            .help(fromSerato ? "Value from Serato. This field is blank in the audio file." : "Current file tag")
    }

    private func proposedCell(_ value: String, file: String, current: String) -> some View {
        let changed = value != file
        return Text(changed ? (value.isEmpty ? "Clear" : value) : display(current))
            .foregroundStyle(changed ? theme.accent : theme.muted)
    }

    private func fieldPicker(_ title: String, selection: Binding<FieldChoice>, canClear: Bool) -> some View {
        Picker(title, selection: selection) {
            ForEach(FieldChoice.allCases, id: \.self) { choice in
                Text(choice.rawValue).tag(choice).disabled(choice == .clear && !canClear)
            }
        }
        .fixedSize()
    }

    private func fieldValue(_ choice: FieldChoice, custom: String, candidate: String, stored: String, current: String) -> String {
        switch choice {
        case .keep: stored
        case .clear: ""
        case .change: custom.trimmingCharacters(in: .whitespacesAndNewlines)
        case .batch:
            !candidate.isEmpty && (replaceExisting || current.isEmpty) && candidate != current ? candidate : stored
        }
    }

    private func proposal(for row: Row) -> TrackTags {
        guard row.snapshot != nil else { return row.fileTags }
        let batch = TrackTags(genre: genre, year: year).cleaned
        let suggestedGenres = TrackTagSuggestions.usableGenres(row.suggestion?.genres ?? [])
        let suggestedGenre = suggestedGenres.count == 1 ? suggestedGenres[0] : ""
        let nextGenre = batch.genre.isEmpty ? suggestedGenre : batch.genre
        let nextYear = batch.year.isEmpty ? row.suggestion?.year ?? "" : batch.year
        let genreEnabled = useGenres && (sourceGenre.isEmpty || !replaceExisting || row.current.genre == sourceGenre)
        return TrackTags(
            genre: fieldValue(row.genreChoice, custom: row.customGenre, candidate: genreEnabled ? nextGenre : "",
                              stored: row.fileTags.genre, current: row.current.genre),
            year: fieldValue(row.yearChoice, custom: row.customYear, candidate: useYears ? nextYear : "",
                             stored: row.fileTags.year, current: row.current.year)
        )
    }

    private func prepare(_ tracks: [LocalTrack]) {
        let approved = locations.locations
        let seratoDetails = seratoDetails
        busy = true
        status = "Reading current file tags…"
        let worker = Task.detached(priority: .userInitiated) {
                var prepared: [Row] = []
                var issues: [String] = []
                for track in tracks {
                    guard !Task.isCancelled else { break }
                    let details = seratoDetails[track.path]
                    let serato = TrackTags(genre: details?.genre ?? "", year: details?.year ?? "")
                    do {
                        let snapshot = try LibraryScanner.inspectEditableTags(track, locations: approved)
                        prepared.append(Row(track: track, snapshot: snapshot, serato: serato))
                    } catch {
                        let file = URL(fileURLWithPath: track.path)
                        let fallback = try? await LibraryScanner.readDownloadedTrack(file, locations: approved)
                        prepared.append(Row(track: track, snapshot: nil, readIssue: error.localizedDescription,
                                            serato: serato, fallbackFileTags: fallback?.indexedTags, include: false))
                        issues.append("\(track.title) — \(error.localizedDescription)")
                    }
                }
                return (prepared, issues)
        }
        prepTask = worker
        Task {
            let result = await worker.value
            prepTask = nil
            busy = false
            guard !worker.isCancelled else { status = "Reading stopped."; return }
            (rows, issues) = result
            batchOrder = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.element.id, $0.offset) })
            sortReview()
            inspecting = rows.first?.id
            for position in rows.indices { rows[position].suggestion = lookups[rows[position].id] }
            replaceExisting = false
            useGenres = true
            useYears = true
            genre = ""
            sourceGenre = ""
            year = ""
            reviewing = !rows.isEmpty
            busy = false
            status = rows.isEmpty ? "No selected tracks could be opened for editing." : ""
        }
    }

    private func findSuggestions() {
        busy = true
        let pending = rows.filter(\.include).map(\.track)
        let library = index.tracks
        let approvedLocations = locations.locations
        lookupTask = Task {
            defer { busy = false; status = ""; lookupTask = nil; sortReview() }
            let local = await Task.detached(priority: .utility) {
                TrackTagSuggestions.localSuggestions(for: pending, in: library)
            }.value
            for position in rows.indices {
                guard !Task.isCancelled else { return }
                let row = rows[position]
                guard row.include, (useGenres && (replaceExisting || row.current.genre.isEmpty))
                    || (useYears && (replaceExisting || row.current.year.isEmpty)) else { continue }
                status = "Looking up track \(position + 1) of \(rows.count)…"
                let track = row.track
                var suggestion = lookups[row.id]
                var lookupStatus = ""
                if suggestion == nil {
                    do {
                        let result = try await TrackTagSuggestions.shared.review(
                            artist: track.artist, title: track.title, duration: track.duration
                        )
                        if case .suggestion(let found) = result { suggestion = found }
                        lookupStatus = result.message
                    } catch {
                        lookupStatus = error.localizedDescription
                    }
                }
                guard !Task.isCancelled else { return }

                suggestion = TrackTagSuggestions.fillingMissing(suggestion, with: local[row.id])
                let needsGenre = useGenres && (replaceExisting || row.current.genre.isEmpty)
                    && TrackTagSuggestions.usableGenres(suggestion?.genres ?? []).isEmpty
                let needsYear = useYears && (replaceExisting || row.current.year.isEmpty) && suggestion?.year == nil
                if (needsGenre || needsYear), identifyByAudio, row.snapshot != nil {
                    status = "Identifying track \(position + 1) of \(rows.count) with Shazam…"
                    do {
                        if let match = try await TrackAudioRecognition.identify(track, locations: approvedLocations) {
                            let identity = TrackTagSuggestions.audioIdentity(
                                artist: track.artist, title: track.title,
                                matchedArtist: match.artist, matchedTitle: match.title
                            )
                            if identity == .mismatch {
                                lookupStatus = "Shazam mismatch · \(match.artist) — \(match.title)"
                            } else {
                                let audioGenres = TrackTagSuggestions.usableGenres(match.genres)
                                let release = needsYear || (needsGenre && audioGenres.isEmpty)
                                    ? try? await TrackTagSuggestions.shared.lookup(artist: match.artist, title: match.title)
                                    : nil
                                let audioMatch = TrackTagSuggestions.Suggestion(
                                    url: match.url, artist: match.artist, title: match.title,
                                    year: identity == .sameTitle ? release?.year : nil,
                                    genres: audioGenres.isEmpty ? TrackTagSuggestions.usableGenres(release?.genres ?? []) : audioGenres,
                                    source: "Shazam",
                                    genreSource: audioGenres.isEmpty ? release?.source : nil,
                                    genreURL: audioGenres.isEmpty ? release?.url : nil,
                                    yearSource: release?.yearSource ?? release?.source
                                )
                                suggestion = TrackTagSuggestions.fillingMissing(suggestion, with: audioMatch)
                                lookupStatus = "Shazam matched \(match.artist) — \(match.title)"
                                if identity == .baseTrack {
                                    lookupStatus += " · Base recording; edit year unverified"
                                } else if let releaseYear = release?.year, let releaseSource = release?.source {
                                    lookupStatus += " · \(releaseYear) from \(releaseSource)"
                                }
                            }
                        } else {
                            lookupStatus += lookupStatus.isEmpty ? "No Shazam match" : " · No Shazam match"
                        }
                    } catch {
                        lookupStatus = "Shazam unavailable · \(error.localizedDescription)"
                    }
                }
                guard !Task.isCancelled else { return }
                if let suggestion, suggestion.year != nil || !suggestion.genres.isEmpty {
                    lookups[row.id] = suggestion
                }
                rows[position].suggestion = suggestion
                rows[position].lookupStatus = lookupStatus
            }
        }
    }

    private func authorizeAndApply(_ changes: [Change]) {
        issues = []
        do { try SeratoCrate.requireSeratoClosed() }
        catch {
            issues = ["Quit Serato before saving tags. You can reopen it after Setlist finishes."]
            status = "No tags were saved."
            return
        }
        var bookmarks = (try? JSONDecoder().decode([Data].self, from: writeBookmarks)) ?? []
        var folders = bookmarks.compactMap { bookmark -> URL? in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                     relativeTo: nil, bookmarkDataIsStale: &stale),
                  !stale, url.startAccessingSecurityScopedResource() else { return nil }
            defer { url.stopAccessingSecurityScopedResource() }
            return url
        }
        for change in changes {
            let parent = change.snapshot.file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            if folders.contains(where: { parent.pathComponents.starts(with: $0.standardizedFileURL.pathComponents) }) {
                continue
            }
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = false
            panel.directoryURL = parent
            panel.prompt = "Allow Tag Editing"
            panel.message = "Allow edits in \(parent.lastPathComponent). Setlist saves tags in the existing files."
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            let active = folder.startAccessingSecurityScopedResource()
            defer { if active { folder.stopAccessingSecurityScopedResource() } }
            guard parent.pathComponents.starts(with: folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents) else {
                issues = ["Choose the folder containing \(change.row.track.title)."]
                status = "No tags were saved."
                return
            }
            folders.append(folder)
            if let bookmark = try? folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                bookmarks.append(bookmark)
                if let encoded = try? JSONEncoder().encode(bookmarks) { writeBookmarks = encoded }
            }
        }
        let authorizedFolders = folders
        let approved = locations.locations
        let revision = index.revision
        busy = true
        issues = []
        Task {
            defer { busy = false }
            var updates: [LocalTrack] = []
            var written = 0
            for (position, change) in changes.enumerated() {
                let file = change.snapshot.file
                let parent = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                status = "Saving track \(position + 1) of \(changes.count)…"
                do {
                    try SeratoCrate.requireSeratoClosed()
                } catch {
                    issues.append("Quit Serato before saving. \(changes.count - position) tracks were skipped.")
                    break
                }
                do {
                    guard let folder = authorizedFolders.first(where: {
                        parent.pathComponents.starts(with: $0.resolvingSymlinksInPath().standardizedFileURL.pathComponents)
                    }) else { throw TrackTagEditor.Failure.wrongFolder }
                    try await Task.detached(priority: .userInitiated) {
                        try TrackTagEditor.save(change.tags, from: change.snapshot, in: folder, includingSubfolders: true)
                    }.value
                    written += 1
                    var updated = try await LibraryScanner.readDownloadedTrack(file, locations: approved)
                    updated.indexedTags = change.tags
                    updates.append(updated)
                } catch {
                    issues.append("\(change.row.track.title) — \(error.localizedDescription)")
                }
            }
            if !updates.isEmpty {
                do { try await index.upsertDownloadedTracks(updates, expectedRevision: revision) }
                catch { issues.append("Refresh Music Library to update its index.") }
            }
            saved = written > 0
            status = written > 0
                ? "Saved \(written) of \(changes.count). In Serato, use Re-scan File Info."
                : "No tags were saved."
        }
    }
}

private extension LocalTrack {
    var reviewGenreSort: String { indexedTags?.genre ?? "" }
    var reviewYearSort: Int { Int(indexedTags?.year ?? "") ?? .max }
    var reviewBPMSort: Double { bpm ?? .infinity }
    var reviewLengthSort: Double { duration ?? .infinity }
}
