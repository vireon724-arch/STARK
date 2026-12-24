import SwiftUI
import AppIntents

@main
struct STARKApp: App {
    init() {
        STARKAppShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
