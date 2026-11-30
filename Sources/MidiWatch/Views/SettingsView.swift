import SwiftUI

/// The settings window.
struct SettingsView: View {

    @Bindable var model: MonitorModel
    let updates: UpdateService

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.settings.keepDisplayAwake) {
                    Text("Keep display awake while monitoring")
                    Text("The Mac itself stays awake while monitoring. When monitoring is stopped, both sleep as set in System Settings.")
                }
            }
            Section("Updates") {
                LabeledContent("MidiWatch looks for updates when it starts.") {
                    Button("Check for Updates…", action: updates.checkNow)
                        .disabled(!updates.canCheck)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
