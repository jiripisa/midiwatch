import Darwin
import Foundation
import MidiWatchCore
import Testing
@testable import MidiWatch

// Serialized, as lamps are lit for only a short time.
@Suite("MonitorModel", .serialized)
@MainActor
struct MonitorModelTests {

    private let all = SectionID.all, one = SectionID.channel(channel(0)), two = SectionID.channel(channel(1))
    private let start: UInt32 = 0x10FA_0000, tuneRequest: UInt32 = 0x10F6_0000

    private func value(_ section: SectionModel?) -> UInt32? { section?.content.knobs.first?.value.raw }

    // MARK: Launch, start, stop

    @Test("First launch: nothing selected, stopped, sidebar visible")
    func firstLaunch() {
        let rig = Rig(select: [])
        #expect(!rig.model.isRunning && rig.model.panels.isEmpty && rig.model.settings.selectedPorts.isEmpty)
        #expect(rig.model.settings.sidebarVisible && rig.capture.connects.isEmpty && rig.holdsBegun.isEmpty)
        rig.model.refresh()
        rig.model.start()
        #expect(rig.capture.connects.isEmpty)
    }

    @Test("Launch restores the selection and what was set, but is stopped")
    func relaunch() {
        let first = Rig(select: [])
        first.model.setSelected([portB], true)
        first.model.settings.sidebarVisible = false
        first.model.settings[portB].displayName = "TEO-5"
        first.model.saveSettings()

        let rig = Rig(select: [], directory: first.directory)
        #expect(!rig.model.isRunning && !rig.engine.isRunning && rig.capture.connects.isEmpty)
        #expect(rig.model.settings.selectedPorts == [portB] && !rig.model.settings.sidebarVisible)
        #expect(rig.model.portGroups[0].ports.map(\.name) == ["A", "TEO-5"])
        rig.model.start()
        #expect(rig.capture.connected == [portB])
        // It removes the directory when it goes.
        withExtendedLifetime(first) {}
    }

    @Test("Start and stop run the engine and keep the app from napping and the Mac from sleeping meanwhile, once")
    func activity() {
        let rig = Rig()
        rig.model.start()
        rig.model.start()
        #expect(rig.model.isRunning && rig.engine.isRunning && rig.capture.connected == [portA, portB])
        #expect(rig.holdsBegun == [[.userInitiated, .latencyCritical]] && rig.holdsEnded == 0)
        #expect(rig.holdsBegun[0].contains(.idleSystemSleepDisabled) && !rig.holdsBegun[0].contains(.idleDisplaySleepDisabled))
        rig.model.stop()
        rig.model.stop()
        #expect(!rig.model.isRunning && !rig.engine.isRunning && rig.capture.connected.isEmpty)
        #expect(rig.holdsBegun.count == 1 && rig.holdsEnded == 1)
        rig.model.start()
        #expect(rig.holdsBegun.count == 2 && rig.holdsEnded == 1)
    }

