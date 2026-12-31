import SwiftUI

struct SetlistTheme: Identifiable, Sendable {
    enum Paint: Sendable {
        case solid(UInt32)
        case gradient(UInt32, UInt32)

        var colors: [UInt32] {
            switch self {
            case .solid(let color): [color]
            case .gradient(let start, let end): [start, end]
            }
        }

        var style: AnyShapeStyle {
            switch self {
            case .solid(let color): AnyShapeStyle(SetlistTheme.color(color))
            case .gradient(let start, let end):
                AnyShapeStyle(LinearGradient(colors: [SetlistTheme.color(start), SetlistTheme.color(end)],
                                             startPoint: .leading, endPoint: .trailing))
            }
        }
    }

    let id: String
    let name: String
    let dark: Bool
    let background: UInt32
    let sidebar: UInt32
    let surface: UInt32
    let border: UInt32
    let primaryText: UInt32
    let secondaryText: UInt32
    let selection: UInt32
    let highlight: UInt32
    let button: Paint
    let buttonText: UInt32
    let artwork: UInt32
    let banner: Paint
    let smallRadius: CGFloat
    let cardRadius: CGFloat
    let buttonRadius: CGFloat
    let selectedForeground: UInt32

    var bg: Color { Self.color(background) }
    var side: Color { Self.color(sidebar) }
    var card: Color { Self.color(surface) }
    var line: Color { Self.color(border) }
    var text: Color { Self.color(primaryText) }
    var muted: Color { Self.color(secondaryText) }
    var sel: Color { Self.color(selection) }
    var accent: Color { Self.color(highlight) }
    var selectedText: Color { Self.color(selectedForeground) }
    var usesMonochromeSelection: Bool { selectedForeground != highlight }
    var selectedPrimaryText: UInt32 { usesMonochromeSelection ? selectedForeground : primaryText }
    var selectedSecondaryText: UInt32 { usesMonochromeSelection ? selectedForeground : secondaryText }
    var selectedTitle: Color { Self.color(selectedPrimaryText) }
    var selectedDetail: Color { Self.color(selectedSecondaryText) }
    var btnText: Color { Self.color(buttonText) }
    var art: Color { Self.color(artwork) }
    var hover: Color { text.opacity(0.08) }
    var success: Color { Self.color(dark ? 0x85E6AB : 0x17683D) }
    var warning: Color { Self.color(dark ? 0xFFD089 : 0x8B480F) }
    var error: Color { Self.color(dark ? 0xFFB0AA : 0xA92922) }
    var scheme: ColorScheme { dark ? .dark : .light }

    static let contentPadding: CGFloat = 48
    static let contentWidth: CGFloat = 920
    static let preferenceKey = "setlistTheme"
    static var daylight: SetlistTheme { all[0] }

