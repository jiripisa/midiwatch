import AppKit
import MidiWatchCore
import Testing
@testable import MidiWatch

/// What the window's controls show and do. Serialized, as lamps are lit for only a short time.
@Suite("Window", .serialized)
@MainActor
struct WindowTests {

    private let portC = PortID(rawValue: 3)

    private func group(_ rig: Rig, _ device: String = "Device") throws -> PortGroup {
        try #require(rig.model.portGroups.first { $0.deviceName == device })
    }

    // MARK: Start, stop, reset

    @Test("Start needs a selection and is off while running; Stop is on only while running")
    func startAndStop() {
        let rig = Rig(select: [])
        #expect(!rig.model.canStart && !rig.model.canStop)
        rig.model.setSelected([portA], true)
        #expect(rig.model.canStart && !rig.model.canStop)
        rig.model.start()
        #expect(!rig.model.canStart && rig.model.canStop)
        rig.model.setSelected([portA], false)
        #expect(!rig.model.canStart && rig.model.canStop)
        rig.model.stop()
        #expect(!rig.model.canStart && !rig.model.canStop)
    }

    @Test("The space bar starts and stops; without a selection it does nothing")
    func toggle() {
        let rig = Rig(select: [])
        rig.model.toggleMonitoring()
        #expect(!rig.model.isRunning)
        rig.model.setSelected([portA], true)
        rig.model.toggleMonitoring()
        #expect(rig.model.isRunning)
        rig.model.toggleMonitoring()
        #expect(!rig.model.isRunning)
    }

    @Test("Reset is on when anything is shown, also after Stop and with hidden panels only")
    func reset() async throws {
        let rig = Rig.running { $0[portA].isHidden = true }
        #expect(!rig.model.canReset)
        try await rig.send(cc(1, 1))
        #expect(rig.model.canReset)
        rig.model.stop()
        #expect(rig.model.canReset)
        rig.model.reset()
        #expect(!rig.model.canReset)
    }

    @Test("Reset goes on monitoring, and takes the lost count of a port without a panel away")
    func resetLost() async throws {
        let rig = Rig.running { $0[portA].enabledKinds = [] }
        try await rig.overflow()
        let lost = try #require(rig.model.portStatus[portA]?.lost)
        #expect(lost > 0 && rig.model.panels.isEmpty && rig.model.canReset)
        rig.model.reset()
        #expect(rig.model.portStatus[portA] == nil && !rig.model.canReset && rig.model.isRunning)
    }

    @Test("A port that cannot be connected shows it in the port list")
    func linkFailed() async throws {
        let rig = Rig()
        rig.capture.fails = [portA]
        rig.model.start()
        for _ in 0..<500 where rig.model.portStatus[portA] == nil {
            try await Task.sleep(for: .milliseconds(2))
            rig.model.refresh()
        }
        #expect(rig.model.portStatus == [portA: PortStatus(linkFailed: true, lost: 0)])
    }

    @Test("The space bar is left to texts and to controls reached with the keyboard")
    func spaceKey() {
        for responder in [NSTextView(), NSText(), NSTextField(), NSButton(), NSSlider()] as [NSResponder] {
            #expect(!SpaceKey.isFree(for: responder))
        }
        for responder in [nil, NSView(), NSWindow(), NSTableView(), NSOutlineView()] as [NSResponder?] {
            #expect(SpaceKey.isFree(for: responder))
        }
    }

    // MARK: The display link

