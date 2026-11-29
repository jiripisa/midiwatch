import AppKit
import SwiftUI

@main
struct MidiWatchApp: App {

    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // A single window: it is all there is of the app, so closing it quits (see `AppDelegate`).
        Window("MidiWatch", id: "main") {
            MainView()
                .environment(delegate.model)
                .preferredColorScheme(.dark)
                .background(SpaceKey(action: delegate.model.toggleMonitoring))
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            // Auto-update: manual check next to About.
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { delegate.updates.checkNow() }
                    .disabled(!delegate.updates.canCheck)
            }
            SidebarCommands()
            MonitorCommands(model: delegate.model)
        }

        Settings {
            SettingsView(model: delegate.model, updates: delegate.updates)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    // Created with the delegate, and first: whoever uses CoreMIDI first decides where its
    // notifications arrive.
    let model = MonitorModel.live()
    let updates = UpdateService()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.saveSettings()
        return .terminateNow
    }
}
