import SwiftUI

struct WaveformScrubber: View {
    let samples: [Float]
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let bars = samples.isEmpty ? Array(repeating: Float(0.25), count: 52) : samples
            ZStack(alignment: .leading) {
                HStack(spacing: 2) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { index, sample in
                        Capsule()
                            .fill(Double(index) / Double(max(bars.count - 1, 1)) <= progress ? Color.setlistBlue : Color.secondary.opacity(0.25))
                            .frame(height: max(4, CGFloat(sample) * proxy.size.height))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Capsule()
                    .fill(Color.primary.opacity(0.72))
                    .frame(width: 2, height: proxy.size.height + 8)
                    .offset(x: min(max(progress * proxy.size.width, 1), proxy.size.width - 1))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                seek(min(max(value.location.x / proxy.size.width, 0), 1))
            })
        }
        .frame(height: 30)
        .accessibilityLabel("Track progress")
    }
}
