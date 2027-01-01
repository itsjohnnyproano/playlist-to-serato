import SwiftUI

struct TrackVersionRow: View {
    @Environment(\.setlistTheme) private var theme
    let track: LocalTrack
    let versionLabels: [String]
    let confidence: Int?
    let isChosen: Bool
    let isPreviewing: Bool
    let preview: () -> Void
    let choose: () -> Void
    var actionTitle = "Choose"

    private var titleColor: Color { isChosen ? theme.selectedTitle : theme.text }
    private var detailColor: Color { isChosen ? theme.selectedDetail : theme.muted }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button(action: preview) {
                PlayPauseIcon(isPlaying: isPreviewing, size: 13)
                    .foregroundStyle(isPreviewing ? theme.btnText : theme.selectedText)
                    .frame(width: 40, height: 40)
                    .background(isPreviewing ? theme.button.style : AnyShapeStyle(theme.sel), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PreviewControlButtonStyle())
            .accessibilityLabel(isPreviewing ? "Pause \(track.title)" : "Preview \(track.title)")

            VStack(alignment: .leading, spacing: 6) {
                Text(track.title).font(.headline).textSelection(.enabled)
                if !track.artist.isEmpty {
                    Text(track.artist).font(.subheadline).foregroundStyle(detailColor)
                }
                if !versionLabels.isEmpty {
                    Text(versionLabels.map { $0.capitalized }.joined(separator: " · "))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isChosen ? theme.selectedText : theme.accent)
                }
                Text(details)
                    .font(.caption)
                    .foregroundStyle(detailColor)
                Text(track.sourceFolder)
                    .font(.caption)
                    .foregroundStyle(detailColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(track.path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                if let confidence {
                    Text("\(confidence)% match")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(detailColor)
                }
                if isChosen {
                    Label("Selected", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.selectedText)
                } else {
                    Button(actionTitle, action: choose)
                        .buttonStyle(SetlistButtonStyle(prominent: false))
                        .accessibilityLabel("\(actionTitle) · \(track.title)")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(titleColor)
        .padding(14)
        .background { Rectangle().fill(isChosen ? theme.sel : .clear) }
    }

    private var details: String {
        let duration = track.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) }
        let bitrate = track.bitrateKbps.map { "~\($0) kbps" }
        return [track.bpmDisplay.map { "\($0) BPM" }, track.fileType, duration, bitrate].compactMap { $0 }.joined(separator: " · ")
    }
}
