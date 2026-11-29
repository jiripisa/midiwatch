import AppKit
import SwiftUI

@main
struct MidiWatchApp: App {

    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // It is all there is of the app, so closing it quits, also while the settings are open.
        Window("MidiWatch", id: "main") {
            MainView()
                .environment(delegate.model)
                .preferredColorScheme(.dark)
                .background(WindowCloseObserver {
                    // When the window has closed.
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                })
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.saveSettings()
        FrameLog.shared?.write(model)
        return .terminateNow
    }
}
