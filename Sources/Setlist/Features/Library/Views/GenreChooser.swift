import SwiftUI

struct GenreChooser: View {
    @Environment(\.setlistTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage("preferredTrackGenres") private var savedGenres = Data()

    let library: [String]
    let suggested: [String]
    let onChoose: (String) -> Void

    @State private var query = ""
    @State private var group = Group.standard

    private enum Group: String, CaseIterable {
        case suggested = "Suggested", preferred = "Preferred", standard = "Main genres", library = "Library"
    }

    private static let mainGenres = [
        "Afrobeats", "Dance", "Dancehall", "Disco", "Drum & Bass", "Country", "Electronic",
        "Hip-Hop/Rap", "House", "Jazz", "Latin", "Pop", "R&B/Soul", "Reggae", "Reggaeton",
        "Rock", "Techno", "Trance"
    ]

    private var preferred: [String] { (try? JSONDecoder().decode([String].self, from: savedGenres)) ?? [] }
    private var cleanedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var items: [String] {
        let values: [String]
        switch group {
        case .suggested: values = suggested
        case .preferred: values = preferred
        case .standard: values = Self.mainGenres
        case .library: values = library
        }
        return values.filter { value in
            cleanedQuery.isEmpty || value.localizedStandardContains(cleanedQuery)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose genre").font(.headline)
            Picker("Genre collection", selection: $group) {
                ForEach(Group.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Search or type a custom genre", text: $query)
                .textFieldStyle(.roundedBorder)
            if items.isEmpty {
                Text(group == .preferred && cleanedQuery.isEmpty ? "Star genres to keep them here." : "No genres in this view.")
                    .foregroundStyle(theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items, id: \.self) { value in
                            HStack {
                                Button {
                                    choose(value)
                                } label: {
                                    Text(value).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button {
                                    togglePreferred(value)
                                } label: {
                                    Image(systemName: preferred.contains(value) ? "star.fill" : "star")
                                        .foregroundStyle(theme.accent)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(preferred.contains(value) ? "Unstar " + value : "Star " + value)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            if !cleanedQuery.isEmpty && TrackTags(genre: cleanedQuery).valid {
                HStack {
                    Button("Use typed genre") { choose(cleanedQuery) }
                    Spacer()
                    Button("Save to Preferred") {
                        if !preferred.contains(cleanedQuery) { togglePreferred(cleanedQuery) }
                        choose(cleanedQuery)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 430, height: 340)
        .onAppear { group = !suggested.isEmpty ? .suggested : preferred.isEmpty ? .standard : .preferred }
    }

    private func choose(_ value: String) {
        onChoose(value)
        dismiss()
    }

    private func togglePreferred(_ value: String) {
        var values = preferred
        if values.contains(value) { values.removeAll { $0 == value } }
        else { values.append(value) }
        if let encoded = try? JSONEncoder().encode(values) { savedGenres = encoded }
    }
}
