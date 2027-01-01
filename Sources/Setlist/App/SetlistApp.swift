import AppKit
import SwiftUI

@main
struct SetlistApp: App {
    @NSApplicationDelegateAdaptor(SetlistApplicationDelegate.self) private var applicationDelegate
    @StateObject private var eventStore = EventStore()
    @StateObject private var musicLocationStore = MusicLocationStore()
    @StateObject private var trackIndexStore = TrackIndexStore()
    @StateObject private var playback = PlaybackController()

    @AppStorage(SetlistTheme.preferenceKey) private var themeID = SetlistTheme.daylight.id

    private var theme: SetlistTheme { .named(themeID) }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(eventStore)
                .environmentObject(musicLocationStore)
                .environmentObject(trackIndexStore)
                .environmentObject(playback)
                .environment(\.libraryPlayback, playback)
                .environment(\.setlistTheme, theme)
                .foregroundStyle(theme.text, theme.muted)
                .preferredColorScheme(theme.scheme)
                .background(theme.bg)
                .onChange(of: themeID, initial: true) {
                    NSApp.appearance = NSAppearance(named: theme.dark ? .darkAqua : .aqua)
                }
                .frame(minWidth: 1_050, minHeight: 700)
                .task { await trackIndexStore.loadSavedIndex() }
        }
        .windowStyle(.hiddenTitleBar)

        Settings {
            SetlistSettingsView(themeID: $themeID)
                .environment(\.setlistTheme, theme)
                .foregroundStyle(theme.text, theme.muted)
                .tint(theme.accent)
                .preferredColorScheme(theme.scheme)
        }
    }
}

final class SetlistApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