    @Test("Stop freezes the panels without sounding notes and lamps; start continues in them")
    func stopAndContinue() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), cc(74, 5))
        let panel = try #require(rig.panel())
        #expect(panel.sections.first { $0.id == one }?.content.keys.map(\.note) == [60])
        #expect(panel.isActive && rig.model.activePorts == [portA])
        rig.model.stop()
        #expect(rig.panel() === panel && rig.section(one)?.content.keys.isEmpty == true)
        #expect(value(rig.section(one)) == 5)
        #expect(!panel.isActive && rig.section(one)?.isActive == false && rig.model.activePorts.isEmpty)
        rig.model.start()
        #expect(rig.panel() === panel)
        try await rig.send(cc(74, 6))
        #expect(value(rig.section(one)) == 6)
        #expect(rig.model.log(portA, limit: 10).filter(\.isGap).count == 1)
    }

    @Test("Reset removes all panels and keeps the settings; panels return with the next message")
    func reset() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][all].isHidden = false
        try await rig.send(cc(74, 5))
        try await rig.send(cc(74, 5), to: portB)
        #expect(rig.model.panels.count == 2)
        let settings = rig.model.settings
        rig.model.reset()
        #expect(rig.model.panels.isEmpty && rig.model.isRunning && rig.model.settings == settings)
        #expect(rig.model.log(portA, limit: 10).isEmpty)
        try await rig.send(cc(75, 6), to: portB)
        #expect(rig.model.panels.map(\.id) == [portB])
        #expect(rig.section(one, portB)?.content.knobs.map(\.key.control) == [.cc(75)])
    }

    // MARK: Sources

    @Test("The port list is grouped by device and sorted by name; it has only the sources that are online")
    func portList() {
        let rig = Rig(sources: [
            source(portA, "Port 10", device: "mioXL"), source(PortID(rawValue: 5), "Keys", device: "Hapax"),
            source(portB, "Port 2", device: "mioXL"), source(PortID(rawValue: 6), "Port 3", device: "mioXL", online: false),
            source(PortID(rawValue: 8), "Out", device: "Gone", online: false),
        ], select: [portA, PortID(rawValue: 6)])
        #expect(rig.model.portGroups.map(\.deviceName) == ["Hapax", "mioXL"])
        #expect(rig.model.portGroups[1].ports.map(\.name) == ["Port 2", "Port 10"])
        rig.model.settings[portB].displayName = "Cake"
        #expect(rig.model.portGroups[1].ports.map(\.name) == ["Cake", "Port 10"])
        rig.model.settings[portB].displayName = ""
        #expect(rig.model.portGroups[1].ports.map(\.name) == ["Port 2", "Port 10"])
    }

    @Test("A setup change reads the list as it is then")
    func setupChange() {
        let rig = Rig(select: [portA])
        rig.sources = [source(PortID(rawValue: 9), "New", device: "Other")]
        #expect(rig.model.portGroups.map(\.deviceName) == ["Device"])
        rig.model.sourcesChanged()
        #expect(rig.model.portGroups.map(\.deviceName) == ["Other"])
    }

    @Test("A selected port that is away or offline is not in the list, and is back in it still selected", arguments: [true, false])
    func selectedAway(isPresent: Bool) {
        let away = isPresent ? [source(portA, "A", online: false)] : []
        let rig = Rig(sources: away + [source(portB, "B")], select: [portA])
        #expect(rig.model.portGroups.flatMap(\.ports).map(\.name) == ["B"])
        #expect(rig.model.settings.selectedPorts == [portA])
        rig.sources = [source(portA, "A"), source(portB, "B")]
        rig.model.sourcesChanged()
        #expect(rig.model.portGroups.flatMap(\.ports).map(\.name) == ["A", "B"])
        #expect(rig.model.settings.selectedPorts == [portA])
    }

    @Test("A source that goes offline or away ends its notes and dims its panel until it returns", arguments: [true, false])
    func disappears(isPresent: Bool) async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60))
        rig.sources = [source(portB, "B")] + (isPresent ? [source(portA, "A", online: false)] : [])
        rig.model.sourcesChanged()
        let panel = try #require(rig.panel())
        #expect(!panel.isOnline && rig.section(one)?.content.keys.isEmpty == true)
        let connects = rig.capture.connects.count
        rig.model.sourcesChanged()
        #expect(rig.capture.connects.count == connects)

        rig.sources = [source(portB, "B"), source(portA, "A")]
        rig.model.sourcesChanged()
        #expect(rig.panel() === panel && panel.isOnline)
        // Reported once: the engine connects then.
        #expect(rig.capture.connects.count == connects + 1)
        rig.model.sourcesChanged()
        #expect(rig.capture.connects.count == connects + 1)
        try await rig.send(noteOn(62))
        #expect(rig.section(one)?.content.keys.map(\.note) == [62])
    }

    @Test("A source that is present but offline at launch, or before it is selected, is offline when started")
    func offlineBefore() {
        let rig = Rig(sources: [source(portA, "A", online: false), source(portB, "B")], select: [portA])
        rig.model.start()
        #expect(rig.engine.summaries().map(\.isOnline) == [false])
        rig.sources = [source(portA, "A"), source(portB, "B", online: false)]
        rig.model.sourcesChanged()
        rig.model.setSelected([portB], true)
        #expect(rig.engine.summaries().map(\.isOnline) == [true, false])
    }

    @Test("A selected port that is absent at launch is offline until it comes")
    func absentAtLaunch() {
        let rig = Rig(sources: [], select: [portA])
        rig.model.start()
        #expect(rig.engine.summaries().map(\.isOnline) == [false])
        rig.sources = [source(portA, "A")]
        rig.model.sourcesChanged()
        #expect(rig.engine.summaries().map(\.isOnline) == [true])
    }

    @Test("A selected port that comes back with a new ID keeps its settings and is monitored")
    func newID() async throws {
        let rig = Rig.running()
        rig.model.settings[portA].displayName = "TEO-5"
        rig.model.settings.mainClock = portA
        let new = PortID(rawValue: 7)
        rig.sources = [source(new, "A"), source(portB, "B")]
        rig.model.sourcesChanged()
        #expect(rig.model.settings.selectedPorts == [new, portB] && rig.model.settings.mainClock == new)
        #expect(rig.capture.connected == [new, portB])
        try await rig.send(cc(1, 1), to: new)
        #expect(rig.panel(new)?.name == "TEO-5" && rig.panel(portA) == nil)
        rig.model.saveSettings()
        #expect(rig.store.load()[new].displayName == "TEO-5")
    }

    @Test("A port of the same name on another device is not monitored in place of one that is away")
    func sameNameOtherDevice() {
        let new = PortID(rawValue: 7)
        let rig = Rig(sources: [source(portA, "Port 1", device: "A")], select: [portA])
        rig.model.settings[portA].displayName = "TEO-5"
        rig.model.start()
        rig.sources = [source(new, "Port 1", device: "B")]
        rig.model.sourcesChanged()
        #expect(rig.model.settings.selectedPorts == [portA] && rig.capture.connected == [portA])
        #expect(rig.model.portGroups.flatMap(\.ports).map(\.name) == ["Port 1"])
    }

    // MARK: Panels

    @Test("A panel appears with a message of an enabled kind; until then the port list shows activity")
    func panelNeedsEnabledKind() async throws {
        let rig = Rig.running { $0[portA].enabledKinds = [.notes] }
        try await rig.send(cc(74, 5))
        #expect(rig.model.panels.isEmpty && rig.model.activePorts == [portA])
        try await rig.send(noteOn(60))
        #expect(rig.model.panels.map(\.id) == [portA])
    }

    @Test("All kinds filtered: no panel but activity in the port list; enabling brings the history back")
    func allFiltered() async throws {
        let rig = Rig.running { $0[portA].enabledKinds = [] }
        try await rig.send(noteOn(60), noteOff(60), cc(74, 5), start)
        #expect(rig.model.panels.isEmpty && rig.model.activePorts == [portA])
        rig.model.settings[portA].enabledKinds = [.notes, .controllers]
        #expect(rig.model.panels.map(\.id) == [portA] && rig.panel()?.transport == nil)
        #expect(value(rig.section(one)) == 5)
        #expect(rig.section(one)?.roll?.spans(in: 0...rig.engine.now).map(\.note) == [60])
        #expect(rig.model.log(portA, limit: 10).map(\.message.kind) == [.controllers, .notes, .notes])
        rig.model.settings[portA].enabledKinds = []
        #expect(rig.model.panels.isEmpty)
    }

    @Test("Active Sensing makes no panel and no activity")
    func activeSensing() async throws {
        let rig = Rig.running()
        // In a minute, so that a lamp is lit however long this takes.
        let time = mach_absolute_time() + hostTime(60)
        try await rig.deliverSilently(0x10FE_0000, at: time)
        try await rig.deliver([(cc(1, 1), time)], to: portB)
        rig.model.refresh()
        #expect(rig.model.panels.map(\.id) == [portB] && rig.model.activePorts == [portB])
    }

    @Test("Panels are in the order they were first seen, and stay there")
    func panelOrder() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1), to: portB)
        try await rig.send(cc(1, 1))
        #expect(rig.model.panels.map(\.id) == [portB, portA])
        let panels = rig.model.panels
        try await rig.send(cc(1, 2))
        rig.model.settings[portB].isHidden = true
        rig.model.stop()
        rig.model.start()
        try await rig.send(cc(1, 3))
        #expect(zip(rig.model.panels, panels).allSatisfy { $0 === $1 } && rig.model.panels.count == 2)
    }

    @Test("A hidden panel stays in the model, with its lamp")
    func hiddenPanel() async throws {
        let rig = Rig.running { $0[portA].isHidden = true }
        try await rig.send(cc(74, 5))
        #expect(rig.panel()?.settings.isHidden == true && rig.panel()?.isActive == true)
        try await Task.sleep(for: .milliseconds(250))
        rig.model.refresh()
        #expect(rig.panel()?.isActive == false && rig.section(one)?.isActive == false && rig.model.activePorts.isEmpty)
    }

    @Test("A clock lights a port's lamp in the list, and not the one of its strip; nor do filtered messages")
    func stripLamp() async throws {
        let rig = Rig.running {
            $0[portA].isHidden = true
            $0[portA].enabledKinds.remove(.notes)
        }
        try await rig.send(cc(74, 5))
        try await Task.sleep(for: .milliseconds(250))
        try await rig.sendClock()
        #expect(rig.model.activePorts == [portA] && rig.panel()?.isActive == false && rig.panel()?.lampValue == "Quiet")
        try await rig.send(noteOn(60))
        #expect(rig.model.activePorts == [portA] && rig.panel()?.isActive == false)
        try await rig.send(0x10FA_0000)
        #expect(rig.panel()?.isActive == true && rig.panel()?.lampValue == "Receiving")
    }

    @Test("Deselecting a port removes its panel, also while stopped", arguments: [true, false])
    func deselect(isRunning: Bool) async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5))
        try await rig.send(cc(74, 5), to: portB)
        if !isRunning { rig.model.stop() }
        rig.model.setSelected([portA], false)
        #expect(rig.model.panels.map(\.id) == [portB] && rig.model.settings.selectedPorts == [portB])
        if isRunning { #expect(rig.capture.connected == [portB]) }
        rig.model.setSelected([portA, portB], true)
        #expect(rig.model.settings.selectedPorts == [portA, portB])
    }

    @Test("Only the ports whose version changed are rebuilt")
    func rebuildsChangedOnly() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5))
        try await rig.send(cc(74, 5), to: portB)
        let a = try #require(rig.panel()), b = try #require(rig.panel(portB))
        let before = (a.rebuilds, b.rebuilds)
        for _ in 0..<5 { rig.model.refresh() }
        #expect((a.rebuilds, b.rebuilds) == before)
        try await rig.send(cc(74, 6))
        #expect((a.rebuilds, b.rebuilds) == (before.0 + 1, before.1))
        rig.model.settings[portB].enabledKinds.remove(.notes)
        #expect((a.rebuilds, b.rebuilds) == (before.0 + 1, before.1 + 1))
        rig.model.settings.followActivity = true
        #expect((a.rebuilds, b.rebuilds) == (before.0 + 1, before.1 + 1))
    }

    @Test("A section that did not change is not announced as changed")
    func noNeedlessChanges() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5), cc(74, 5, channel: 1))
        try await Task.sleep(for: .milliseconds(200))
        rig.model.refresh()
        let section = try #require(rig.section(two)), panel = try #require(rig.panel())
        nonisolated(unsafe) var changes = 0
        withObservationTracking {
            _ = (section.content, section.settings, section.isActive, section.isHidden)
            _ = (panel.sections, panel.name, panel.clock, panel.transport, panel.isOnline, panel.lost, panel.linkFailed)
            _ = (rig.model.panels, rig.model.portGroups, rig.model.gridPort, rig.model.clockPorts, rig.model.isRunning)
        } onChange: { changes += 1 }
        try await rig.send(cc(74, 6))
        #expect(changes == 0 && value(rig.section(one)) == 6)
        // Neither does what the filter hides.
        rig.model.settings[portA].enabledKinds.remove(.pitchBend)
        try await rig.send(0x20E1_0040)
        try await Task.sleep(for: .milliseconds(200))
        rig.model.refresh()
        let content = try #require(rig.section(two)).content
        nonisolated(unsafe) var contentChanges = 0
        withObservationTracking { _ = section.content } onChange: { contentChanges += 1 }
        try await rig.send(0x20E1_0041)
        #expect(contentChanges == 0 && rig.section(two)?.content == content)
        try await rig.send(cc(74, 7, channel: 1))
        #expect(contentChanges == 1)
    }

    // MARK: Sections

    @Test("A channel section needs an enabled kind")
    func sectionFilter() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), cc(74, 5, channel: 1))
        #expect(rig.panel()?.sections.map(\.id) == [all, one, two])
        rig.model.settings[portA].enabledKinds = [.controllers]
        #expect(rig.panel()?.sections.map(\.id) == [all, two])
        // One channel is left, so All hides by itself again.
        #expect(rig.section(all)?.isHidden == true)
        rig.model.settings[portA].enabledKinds = [.notes, .controllers]
        #expect(rig.panel()?.sections.map(\.id) == [all, one, two])
        #expect(rig.section(one)?.content.keys.map(\.note) == [60])
    }

    @Test("All is hidden with one channel and shown with the second; channels arrive shown")
    func allAutomatic() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5))
        #expect(rig.section(all)?.isHidden == true && rig.section(one)?.isHidden == false)
        try await rig.send(cc(74, 5, channel: 1))
        #expect(rig.section(all)?.isHidden == false && rig.section(two)?.isHidden == false)
    }

    @Test("All stays as the user set it", arguments: [true, false])
    func allByUser(isHidden: Bool) async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5))
        rig.model.settings[portA][all].isHidden = isHidden
        #expect(rig.section(all)?.isHidden == isHidden)
        try await rig.send(cc(74, 5, channel: 1))
        #expect(rig.section(all)?.isHidden == isHidden)
    }

    @Test("Hiding a channel hides only it")
    func hideChannel() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5), cc(74, 6, channel: 1))
        rig.model.settings[portA][one].isHidden = true
        #expect(rig.panel()?.sections.map(\.isHidden) == [false, true, false])
        try await rig.send(cc(74, 7))
        #expect(value(rig.section(one)) == 7 && rig.section(one)?.isActive == true)
    }

    // MARK: Mute

    @Test("A muted channel keeps its last values, All and the others go on, and unmute is right at once")
    func muteChannel() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), cc(74, 5), cc(74, 5, channel: 1))
        rig.model.settings[portA][one].isMuted = true
        let frozen = try #require(rig.section(one)).content
        #expect(frozen.keys.map(\.note) == [60])
        try await rig.send(noteOff(60), noteOn(64), cc(74, 9), cc(74, 10, channel: 1))
        #expect(rig.section(one)?.content == frozen && rig.section(one)?.isActive == false)
        #expect(rig.section(all)?.content.keys.map(\.note) == [64])
        #expect(rig.section(all)?.content.knobs.map(\.value.raw) == [9, 10])
        #expect(value(rig.section(two)) == 10)
        rig.model.settings[portA][one].isMuted = false
        #expect(rig.section(one)?.content.keys.map(\.note) == [64] && value(rig.section(one)) == 9)
    }

    @Test("Unmute shows also what no refresh has seen yet")
    func unmuteIsFresh() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5))
        rig.model.settings[portA].isMuted = true
        try await rig.deliver([(cc(74, 9), mach_absolute_time())])
        rig.model.settings[portA].isMuted = false
        #expect(value(rig.section(one)) == 9)
    }

    @Test("Nothing in a muted panel changes, capture goes on, and unmute is right at once")
    func mutePanel() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), cc(74, 5), start)
        try await rig.sendClock()
        rig.model.settings[portA].isMuted = true
        let panel = try #require(rig.panel())
        let before = (panel.sections.map(\.content), panel.transport, panel.clock?.bpm, rig.model.log(portA, limit: 99).map(\.id))
        #expect(before.1?.state == .playing && before.2 == 120)
        try await rig.send(cc(74, 9), cc(74, 9, channel: 1), noteOff(60), 0x10FC_0000)
        try await Task.sleep(for: .milliseconds(1100))
        rig.model.refresh()
        #expect(panel.sections.map(\.content) == before.0 && panel.transport == before.1)
        #expect(panel.clock?.bpm == 120 && panel.clock?.isRunning == true && panel.clock?.isOnBeat == false)
        #expect(rig.model.log(portA, limit: 99).map(\.id) == before.3 && !panel.isActive)
        rig.model.settings[portA].isMuted = false
        #expect(panel.sections.map(\.id) == [all, one, two] && value(rig.section(one)) == 9)
        #expect(panel.transport?.state == .stopped && panel.clock?.isRunning == false)
        #expect(rig.section(one)?.content.keys.isEmpty == true)
        #expect(rig.model.log(portA, limit: 99).count == before.3.count + 4)
    }

    @Test("The activity of a muted port shows in the port list, and its losses and dimming on the panel")
    func mutedStatus() async throws {
        let rig = Rig.running { $0[portA].isMuted = true }
        try await rig.send(cc(74, 5))
        #expect(rig.model.activePorts == [portA] && rig.panel()?.isActive == false)
        rig.sources = [source(portB, "B")]
        rig.model.sourcesChanged()
        #expect(rig.panel()?.isOnline == false && rig.panel()?.lost == 0)
        // Faster than the engine looks.
        let ring = try #require(rig.capture.ring(portA))
        for _ in 0..<100_000 where ring.lost == 0 {
            _ = ring.push(RawPacket(timestamp: mach_absolute_time(), wordCount: 1, words: (cc(1, 1), 0, 0, 0)))
        }
        try await Task.sleep(for: .milliseconds(50))
        rig.model.refresh()
        #expect(ring.lost > 0 && rig.panel()?.lost == ring.lost)
    }

    @Test("The log of a muted panel does not go past the mute when it is paged")
    func mutedLogPages() async throws {
        let rig = Rig.running()
        for n: UInt32 in 0..<4 { try await rig.send(cc(74, n)) }
        rig.model.settings[portA].isMuted = true
        try await rig.send(cc(74, 9))
        let page = rig.model.log(portA, limit: 2)
        #expect(page.map(\.id) == [3, 2])
        #expect(rig.model.log(portA, limit: 2, before: page.last?.id).map(\.id) == [1, 0])
        #expect(rig.model.log(portA, limit: 2, before: 99).map(\.id) == [3, 2])
    }

    @Test("The filter works in a muted panel, on what it shows")
    func filterMuted() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), cc(74, 5))
        rig.model.settings[portA].isMuted = true
        try await rig.send(cc(74, 9), noteOff(60))
        rig.model.settings[portA].enabledKinds.remove(.notes)
        #expect(rig.section(one)?.content.keys.isEmpty == true && value(rig.section(one)) == 5)
        rig.model.settings[portA].enabledKinds = []
        #expect(rig.panel() == nil)
        rig.model.settings[portA].enabledKinds = Set(MessageKind.allCases)
        #expect(rig.section(one)?.content.keys.map(\.note) == [60] && value(rig.section(one)) == 5)
    }

    @Test("A muted section keeps its values while the filter has it away")
    func filterMutedSection() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5), noteOn(60, channel: 1))
        rig.model.settings[portA][one].isMuted = true
        rig.model.settings[portA].enabledKinds = [.notes]
        try await rig.send(cc(74, 9))
        #expect(rig.section(one) == nil)
        rig.model.settings[portA].enabledKinds = [.notes, .controllers]
        #expect(value(rig.section(one)) == 5)
    }

    @Test("A section muted in a muted panel stays as it was shown when the panel is unmuted")
    func nestedMute() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 5))
        rig.model.settings[portA].isMuted = true
        try await rig.send(cc(74, 9))
        rig.model.settings[portA][one].isMuted = true
        rig.model.settings[portA].isMuted = false
        #expect(value(rig.section(one)) == 5 && value(rig.section(all)) == 9)
        rig.model.settings[portA][one].isMuted = false
        #expect(value(rig.section(one)) == 9)
    }

    @Test("What was muted before its first message, or before a reset, shows nothing until it is unmuted")
    func mutedFromStart() async throws {
        let rig = Rig.running { $0[portA].isMuted = true }
        try await rig.send(noteOn(60))
        #expect(rig.panel()?.sections.map(\.id) == [all] && rig.section(all)?.content.keys.isEmpty == true)
        #expect(rig.model.log(portA, limit: 9).isEmpty)
        rig.model.settings[portA].isMuted = false
        #expect(rig.section(one)?.content.keys.map(\.note) == [60])

        rig.model.settings[portA].isMuted = true
        rig.model.reset()
        try await rig.send(cc(74, 1))
        #expect(rig.panel()?.sections.map(\.id) == [all])
        rig.model.settings[portA].isMuted = false
        #expect(rig.section(one)?.content.keys.isEmpty == true && value(rig.section(one)) == 1)

        rig.model.settings[portB][one].isMuted = true
        try await rig.send(cc(74, 3), to: portB)
        #expect(value(rig.section(one, portB)) == nil && value(rig.section(all, portB)) == 3)
    }

    // MARK: Time, clock and grid

    @Test("The roll's time runs, stands still when muted, and stops with the engine")
    func displayTime() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), noteOn(60, channel: 1))
        let live = try #require(rig.section(all)), muted = try #require(rig.section(one))
        rig.model.settings[portA][one].isMuted = true
        let first = rig.model.displayTime(live).now, frozen = rig.model.displayTime(muted).now
        try await Task.sleep(for: .milliseconds(10))
        rig.model.refresh()
        #expect(rig.model.displayTime(live).now > first && rig.model.displayTime(muted).now == frozen)
        #expect(frozen <= first && frozen > first - 1)
        rig.model.stop()
        let stopped = rig.model.displayTime(live).now
        #expect(stopped == rig.engine.now)
        try await Task.sleep(for: .milliseconds(5))
        #expect(rig.model.displayTime(live).now == stopped && rig.model.displayTime(muted).now == frozen)
        // The muted roll still holds the note.
        #expect(muted.roll?.spans(in: 0...stopped).map(\.end) == [nil])
        #expect(live.roll?.spans(in: 0...stopped).map(\.end) == [stopped, stopped])
    }

    @Test("The panel shows its clock, without any refresh of the state it goes dark after 1 s")
    func clockLamp() async throws {
        let rig = Rig.running()
        try await rig.sendClock()
        #expect(rig.panel()?.clock == ClockDisplay(bpm: 120, isRunning: true, isOnBeat: true))
        let rebuilds = rig.panel()?.rebuilds
        try await Task.sleep(for: .milliseconds(1100))
        rig.model.refresh()
        #expect(rig.panel()?.clock == ClockDisplay(bpm: nil, isRunning: false, isOnBeat: false))
        #expect(rig.panel()?.rebuilds == rebuilds)
        #expect(rig.panel()?.sections.map(\.id) == [all])
    }

    @Test("After stop the clock stands as it was, without blinking")
    func clockStopped() async throws {
        let rig = Rig.running()
        try await rig.sendClock()
        rig.model.stop()
        #expect(rig.panel()?.clock == ClockDisplay(bpm: 120, isRunning: true, isOnBeat: false))
    }

    @Test("The main clock is the first port with a clock, unless the user chose one")
    func mainClock() async throws {
        let rig = Rig.running()
        let grid = { rig.model.displayTime(rig.section(all, portB)!).grid }
        try await rig.send(cc(1, 1))
        try await rig.send(cc(1, 1), to: portB)
        #expect(rig.model.gridPort == nil && grid() == nil && rig.model.clockPorts.isEmpty)
        try await rig.sendClock(to: portB)
        #expect(rig.model.gridPort == portB && rig.model.clockPorts == [portB])
        try await rig.sendClock()
        #expect(rig.model.gridPort == portA && rig.model.clockPorts == [portA, portB])
        #expect(grid()?.bpm(now: rig.engine.now) == rig.engine.read(portA) { $0.clock.bpm(now: rig.engine.now) })
        rig.model.settings.mainClock = portB
        #expect(rig.model.gridPort == portB && grid() != nil)
        rig.sources = [source(portA, "A")]
        rig.model.sourcesChanged()
        #expect(rig.model.gridPort == nil && grid() == nil)
        rig.model.settings.mainClock = nil
        #expect(rig.model.gridPort == portA)
        rig.model.settings.mainClock = portB
        rig.model.setSelected([portB], false)
        #expect(rig.model.gridPort == nil)
    }

    @Test("A main clock that stopped ticking falls back to seconds and returns; a muted roll keeps its grid")
    func lostMainClock() async throws {
        let rig = Rig.running { $0.mainClock = portB }
        try await rig.sendClock()
        try await rig.sendClock(to: portB)
        try await rig.send(noteOn(60))
        rig.model.settings[portA][one].isMuted = true
        let live = try #require(rig.section(all)), muted = try #require(rig.section(one))
        #expect(rig.model.displayTime(live).grid != nil)
        try await Task.sleep(for: .milliseconds(1100))
        try await rig.sendClock()
        #expect(rig.model.gridPort == nil && rig.model.displayTime(live).grid == nil)
        #expect(rig.model.displayTime(muted).grid != nil)
        try await rig.sendClock(to: portB)
        #expect(rig.model.gridPort == portB && rig.model.displayTime(live).grid != nil)
    }

    @Test("The clock of a filtered or muted port still makes the grid")
    func filteredClock() async throws {
        let rig = Rig.running {
            $0[portA].enabledKinds = []
            $0[portB].isMuted = true
        }
        try await rig.sendClock()
        #expect(rig.model.gridPort == portA && rig.model.panels.isEmpty)
        rig.model.settings.mainClock = portB
        try await rig.sendClock(to: portB)
        #expect(rig.model.gridPort == portB && rig.panel(portB)?.clock == nil)
    }

    // MARK: Log, settings

    @Test("The log has the enabled kinds, and the raw messages of a composed line")
    func log() async throws {
        let rig = Rig.running { $0[portA].enabledKinds = [.controllers, .other] }
        try await rig.send(noteOn(60), cc(99, 1), cc(98, 2), cc(6, 3), tuneRequest)
        let log = rig.model.log(portA, limit: 10)
        #expect(log.map(\.message.kind) == [.other, .controllers])
        let raw = rig.model.logEntries(portA, ids: log[1].rawIDs + [999])
        let numbers = raw.compactMap { entry -> UInt8? in
            if case .controller(_, let number, _) = entry.raw { number } else { nil }
        }
        #expect(numbers == [99, 98, 6])
        #expect(rig.model.log(PortID(rawValue: 77), limit: 10).isEmpty)
    }

    @Test("What is set is saved, and the port's name comes from the source without one")
    func saved() async throws {
        let rig = Rig.running()
        try await rig.send(cc(74, 1))
        #expect(rig.panel()?.name == "A")
        rig.sources = [source(portA, "A2"), source(portB, "B")]
        rig.model.sourcesChanged()
        #expect(rig.panel()?.name == "A2")
        rig.model.settings[portA].displayName = "Mine"
        rig.model.settings[portA][one].window = 99
        #expect(rig.panel()?.name == "Mine" && rig.section(one)?.settings.window == 32)
        rig.model.saveSettings()
        #expect(rig.store.load() == rig.model.settings)
    }
}
