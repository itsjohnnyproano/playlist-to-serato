import SwiftUI

struct LibraryScanView: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var musicLocationStore: MusicLocationStore
    @EnvironmentObject private var trackIndexStore: TrackIndexStore
    let event: SetlistEvent?
    let onDone: () -> Void

    @State private var update = ScanUpdate(phase: "Preparing scan", completed: 0, total: 0, currentFileName: nil)
    @State private var task: Task<Void, Never>?
    @State private var finished = false
    @State private var errorMessage: String?
    @State private var skippedPathCount = 0

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 12) {
                Text(event?.name.uppercased() ?? "MUSIC LIBRARY")
                    .font(.headline)
                    .foregroundStyle(theme.accent)
                Text(finished ? "Your library is indexed." : "Looking through your library.")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                Text(finished
                     ? "Setlist found \(trackIndexStore.tracks.count) local tracks. Nothing in your music or Serato library was changed."
                     : "Reading metadata from your approved music folders. This scan is read-only.")
                    .font(.title3)
                    .foregroundStyle(theme.muted)
                    .multilineTextAlignment(.center)
            }

            Image(systemName: finished ? "checkmark.circle.fill" : "music.note")
                .font(.system(size: 82))
                .foregroundStyle(finished ? theme.success : theme.accent)
                .symbolEffect(.pulse, options: .repeating, isActive: !finished)

            VStack(spacing: 12) {
                if update.total > 0 {
                    ProgressView(value: Double(update.completed), total: Double(update.total))
                        .frame(maxWidth: 620)
                } else {
                    ProgressView().controlSize(.regular)
                }
                HStack(spacing: 44) {
                    scanMetric(update.total > 0 ? "\(Int((Double(update.completed) / Double(update.total)) * 100))%" : "…", label: "complete")
                    scanMetric("\(update.completed)", label: "checked")
                    scanMetric(update.total > 0 ? "\(update.total)" : "…", label: "audio files")
                }
                Text(update.currentFileName ?? update.phase)
                    .font(.caption)
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
            }

            GroupBox {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.success)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Read-only scan").fontWeight(.semibold).foregroundStyle(theme.success)
                        Text("Serato folders, crates, backups, and music files are excluded from changes. Setlist only reads supported audio metadata.")
                            .foregroundStyle(theme.muted)
                    }
                }
                .padding(4)
            }
            .frame(maxWidth: 620)

            if let errorMessage {
                Text(errorMessage).foregroundStyle(theme.error)
            }
            if skippedPathCount > 0 {
                Text("\(skippedPathCount) location\(skippedPathCount == 1 ? " was" : "s were") skipped because Setlist could not read them. Reapprove or reconnect them, then refresh the library.")
                    .font(.caption)
                    .foregroundStyle(theme.warning)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 620)
            }

            HStack {
                if finished {
                    Button(event == nil ? "Return to Music Library" : "Return to event", action: onDone)
                        .buttonStyle(SetlistButtonStyle())
                } else {
                    Button("Cancel scan") {
                        task?.cancel()
                        onDone()
                    }
                    .buttonStyle(SetlistButtonStyle(prominent: false))
                }
            }
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg)
        .task { startScan() }
        .onDisappear { task?.cancel() }
    }

    private func scanMetric(_ value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.title2.weight(.semibold))
            Text(label).font(.caption).foregroundStyle(theme.muted)
        }
        .frame(minWidth: 110)
    }

    private func startScan() {
        guard !musicLocationStore.locations.isEmpty else {
            errorMessage = "Add at least one Music location before scanning."
            return
        }
        task = Task {
            do {
                await trackIndexStore.loadSavedIndex()
                let result = try await LibraryScanner.scan(locations: musicLocationStore.locations, existingTracks: trackIndexStore.tracks) { scanUpdate in
                    await MainActor.run { update = scanUpdate }
                }
                guard !Task.isCancelled else { return }
                try await trackIndexStore.replace(with: result.tracks)
                skippedPathCount = result.skippedPaths.count
                finished = true
            } catch is CancellationError {
                // The user chose to cancel; do not replace a previous index.
            } catch {
                errorMessage = error.localizedDescription.isEmpty
                    ? "Setlist could not complete this scan. Your library was not changed."
                    : error.localizedDescription
            }
        }
    }
}
