import SwiftUI

enum SetlistPreferences {
    static let skipSongsToFindRemovalConfirmation = "skipSongsToFindRemovalConfirmation"
}

struct SetlistSettingsView: View {
    @AppStorage(SetlistPreferences.skipSongsToFindRemovalConfirmation)
    private var skipRemovalConfirmation = false

    var body: some View {
        Form {
            Section("Songs to Find") {
                Toggle("Ask before removing a song", isOn: Binding(
                    get: { !skipRemovalConfirmation },
                    set: { skipRemovalConfirmation = !$0 }
                ))
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}
