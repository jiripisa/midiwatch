import AppKit
import MidiWatchCapture
import MidiWatchCore

extension MonitorModel {

    /// The model of the app, on CoreMIDI and the user's settings.
    ///
    /// `MidiWatchApp` must create it when it launches, before anything else in the process uses
    /// CoreMIDI: `MIDICapture` takes CoreMIDI's notifications to a thread of their own, and whoever
    /// uses CoreMIDI first decides where they arrive (see `MIDINotifications`).
    static func live() -> MonitorModel {
        // A change that comes before the model is there waits in the stream.
        let (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let capture = MIDICapture(onSetupChanged: { changed.yield() })
        let directory = SettingsStore.directory(environment: ProcessInfo.processInfo.environment)
        let model = MonitorModel(
            engine: MonitorEngine(capture: capture), sources: MIDISources.all, store: SettingsStore(directory: directory)
        )
        Task { @MainActor [weak model] in
            for await _ in changes { model?.sourcesChanged() }
        }
        // The log's times: host time stands still during sleep. A covered window would not refresh.
        Task { @MainActor [weak model] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                model?.refresh()
            }
        }
        return model
    }
}
