import SwiftUI

enum SetlistPreferences {
    static let skipSongsToFindRemovalConfirmation = "skipSongsToFindRemovalConfirmation"
}

struct SetlistSettingsView: View {
    @Environment(\.setlistTheme) private var theme
    @Binding var themeID: String

    @AppStorage(SetlistPreferences.skipSongsToFindRemovalConfirmation)
    private var skipRemovalConfirmation = false

    var body: some View {
        Form {
            Section("Appearance") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(SetlistTheme.all) { option in
                        themeOption(option)
                    }
                }
            }

            Section("Songs to Find") {
                Toggle("Ask before removing a song", isOn: Binding(
                    get: { !skipRemovalConfirmation },
                    set: { skipRemovalConfirmation = !$0 }
                ))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .frame(width: 490)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func themeOption(_ option: SetlistTheme) -> some View {
        let isSelected = option.id == themeID
        return Button { themeID = option.id } label: {
            HStack(spacing: 7) {
                HStack(spacing: 0) {
                    option.side
                    Rectangle().fill(option.banner.style)
                    Rectangle().fill(option.button.style)
                }
                .frame(width: 27, height: 15)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(option.line) }
                .accessibilityHidden(true)
                Text(option.name).lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity)
            .foregroundStyle(isSelected ? theme.selectedText : theme.text)
            .background(isSelected ? theme.sel : theme.card, in: RoundedRectangle(cornerRadius: theme.smallRadius))
            .overlay {
                RoundedRectangle(cornerRadius: theme.smallRadius)
                    .strokeBorder(isSelected ? theme.accent : theme.line)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
