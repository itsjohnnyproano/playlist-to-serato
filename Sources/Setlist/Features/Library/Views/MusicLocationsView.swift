import SwiftUI

struct MusicLocationsView: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    @State private var errorMessage: String?
    @State private var indexRefreshNeeded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("LIBRARY SETUP")
                    .font(.headline)
                    .foregroundStyle(theme.accent)
                Text("Your music stays in your hands.")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                Text("Choose only the folders or drives Setlist may scan. Nothing is scanned until you start a library check.")
                    .font(.title3)
                    .foregroundStyle(theme.muted)
            }

            GroupBox("Approved music locations") {
                if musicLocationStore.locations.isEmpty {
                    ContentUnavailableView(
                        "No locations approved",
                        systemImage: "folder.badge.plus",
                        description: Text("Add your main music folder or an external drive when you’re ready."))
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    VStack(spacing: 0) {
                        ForEach(musicLocationStore.locations) { location in
                            HStack(spacing: 12) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(theme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(location.displayName).fontWeight(.semibold)
                                    Text(location.path)
                                        .font(.caption)
                                        .foregroundStyle(theme.muted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    do {
                                        try trackIndexStore.invalidate()
                                        try musicLocationStore.remove(location)
                                        indexRefreshNeeded = true
                                    } catch {
                                        errorMessage = "Setlist could not remove this approved location."
                                    }
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 12)
                            if location.id != musicLocationStore.locations.last?.id { SetlistDivider() }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }

            HStack {
                Label("Scanning is read-only. Tag Review writes genre and year when you apply changes.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(theme.success)
                Spacer()
                if !trackIndexStore.tracks.isEmpty {
                    Button("Re-index library") {
                        do {
                            try trackIndexStore.invalidate()
                            indexRefreshNeeded = true
                            errorMessage = nil
                        } catch {
                            errorMessage = "Setlist could not prepare the library for a fresh index."
                        }
                    }
                    .buttonStyle(SetlistButtonStyle(prominent: false))
                }
                Button("Add music folder…") { chooseFolder() }
                    .buttonStyle(SetlistButtonStyle())
            }

            if indexRefreshNeeded {
                Label("Library re-index is ready. Open an event and choose “Check my library” to start the read-only scan.", systemImage: "arrow.clockwise.circle.fill")
                    .font(.callout)
                    .foregroundStyle(theme.accent)
            }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(theme.error)
            }
            Spacer()
        }
        .padding(48)
        .frame(maxWidth: 920, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bg)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a music folder"
        panel.message = "Setlist will only scan folders you approve."
        panel.prompt = "Approve folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try trackIndexStore.invalidate()
            try musicLocationStore.add(url: url)
            indexRefreshNeeded = true
            errorMessage = nil
        } catch {
            errorMessage = "Setlist could not save access to this folder: \(error.localizedDescription)"
        }
    }
}
