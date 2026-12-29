import SwiftUI

struct PlayPauseIcon: View {
    let isPlaying: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Image(systemName: "play.fill")
                .opacity(isPlaying ? 0 : 1)
                .scaleEffect(isPlaying ? 0.72 : 1)
                .offset(y: isPlaying ? -1.5 : 0)
            Image(systemName: "pause.fill")
                .opacity(isPlaying ? 1 : 0)
                .scaleEffect(isPlaying ? 1 : 0.72)
                .offset(y: isPlaying ? 0 : 1.5)
        }
        .font(.system(size: size, weight: .bold))
        .animation(.easeInOut(duration: 0.13), value: isPlaying)
    }
}
