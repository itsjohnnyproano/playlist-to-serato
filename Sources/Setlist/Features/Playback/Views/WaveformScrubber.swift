import SwiftUI

struct WaveformScrubber: View {
    @Environment(\.setlistTheme) private var theme
    let samples: [Float]
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let gap: CGFloat = 2
            let bars = visibleBars(in: proxy.size.width, gap: gap)
            let barWidth = max(0, (proxy.size.width - gap * CGFloat(bars.count - 1)) / CGFloat(bars.count))
            ZStack(alignment: .leading) {
                HStack(spacing: gap) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { index, sample in
                        Capsule()
                            .fill(Double(index) / Double(max(bars.count - 1, 1)) <= progress ? theme.accent : theme.muted.opacity(0.40))
                            .frame(width: barWidth, height: max(4, CGFloat(sample) * proxy.size.height))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Capsule()
                    .fill(theme.text)
                    .frame(width: 2, height: proxy.size.height + 8)
                    .offset(x: min(max(progress * proxy.size.width, 0), max(0, proxy.size.width - 2)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard proxy.size.width > 0 else { return }
                seek(min(max(value.location.x / proxy.size.width, 0), 1))
            })
        }
        .frame(height: 22)
        .accessibilityLabel("Track progress")
    }

    private func visibleBars(in width: CGFloat, gap: CGFloat) -> [Float] {
        let source = samples.isEmpty ? Array(repeating: Float(0.25), count: 52) : samples
        let count = max(1, min(source.count, Int((width + gap) / (2 + gap))))
        guard count < source.count else { return source }

        // Keep the peak in each group so narrowing the player preserves transients.
        return (0..<count).map { index in
            let start = index * source.count / count
            let end = (index + 1) * source.count / count
            return source[start..<end].max() ?? 0
        }
    }
}