    static func named(_ id: String) -> SetlistTheme {
        all.first { $0.id == id } ?? daylight
    }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }

    private init(_ id: String, _ name: String, dark: Bool,
                 bg: UInt32, side: UInt32, card: UInt32, line: UInt32,
                 text: UInt32, muted: UInt32, sel: UInt32, accent: UInt32,
                 btn: Paint, btnText: UInt32, art: UInt32, hero: Paint,
                 radius: (CGFloat, CGFloat, CGFloat), selectedText: UInt32? = nil) {
        self.id = id
        self.name = name
        self.dark = dark
        background = bg
        sidebar = side
        surface = card
        border = line
        primaryText = text
        secondaryText = muted
        selection = sel
        highlight = accent
        button = btn
        buttonText = btnText
        artwork = art
        banner = hero
        (smallRadius, cardRadius, buttonRadius) = radius
        selectedForeground = selectedText ?? accent
    }

    static let all: [SetlistTheme] = [
        .init("daylight", "Daylight", dark: false, bg: 0xFFFFFF, side: 0xF7F8FA, card: 0xFFFFFF, line: 0xE4E6EB,
              text: 0x1D1D1F, muted: 0x63636A, sel: 0xE3E9F8, accent: 0x2257C9,
              btn: .solid(0x2F63D6), btnText: 0xFFFFFF, art: 0x3B6FE0, hero: .solid(0xE9EFFD), radius: (8, 18, 22)),
        .init("midnight", "Midnight", dark: true, bg: 0x1C1C1E, side: 0x252528, card: 0x2A2A2D, line: 0x3A3A3E,
              text: 0xF5F5F7, muted: 0xB0B0B8, sel: 0x33445C, accent: 0x8CC4FF,
              btn: .solid(0x0A6CD6), btnText: 0xFFFFFF, art: 0x64B0FF, hero: .solid(0x242C3A), radius: (8, 18, 22)),
        .init("booth", "Booth", dark: true, bg: 0x0C0D0F, side: 0x141619, card: 0x17191D, line: 0x2E3238,
              text: 0xECEEF1, muted: 0xA3A9B3, sel: 0x10323B, accent: 0x3FD4F2,
              btn: .solid(0x22C5E8), btnText: 0x04161B, art: 0xFF9A2E, hero: .solid(0x15181C), radius: (3, 4, 3)),
        .init("green-room", "Green Room", dark: true, bg: 0x121212, side: 0x000000, card: 0x1C1C1C, line: 0x2C2C2C,
              text: 0xFFFFFF, muted: 0xB3B3B3, sel: 0x262626, accent: 0x1ED760,
              btn: .solid(0x1ED760), btnText: 0x000000, art: 0x1ED760, hero: .solid(0x16281D), radius: (6, 10, 22)),
        .init("after-hours", "After Hours", dark: true, bg: 0x2B2440, side: 0x221D30, card: 0x362D4B, line: 0x4B4263,
              text: 0xF7F4FC, muted: 0xC6BDD8, sel: 0x463C60, accent: 0xD3C2FF,
              btn: .gradient(0xA48CF5, 0xEC93A0), btnText: 0x1D1530, art: 0xF0A0B4,
              hero: .gradient(0x3B3566, 0x5A3A5E), radius: (10, 16, 12)),
        .init("mono", "Mono", dark: false, bg: 0xFFFFFF, side: 0xF2F2F2, card: 0xFFFFFF, line: 0x111111,
              text: 0x0A0A0A, muted: 0x55555A, sel: 0x111111, accent: 0x0A0A0A,
              btn: .solid(0x0A0A0A), btnText: 0xFFFFFF, art: 0x0A0A0A,
              hero: .solid(0xF2F2F2), radius: (2, 2, 2), selectedText: 0xFFFFFF),
        .init("vinyl", "Vinyl", dark: true, bg: 0x1E1713, side: 0x17110E, card: 0x2A211B, line: 0x43352B,
              text: 0xF6EDE3, muted: 0xC3B2A2, sel: 0x46321C, accent: 0xFFBE5C,
              btn: .solid(0xF2A93B), btnText: 0x231503, art: 0xF2A93B, hero: .solid(0x32251C), radius: (6, 12, 8)),
        .init("neon", "Neon", dark: true, bg: 0x0B0712, side: 0x110B1C, card: 0x171025, line: 0x35264F,
              text: 0xF8F3FF, muted: 0xB7A9CF, sel: 0x3A1638, accent: 0xFF7AC0,
              btn: .solid(0xFF4FA8), btnText: 0x24000F, art: 0x37E6FF, hero: .solid(0x1B1030), radius: (8, 14, 22)),
        .init("deep-sea", "Deep Sea", dark: true, bg: 0x0C1B2A, side: 0x08131F, card: 0x122638, line: 0x24405A,
              text: 0xEEF6FB, muted: 0xA3BACD, sel: 0x12404A, accent: 0x5FE0D2,
              btn: .solid(0x45D0C2), btnText: 0x032421, art: 0x5FE0D2, hero: .solid(0x11283B), radius: (8, 16, 12)),
        .init("sunset", "Sunset", dark: false, bg: 0xFFFAF7, side: 0xFDF0E9, card: 0xFFFFFF, line: 0xF0DDD3,
              text: 0x2A1A16, muted: 0x6E5A55, sel: 0xFBDFD3, accent: 0xA93418,
              btn: .solid(0xC23D1F), btnText: 0xFFFFFF, art: 0xE2603C, hero: .solid(0xFFE9DF), radius: (10, 20, 22)),
        .init("mist", "Mist", dark: false, bg: 0xF6F7FB, side: 0xECEEF5, card: 0xFFFFFF, line: 0xDDE0EC,
              text: 0x20222E, muted: 0x5B5F73, sel: 0xE4E0FA, accent: 0x4F3FC0,
              btn: .solid(0x5B4BD1), btnText: 0xFFFFFF, art: 0x6F5FE0, hero: .solid(0xEBE9FC), radius: (10, 20, 12)),
        .init("mint", "Mint", dark: false, bg: 0xFBFDFC, side: 0xEEF6F2, card: 0xFFFFFF, line: 0xD8E8E0,
              text: 0x14241D, muted: 0x526A5F, sel: 0xD3EEE1, accent: 0x0B6B48,
              btn: .solid(0x0D7A52), btnText: 0xFFFFFF, art: 0x149A69, hero: .solid(0xE3F4EC), radius: (10, 20, 22))
    ]
}

private struct SetlistThemeKey: EnvironmentKey {
    static let defaultValue = SetlistTheme.daylight
}

extension EnvironmentValues {
    var setlistTheme: SetlistTheme {
        get { self[SetlistThemeKey.self] }
        set { self[SetlistThemeKey.self] = newValue }
    }
}

struct SetlistButtonStyle: ButtonStyle {
    @Environment(\.setlistTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var size
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        let fill = !isEnabled ? AnyShapeStyle(theme.card)
            : prominent ? theme.button.style : AnyShapeStyle(theme.card)
        configuration.label
            .font(size == .large ? .body.weight(.medium) : .callout.weight(.medium))
            .foregroundStyle(!isEnabled ? theme.muted : prominent ? theme.btnText : theme.accent)
            .padding(.horizontal, size == .large ? 13 : 9)
            .padding(.vertical, size == .large ? 7 : 4)
            .background {
                RoundedRectangle(cornerRadius: theme.buttonRadius).fill(fill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: theme.buttonRadius)
                    .strokeBorder(!isEnabled || !prominent ? theme.line : .clear)
                    .background(configuration.isPressed ? theme.hover : .clear,
                                in: RoundedRectangle(cornerRadius: theme.buttonRadius))
                    .allowsHitTesting(false)
            }
    }
}

struct SetlistDivider: View {
    @Environment(\.setlistTheme) private var theme
    var vertical = false

    var body: some View {
        Rectangle().fill(theme.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}
