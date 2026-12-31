import SwiftUI

struct PlaybackBar: View {
    @Environment(\.setlistTheme) private var theme
    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        if let track = playback.currentTrack {
            HStack(spacing: 10) {
                Button {
                    playback.togglePlayback()
                } label: {
                    PlayPauseIcon(isPlaying: playback.isPlaying, size: 13)
                        .foregroundStyle(theme.btnText)
                        .frame(width: 38, height: 38)
                        .background(theme.button.style, in: Circle())
                        .shadow(color: theme.accent.opacity(0.22), radius: 4, y: 2)
                        .contentShape(Circle())
                }
                .buttonStyle(PreviewControlButtonStyle())
                .accessibilityLabel(playback.isPlaying ? "Pause preview" : "Play preview")

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(track.artist.isEmpty ? track.sourceFolder : track.artist)
                        .font(.caption).foregroundStyle(theme.muted).lineLimit(1)
                }
                .frame(minWidth: 84, idealWidth: 170, maxWidth: 170, alignment: .leading)
                .help(track.title)

                Text(timeText(playback.currentTime))
                    .font(.caption.monospacedDigit()).foregroundStyle(theme.muted)

                WaveformScrubber(samples: playback.waveform, progress: progress) { value in
                    playback.seek(to: value * playback.duration)
                }
                .frame(minWidth: 60, maxWidth: .infinity)

                Text(timeText(playback.duration))
                    .font(.caption.monospacedDigit()).foregroundStyle(theme.muted)

                Button {
                    playback.stop()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(theme.selectedText)
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .background(theme.sel, in: Circle())
                .accessibilityLabel("Close preview")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(theme.card, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(theme.line, lineWidth: 1)
            }
            .shadow(color: theme.hover, radius: 8, y: 3)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: 1_150)
        }
    }

    private var progress: Double {
        guard playback.duration > 0 else { return 0 }
        return playback.currentTime / playback.duration
    }

    private func timeText(_ time: TimeInterval) -> String {
        Duration.seconds(time).formatted(.time(pattern: .minuteSecond))
    }
}
