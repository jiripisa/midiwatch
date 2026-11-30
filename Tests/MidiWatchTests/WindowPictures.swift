import Foundation
import MidiWatchCore
import SwiftUI
import Testing
@testable import MidiWatch

/// The window in its states, to look at without a screen.
@Suite("Window pictures", .serialized, .enabled(if: Pictures.directory != nil))
@MainActor
struct WindowPictures {

    private let ports = (1...9).map { PortID(rawValue: $0) }

    private func rig(select: Set<PortID>, settingsFile: String? = nil, _ change: (inout AppSettings) -> Void = { _ in }) -> Rig {
        let names = ["Hapax", "MIDI Cake", "TEO-5", "Port 4"]
        let sources = names.enumerated().map { source(ports[$0], $1, device: "mioXL", online: $0 != 3) }
            + [source(ports[4], "Faderfox PC12", device: "USB")]
        return Rig(sources: sources, select: select, settingsFile: settingsFile, change)
    }

    private func picture(
        _ rig: Rig, _ name: String, size: CGSize = CGSize(width: 1280, height: 800), _ view: some View = MainView()
    ) throws {
        try Pictures.write(view, rig, "window-\(name)", width: size.width, height: size.height)
    }

    @Test("pictures")
    func pictures() async throws {
        let first = Rig(sources: [], select: [])
        try picture(first, "no-sources")
        try picture(Rig(select: [], settingsFile: "damaged"), "settings-notice", size: CGSize(width: 900, height: 600))
        let damaged = rig(select: [ports[0]], settingsFile: "damaged")
        damaged.model.setSelected([ports[0]], true)
        damaged.model.start()
        for channel in 0..<UInt32(3) { try await damaged.send(noteOn(60, channel: channel), to: ports[0]) }
        try picture(damaged, "settings-notice-panels", size: CGSize(width: 900, height: 600))
        try picture(rig(select: []), "nothing-selected")
        try picture(rig(select: [ports[0], ports[4]]), "stopped")

        let running = rig(select: Set(ports.prefix(3)).union([ports[4]])) {
            $0[ports[2]].displayName = "My TEO-5"
            $0[ports[1]].enabledKinds = [.notes, .clock, .controllers]
        }
        running.model.start()
        try picture(running, "waiting")
        for port in [ports[0], ports[1], ports[2], ports[4]] {
            for channel in 0..<UInt32(port.rawValue) { try await running.send(noteOn(60, channel: channel), to: port) }
        }
        try await running.sendClock(to: ports[0])
        try picture(running, "panels")
        // The material of the sidebar hides it in the pictures of the whole window.
        try picture(running, "sidebar", size: CGSize(width: 260, height: 400), SidebarView().scrollContentBackground(.hidden))
        let kinds = Binding.constant(Set([MessageKind.notes, .clock]))
        try picture(running, "filter", size: CGSize(width: 260, height: 360), FilterPopover(enabledKinds: kinds))
        running.model.settings.sidebarVisible = true
        running.model.settings.followActivity = true
        try picture(running, "smallest", size: CGSize(width: 900, height: 600))
        running.model.settings.mainClock = ports[0]
        running.model.rename(ports[0], to: "Hapax on the left of the desk, USB")
        try picture(running, "long-name", size: CGSize(width: 900, height: 600))
        running.model.rename(ports[0], to: "")
        running.model.settings[ports[4]].isHidden = true
        running.model.settings[ports[1]].isHidden = true
        try await running.send(cc(1, 1), to: ports[4])
        try picture(running, "hidden")
        running.model.settings.sidebarVisible = false
        try picture(running, "no-sidebar", size: CGSize(width: 900, height: 600))
    }
}
