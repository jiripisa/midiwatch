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

    @Test("The menu item is what the buttons do: it starts, then stops, and is off when both are")
    func toggle() {
        let rig = Rig(select: [])
        #expect(!rig.model.canToggle)
        rig.model.toggleMonitoring()
        #expect(!rig.model.isRunning)
        rig.model.setSelected([portA], true)
        #expect(rig.model.canToggle)
        rig.model.toggleMonitoring()
        #expect(rig.model.isRunning)
        rig.model.setSelected([portA], false)
        #expect(rig.model.canToggle)
        rig.model.toggleMonitoring()
        #expect(!rig.model.isRunning && !rig.model.canToggle)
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

    // MARK: The window

    @Test("Closing the main window is noticed, taking it off the screen or closing another one is not")
    func close() {
        func makeWindow() -> NSWindow {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        var closes = 0
        let window = makeWindow(), other = makeWindow(), view = WindowCloseView { closes += 1 }
        window.contentView?.addSubview(view)
        other.close()
        window.orderOut(nil)
        #expect(closes == 0)
        window.close()
        #expect(closes == 1)
        view.removeFromSuperview()
        window.close()
        #expect(closes == 1)
    }

    // MARK: The display link

    @Test("Frames come only while the window is visible, and while monitoring runs or until a refresh changed nothing")
    func pacing() {
        var pacing = RefreshPacing()
        #expect(pacing.isPaused, "not visible yet")
        pacing.isVisible = true
        pacing.wake()
        #expect(!pacing.isPaused)
        pacing.refreshed(changed: true)
        #expect(!pacing.isPaused)
        pacing.refreshed(changed: false)
        #expect(pacing.isPaused)
        pacing.isRunning = true
        pacing.refreshed(changed: false)
        #expect(!pacing.isPaused, "running")
        pacing.isVisible = false
        #expect(pacing.isPaused, "running, not visible")
        pacing.isVisible = true
        #expect(!pacing.isPaused)
        pacing.isRunning = false
        #expect(!pacing.isPaused, "one more after the stop")
        pacing.refreshed(changed: false)
        #expect(pacing.isPaused)
        pacing.isVisible = false
        pacing.isVisible = true
        #expect(!pacing.isPaused, "one more when it becomes visible")
        pacing.refreshed(changed: false)
        pacing.wake()
        #expect(!pacing.isPaused)
    }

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

    @Test("A click on it selects all ports, and none when all were; other devices and ports not in the list stay")
    func groupToggle() throws {
        let offline = PortID(rawValue: 4)
        let rig = Rig(sources: [
            source(portA, "A"), source(portB, "B"), source(portC, "C", device: "Other"),
            source(offline, "D", online: false),
        ], select: [portA, portC, offline])
        rig.model.toggle(try group(rig))
        #expect(rig.model.settings.selectedPorts == [portA, portB, portC, offline])
        rig.model.toggle(try group(rig))
        #expect(rig.model.settings.selectedPorts == [portC, offline])
        rig.model.toggle(try group(rig))
        #expect(rig.model.settings.selectedPorts == [portA, portB, portC, offline])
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

    @Test("A rename that is in progress is taken when the app quits")
    func renameAtQuit() {
        let rig = Rig()
        rig.model.beginRename(portA)
        #expect(rig.model.renaming == Renaming(port: portA, text: "A"))
        rig.model.renaming?.text = "TEO-5"
        #expect(rig.model.settings[portA].displayName == nil)
        rig.model.saveSettings()
        #expect(rig.store.load()[portA].displayName == "TEO-5" && rig.model.renaming == nil)
    }

    @Test("It is taken when its device is collapsed, when its row goes, and when another one begins; not when another row goes")
    func renameCommits() throws {
        let rig = Rig(sources: [source(portA, "A"), source(portB, "B"), source(portC, "C", device: "Other")], select: [])
        rig.model.beginRename(portA)
        rig.model.renaming?.text = "One"
        rig.model.commitRename(in: try group(rig, "Other"))
        rig.model.commitRename(portB)
        #expect(rig.model.renaming?.text == "One")
        rig.model.commitRename(in: try group(rig))
        #expect(rig.model.settings[portA].displayName == "One" && rig.model.renaming == nil)

        rig.model.beginRename(portA)
        #expect(rig.model.renaming?.text == "One")
        rig.model.renaming?.text = "Two"
        rig.model.commitRename(portA)
        #expect(rig.model.settings[portA].displayName == "Two" && rig.model.renaming == nil)

        rig.model.beginRename(portA)
        rig.model.renaming?.text = "Three"
        rig.model.beginRename(portB)
        #expect(rig.model.settings[portA].displayName == "Three" && rig.model.renaming == Renaming(port: portB, text: "B"))
        rig.model.beginRename(portB)
        #expect(rig.model.renaming == Renaming(port: portB, text: "B"))
    }

    @Test("A cancelled rename changes nothing, also when its row goes then")
    func renameCancelled() {
        let rig = Rig()
        rig.model.beginRename(portA)
        rig.model.renaming?.text = "TEO-5"
        rig.model.cancelRename()
        rig.model.commitRename(portA)
        rig.model.saveSettings()
        #expect(rig.model.settings[portA].displayName == nil && rig.model.renaming == nil)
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
        try await Task.sleep(for: .milliseconds(200))
        try await rig.send(cc(1, 2), to: portA)
        #expect(rig.model.shownPanels.map(\.id) == [portB] && rig.model.hiddenPanels.map(\.id) == [portC, portA])
        #expect(rig.model.hiddenPanels.map(\.isActive) == [false, true])
        #expect(rig.model.hiddenPanels.map(\.lampValue) == ["Quiet", "Receiving"])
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
        rig.model.start()
        rig.model.setSelected([portA], false)
        #expect(rig.model.isRunning && rig.model.emptyCanvas == .nothingSelected)
        rig.model.setSelected([portA], true)
        #expect(rig.model.emptyCanvas == .waiting)
    }

    @Test("What the strip of a port that went away says")
    func offlineLamp() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        rig.sources = [source(portB, "B")]
        rig.model.sourcesChanged()
        #expect(rig.panel()?.lampValue == "Offline")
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
        #expect(rig.model.scrollRequest == nil && rig.model.activePorts.contains(portB), "clock")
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

    @Test("It goes on when the canvas disappears while the user scrolls")
    func followCanvasGone() async throws {
        let rig = Rig.running { $0.followActivity = true }
        rig.model.userScrolling(true)
        rig.model.canvasDisappeared()
        try await Task.sleep(for: .milliseconds(2050))
        try await rig.send(cc(1, 1))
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

    @Test("The user is told once of settings that could not be used, and where they are; monitoring does not wait for it")
    func settingsNotice() async throws {
        let rig = Rig(select: [], settingsFile: #"{"version": 99}"#)
        let model = try #require(rig.model)
        #expect(model.keptSettings?.lastPathComponent == "settings.json.bad")
        model.setSelected([portA], true)
        model.start()
        #expect(model.isRunning && rig.capture.connected == [portA] && model.keptSettings != nil)
        model.dismissSettingsNotice()
        model.refresh()
        #expect(model.keptSettings == nil)
        model.stop()
        model.saveSettings()
        let again = Rig(select: [], directory: rig.directory)
        #expect(again.model.keptSettings == nil && again.model.settings.selectedPorts == [portA])
        #expect(Rig().model.keptSettings == nil)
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

    @Test("A long name is cut in the toolbar", arguments: [
        ("Hapax", "Hapax"), ("Automatic", "Automatic"), ("14 characters.", "14 characters."),
        ("15 characters..", "15 characters…"), ("Hapax on the left", "Hapax on the…"),
    ])
    func clockTitle(name: String, title: String) {
        #expect(MainClockMenu.shortened(name) == title)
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
