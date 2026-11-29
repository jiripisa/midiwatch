import AppKit
import SwiftUI
import MidiWatchCore

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text(MidiWatchCore.greeting(appName: "MidiWatch"))
                .font(.title)
            Text("See every MIDI message your devices send.")
                .foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(minWidth: 640, minHeight: 400)
    }
}
