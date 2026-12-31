import XCTest
@testable import Setlist

final class SetlistThemeTests: XCTestCase {
    func testPalettesProvideReadableTextOnTheirSurfaces() {
        XCTAssertEqual(SetlistTheme.all.count, 12)
        XCTAssertEqual(Set(SetlistTheme.all.map(\.id)).count, 12)
        XCTAssertEqual(SetlistTheme.named("unknown").id, "daylight")
        XCTAssertEqual(Set(SetlistTheme.all.filter { !$0.dark }.map(\.id)),
                       ["daylight", "mono", "sunset", "mist", "mint"])

        for theme in SetlistTheme.all {
            let surfaces = [theme.background, theme.sidebar, theme.surface] + theme.banner.colors
            for surface in surfaces {
                assertContrast(theme.primaryText, surface, theme.name)
                assertContrast(theme.secondaryText, surface, theme.name)
                assertContrast(theme.highlight, surface, theme.name)
            }
            assertContrast(theme.selectedForeground, theme.selection, theme.name)
            assertContrast(theme.selectedPrimaryText, theme.selection, theme.name)
            assertContrast(theme.selectedSecondaryText, theme.selection, theme.name)
            for fill in theme.button.colors {
                assertContrast(theme.buttonText, fill, theme.name)
            }
        }
    }

    private func assertContrast(_ foreground: UInt32, _ background: UInt32, _ name: String) {
        let levels = [luminance(foreground), luminance(background)].sorted()
        XCTAssertGreaterThanOrEqual((levels[1] + 0.05) / (levels[0] + 0.05), 4.5, name)
    }

    private func luminance(_ color: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((color >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}
