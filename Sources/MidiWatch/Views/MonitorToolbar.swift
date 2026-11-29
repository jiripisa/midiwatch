import MidiWatchCore
import SwiftUI

struct MonitorToolbar: ToolbarContent {

    @Bindable var model: MonitorModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            Button("Start", systemImage: "play.fill", action: model.start)
                .disabled(!model.canStart)
                .help("Start monitoring the selected ports (⌘↩)")
                .labelStyle(.titleAndIcon)
            Button("Stop", systemImage: "stop.fill", action: model.stop)
                .disabled(!model.canStop)
                .help("Stop monitoring (⌘↩)")
                .labelStyle(.titleAndIcon)
            Button("Reset", systemImage: "arrow.counterclockwise", action: model.reset)
                .disabled(!model.canReset)
                .help("Empty the canvas and the logs; monitoring goes on (⌘R)")
                .labelStyle(.titleAndIcon)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle("Follow activity", systemImage: "scope", isOn: $model.settings.followActivity)
                .help("Scroll to the panel where something just happened")
                .labelStyle(.titleAndIcon)
            MainClockMenu(model: model)
        }
    }
}

/// Chooses the clock that the grid of all rolls follows.
struct MainClockMenu: View {

    @Bindable var model: MonitorModel

    var body: some View {
        Menu {
            Picker("Main clock", selection: $model.settings.mainClock) {
                Text(automaticTitle).tag(PortID?.none)
                ForEach(model.clockChoices, id: \.self) { port in
                    Text(model.settings.name(of: port)).tag(PortID?.some(port))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text("Clock: \(Self.shortened(title))")
                .accessibilityLabel("Main clock")
                .accessibilityValue(title)
        }
        .help("The clock that the grid of all rolls follows")
    }

    private var title: String { model.settings.mainClock.map(model.settings.name(of:)) ?? "Automatic" }

    /// The toolbar takes no notice of a width, so this keeps a long name from pushing the menu out of it.
    static func shortened(_ name: String) -> String {
        name.count > 14 ? name.prefix(13).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    /// With the port that is in use.
    private var automaticTitle: String {
        guard model.settings.mainClock == nil, let port = model.gridPort else { return "Automatic" }
        return "Automatic (\(model.settings.name(of: port)))"
    }
}

/// The same in the menu bar.
struct MonitorCommands: Commands {

    @Bindable var model: MonitorModel

    var body: some Commands {
        CommandMenu("Monitor") {
            Button(model.isRunning ? "Stop Monitoring" : "Start Monitoring", action: model.toggleMonitoring)
                .disabled(!model.canToggle)
                .keyboardShortcut(.return)
            Button("Reset", action: model.reset)
                .disabled(!model.canReset)
                .keyboardShortcut("r")
            Divider()
            Toggle("Follow Activity", isOn: $model.settings.followActivity)
        }
    }
}
