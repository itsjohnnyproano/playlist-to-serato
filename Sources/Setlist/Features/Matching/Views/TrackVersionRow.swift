import SwiftUI

struct TrackVersionRow: View {
    let track: LocalTrack
    let versionLabels: [String]
    let confidence: Int?
    let isChosen: Bool
    let isPreviewing: Bool
    let preview: () -> Void
    let choose: () -> Void
    var actionTitle = "Choose"

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button(action: preview) {
                PlayPauseIcon(isPlaying: isPreviewing, size: 13)
                    .foregroundStyle(isPreviewing ? .white : Color.setlistBlue)
                    .frame(width: 40, height: 40)
                    .background(isPreviewing ? Color.setlistPreviewActive : Color.setlistBlue.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PreviewControlButtonStyle())
            .accessibilityLabel(isPreviewing ? "Pause \(track.title)" : "Preview \(track.title)")

            VStack(alignment: .leading, spacing: 6) {
                Text(track.title).font(.headline).textSelection(.enabled)
                if !track.artist.isEmpty {
                    Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                }
                if !versionLabels.isEmpty {
                    Text(versionLabels.map { $0.capitalized }.joined(separator: " · "))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.setlistBlue)
                }
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(track.sourceFolder)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(track.path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                if let confidence {
                    Text("\(confidence)% match")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if isChosen {
                    Label("Selected", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Button(actionTitle, action: choose)
                        .buttonStyle(.bordered)
                        .accessibilityLabel("\(actionTitle) · \(track.title)")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(14)
        .background(isChosen ? Color.setlistBlue.opacity(0.1) : .clear)
    }

    private var details: String {
        let duration = track.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) }
        let bitrate = track.bitrateKbps.map { "~\($0) kbps" }
        return [track.fileType, duration, bitrate].compactMap { $0 }.joined(separator: " · ")
    }
}