    @Test("A refresh says whether anything changed")
    func refreshChanges() async throws {
        let rig = Rig.running()
        rig.model.refresh()
        #expect(!rig.model.refresh())
        try await rig.deliver([(cc(1, 1), mach_absolute_time())])
        #expect(rig.model.refresh())
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.model.refresh(), "the lamps went dark")
        #expect(!rig.model.refresh())
        rig.model.stop()
        #expect(!rig.model.refresh())
        rig.model.reset()
        #expect(!rig.model.refresh())
    }

    // MARK: The port list

    @Test("The checkbox of a device is on with all its ports, off with none, otherwise mixed")
    func groupState() throws {
        let rig = Rig(select: [])
        #expect(try group(rig).checkState(selected: rig.model.settings.selectedPorts) == .off)
        rig.model.setSelected([portA], true)
        #expect(try group(rig).checkState(selected: rig.model.settings.selectedPorts) == .mixed)
        rig.model.setSelected([portB], true)
        #expect(try group(rig).checkState(selected: rig.model.settings.selectedPorts) == .on)
    }

    @Test("A click on it selects all ports, and none when all were; other devices stay")
    func groupToggle() throws {
        let rig = Rig(sources: [
            source(portA, "A"), source(portB, "B", online: false), source(portC, "C", device: "Other"),
        ], select: [portA, portC])
        rig.model.toggle(try group(rig))
        #expect(rig.model.settings.selectedPorts == [portA, portB, portC])
        rig.model.toggle(try group(rig))
        #expect(rig.model.settings.selectedPorts == [portC])
        rig.model.toggle(try group(rig))
        #expect(rig.model.settings.selectedPorts == [portA, portB, portC])
    }

    @Test("A click while monitoring connects and disconnects the ports")
    func groupToggleRunning() throws {
        let rig = Rig.running(select: [portA])
        rig.model.toggle(try group(rig))
        #expect(rig.capture.connected == [portA, portB])
        rig.model.toggle(try group(rig))
        #expect(rig.capture.connected.isEmpty && rig.model.isRunning)
    }

    @Test("A new name shows at once; an empty one, blanks or the source's own name reset it", arguments: ["", "  ", "A", " A\n"])
    func rename(reset: String) async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        rig.model.rename(portA, to: "  TEO-5 ")
        #expect(rig.model.settings[portA].displayName == "TEO-5" && rig.panel()?.name == "TEO-5")
        #expect(try group(rig).ports.map(\.name) == ["TEO-5", "B"])
        rig.model.rename(portA, to: reset)
        #expect(rig.model.settings[portA].displayName == nil && rig.panel()?.name == "A")
    }

    // MARK: The canvas

    @Test("Shown panels and strips both keep the order they were first seen")
    func panelOrder() async throws {
        let rig = Rig(sources: [source(portA, "A"), source(portB, "B"), source(portC, "C")], select: [portA, portB, portC])
        rig.model.start()
        for port in [portC, portA, portB] { try await rig.send(cc(1, 1), to: port) }
        #expect(rig.model.shownPanels.map(\.id) == [portC, portA, portB] && rig.model.hiddenPanels.isEmpty)
        rig.model.settings[portA].isHidden = true
        #expect(rig.model.shownPanels.map(\.id) == [portC, portB] && rig.model.hiddenPanels.map(\.id) == [portA])
        rig.model.settings[portC].isHidden = true
        try await rig.send(cc(1, 2), to: portA)
        #expect(rig.model.shownPanels.map(\.id) == [portB] && rig.model.hiddenPanels.map(\.id) == [portC, portA])
        #expect(rig.model.hiddenPanels.map(\.isActive) == [rig.panel(portC)?.isActive, true])
        rig.model.settings[portA].isHidden = false
        #expect(rig.model.shownPanels.map(\.id) == [portA, portB])
    }

    @Test("What an empty canvas says")
    func emptyCanvas() async throws {
        let rig = Rig(select: [])
        #expect(rig.model.emptyCanvas == .nothingSelected)
        rig.model.setSelected([portA], true)
        #expect(rig.model.emptyCanvas == .stopped)
        rig.model.start()
        #expect(rig.model.emptyCanvas == .waiting)
        try await rig.send(cc(1, 1))
        #expect(rig.model.emptyCanvas == nil)
        rig.model.settings[portA].isHidden = true
        #expect(rig.model.emptyCanvas == .allHidden)
        rig.model.stop()
        #expect(rig.model.emptyCanvas == .allHidden)
        rig.model.reset()
        #expect(rig.model.emptyCanvas == .stopped)
    }

    // MARK: Follow activity

    @Test("Follow activity asks to scroll to the panel that received something, only when it is on")
    func follow() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        #expect(rig.model.scrollRequest == nil)
        rig.model.settings.followActivity = true
        let first = try #require(rig.model.scrollRequest)
        #expect(first.port == portA)
        try await rig.send(cc(1, 2), to: portB)
        #expect(rig.model.scrollRequest == first, "at most once per second")
        try await Task.sleep(for: .milliseconds(1050))
        try await rig.send(cc(1, 3), to: portB)
        let second = try #require(rig.model.scrollRequest)
        #expect(second.port == portB)
        try await Task.sleep(for: .milliseconds(1050))
        try await rig.send(cc(1, 4), to: portB)
        #expect(rig.model.scrollRequest?.port == portB && rig.model.scrollRequest != second, "the same panel again")
    }

    @Test("It leaves hidden and muted panels, filtered messages and the clock alone")
    func followNot() async throws {
        let rig = Rig.running {
            $0.followActivity = true
            $0[portA].isHidden = true
        }
        try await rig.send(cc(1, 1))
        #expect(rig.model.scrollRequest == nil, "hidden")
        rig.model.settings[portA] = PortSettings(isMuted: true)
        try await rig.send(cc(1, 2))
        #expect(rig.model.scrollRequest == nil, "muted")
        try await rig.sendClock(to: portB)
        #expect(rig.model.scrollRequest == nil && rig.panel(portB)?.isActive == true, "clock")
        rig.model.settings[portB].enabledKinds = [.clock, .controllers]
        try await rig.send(noteOn(60), to: portB)
        #expect(rig.model.scrollRequest == nil, "filtered")
        try await rig.send(cc(1, 2), to: portB)
        #expect(rig.model.scrollRequest?.port == portB)
    }

    @Test("It waits while the user scrolls")
    func followWaits() async throws {
        let rig = Rig.running { $0.followActivity = true }
        rig.model.userScrolling(true)
        try await rig.send(cc(1, 1))
        #expect(rig.model.scrollRequest == nil)
        rig.model.userScrolling(false)
        try await rig.send(cc(1, 2))
        #expect(rig.model.scrollRequest == nil)
        try await Task.sleep(for: .milliseconds(2050))
        try await rig.send(cc(1, 3))
        #expect(rig.model.scrollRequest?.port == portA)
    }

    // MARK: Settings

    @Test("The display is kept awake only while monitoring, and only if that is set")
    func displayAwake() {
        let rig = Rig()
        #expect(!rig.model.settings.keepDisplayAwake)
        rig.model.start()
        #expect(!rig.holdsBegun.contains(.idleDisplaySleepDisabled))
        rig.model.settings.keepDisplayAwake = true
        rig.model.settings.followActivity = true
        #expect(rig.holdsBegun.filter { $0 == .idleDisplaySleepDisabled }.count == 1 && rig.holdsEnded == 0)
        rig.model.settings.keepDisplayAwake = false
        #expect(rig.holdsEnded == 1)
        rig.model.settings.keepDisplayAwake = true
        rig.model.stop()
        #expect(rig.holdsBegun.count == 3 && rig.holdsEnded == 3)
        rig.model.start()
        #expect(rig.holdsBegun.filter { $0 == .idleDisplaySleepDisabled }.count == 3)
    }

    @Test("What the window's controls set is there after a relaunch")
    func persistence() throws {
        let first = Rig(select: [])
        first.model.toggle(try group(first))
        first.model.rename(portB, to: "Cake")
        first.model.settings.sidebarVisible = false
        first.model.settings.followActivity = true
        first.model.settings.keepDisplayAwake = true
        first.model.settings.mainClock = portB
        first.model.settings[portA].enabledKinds = [.notes]
        first.model.settings[portB].isHidden = true
        first.model.saveSettings()

        let rig = Rig(select: [], directory: first.directory)
        #expect(rig.model.settings == first.model.settings && !rig.model.isRunning && rig.model.canStart)
        #expect(rig.model.settings.mainClock == portB && rig.model.settings[portB].isHidden)
        rig.model.start()
        #expect(rig.holdsBegun.contains(.idleDisplaySleepDisabled))
        withExtendedLifetime(first) {}
    }

    @Test("The main clock menu has the ports with a clock, and the chosen one also without")
    func clockMenu() async throws {
        let rig = Rig.running()
        #expect(rig.model.clockChoices.isEmpty)
        rig.model.settings.mainClock = portA
        #expect(rig.model.clockChoices == [portA])
        try await rig.sendClock(to: portB)
        #expect(rig.model.clockChoices == [portB, portA])
        rig.model.settings.mainClock = nil
        #expect(rig.model.clockChoices == [portB])
    }
}
