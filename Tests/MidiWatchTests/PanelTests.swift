import Foundation
import MidiWatchCore
import Testing
@testable import MidiWatch

/// What the panels show and do.
@Suite("Panel", .serialized)
@MainActor
struct PanelTests {

    private let all = SectionID.all, one = SectionID.channel(channel(0)), two = SectionID.channel(channel(1))
    private let knob = KnobKey(channel: channel(0), control: .cc(74))

    private func noteOnGroup2(_ note: UInt32) -> UInt32 { noteOn(note) | 1 << 24 }

    /// A note of 1 s that began `ago` seconds ago; the rest of the time nothing happens.
    private func sendNote(_ rig: Rig, ago: Double) async throws {
        let now = mach_absolute_time()
        try await rig.deliver([(noteOn(60), now - hostTime(ago)), (noteOff(60), now - hostTime(ago - 1))])
        rig.model.refresh()
    }

    private func section(_ rig: Rig, _ id: SectionID? = nil) throws -> SectionModel { try #require(rig.section(id ?? one)) }

    // MARK: Rolls

    @Test("A roll gets what is set, and its keys; a closed one lies")
    func rollInputs() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][one] = SectionSettings(rollOpen: true, view: .leftToRight, window: 16, range: .full88)
        try await rig.send(noteOn(60))
        let panel = try #require(rig.panel()), section = try section(rig)
        var inputs = rig.model.rollInputs(section, of: panel)
        #expect(inputs.isRollOpen && inputs.orientation == .leftToRight && inputs.window == 16 && inputs.keyRange == 21...108)
        #expect(inputs.keys.map(\.note) == [60] && inputs.source != nil && inputs.isLive && inputs.dim == 1)
        rig.model.settings[portA][one].rollOpen = false
        rig.model.settings[portA][one].range = .automatic
        inputs = rig.model.rollInputs(section, of: panel)
        #expect(!inputs.isRollOpen && inputs.orientation == .rising && inputs.keyRange == 60...83)
    }

    @Test("A muted section, a muted panel and an offline one are dim; the muted ones are not live")
    func dim() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60))
        let panel = try #require(rig.panel()), section = try section(rig)
        rig.model.settings[portA][one].isMuted = true
        #expect(rig.model.rollInputs(section, of: panel).dim == Theme.dimmed && !rig.model.rollInputs(section, of: panel).isLive)
        rig.model.settings[portA][one].isMuted = false
        rig.model.settings[portA].isMuted = true
        #expect(rig.model.rollInputs(section, of: panel).dim == Theme.dimmed && !rig.model.rollInputs(section, of: panel).isLive)
        rig.model.settings[portA].isMuted = false
        #expect(rig.model.rollInputs(section, of: panel).dim == 1 && rig.model.rollInputs(section, of: panel).isLive)
        rig.sources = [source(portB, "B")]
        rig.model.sourcesChanged()
        #expect(rig.model.rollInputs(section, of: panel).dim == Theme.dimmed && rig.model.rollInputs(section, of: panel).isLive)
        rig.model.stop()
        #expect(!rig.model.rollInputs(section, of: panel).isLive)
    }

    @Test("A live roll cannot be scrolled back")
    func liveRoll() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][one].rollOpen = true
        try await sendNote(rig, ago: 100)
        let section = try section(rig)
        section.scroll(to: 10)
        #expect(section.scrollLimit == 0 && section.scrollBack == 0)
    }

    @Test("After Stop a roll scrolls back within the kept messages, and live again it is at its end")
    func scrollBack() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][one].rollOpen = true
        try await sendNote(rig, ago: 100)
        rig.model.stop()
        let panel = try #require(rig.panel()), section = try section(rig)
        // The window is 8 s.
        #expect(abs(section.scrollLimit - 92) < 1)
        section.scroll(to: 1000)
        #expect(section.scrollBack == section.scrollLimit)
        section.scroll(to: -5)
        #expect(section.scrollBack == 0)
        section.scroll(to: 50)
        let inputs = rig.model.rollInputs(section, of: panel)
        #expect(inputs.scrollBack == 50 && inputs.shownNow == inputs.now - 50)
        rig.model.start()
        #expect(section.scrollBack == 0 && section.scrollLimit == 0)
        #expect(rig.model.rollInputs(section, of: panel).scrollBack == 0)
    }

    @Test("A wider window takes the roll back into the kept messages")
    func scrollBackWindow() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][one].rollOpen = true
        try await sendNote(rig, ago: 100)
        rig.model.stop()
        let section = try section(rig)
        section.scroll(to: 1000)
        let before = section.scrollBack
        rig.model.settings[portA][one].window = 32
        #expect(abs(before - section.scrollBack - 24) < 0.001 && section.scrollBack == section.scrollLimit)
    }

    @Test("A muted roll scrolls back; its lit keys belong to its end, and go meanwhile; unmuted it is at its end")
    func scrollBackMuted() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][one].rollOpen = true
        try await sendNote(rig, ago: 100)
        try await rig.send(noteOn(62))
        rig.model.settings[portA][one].isMuted = true
        let panel = try #require(rig.panel()), section = try section(rig)
        #expect(rig.model.rollInputs(section, of: panel).keys.map(\.note) == [62])
        section.scroll(to: 10)
        #expect(section.scrollBack == 10 && rig.model.rollInputs(section, of: panel).keys.isEmpty)
        let limit = section.scrollLimit
        try await Task.sleep(for: .milliseconds(20))
        rig.model.refresh()
        #expect(section.scrollBack == 10 && section.scrollLimit == limit, "time stands still")
        // A keyboard alone shows the end.
        rig.model.settings[portA][one].rollOpen = false
        #expect(rig.model.rollInputs(section, of: panel).keys.map(\.note) == [62])
        rig.model.settings[portA][one].rollOpen = true
        #expect(rig.model.rollInputs(section, of: panel).keys.isEmpty)
        rig.model.settings[portA][one].isMuted = false
        #expect(section.scrollBack == 0)
    }

    @Test("What was muted before its first message has nothing to scroll back to")
    func scrollBackEmpty() async throws {
        let rig = Rig.running { $0[portA][.channel(channel(0))].isMuted = true }
        try await sendNote(rig, ago: 100)
        #expect(try section(rig).scrollLimit == 0)
    }

    // MARK: Sections

    @Test("Groups are shown only when the port uses more than one")
    func groups() async throws {
        let rig = Rig.running()
        try await rig.send(noteOnGroup2(60))
        #expect(rig.panel()?.showsGroups == false)
        try await rig.send(noteOn(60))
        #expect(rig.panel()?.showsGroups == true)
        #expect(rig.panel()?.channels == [channel(0), ChannelKey(group: 1, channel: 0)])
    }

    @Test("The parts of a section's content are those of the content")
    func parts() async throws {
        let rig = Rig.running()
        try await rig.send(noteOn(60), cc(74, 5), cc(1, 2), 0x20E0_0048)
        let section = try section(rig)
        #expect(section.hasNotes && section.playedNotes == 60...60 && section.lastMovedKnob?.control == .cc(1))
        #expect(section.knobs == section.content.knobs && section.indicators == section.content.indicators)
        #expect(section.indicators.map { $0.pitchBend.map(Formatting.pitchBend) } == ["+1024"])
        rig.model.settings[portA].enabledKinds = [.program, .controllers]
        #expect(!section.hasNotes && section.playedNotes == nil && section.indicators.isEmpty && section.knobs.count == 2)
    }

    @Test("A panel has a status only when there is something to say")
    func status() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let panel = try #require(rig.panel())
        #expect(!panel.hasStatus)
        rig.model.settings[portA].isMuted = true
        #expect(panel.hasStatus)
        rig.model.settings[portA].isMuted = false
        rig.sources = []
        rig.model.sourcesChanged()
        #expect(panel.hasStatus)
        rig.sources = [source(portA, "A")]
        rig.model.sourcesChanged()
        #expect(!panel.hasStatus)
        try await rig.overflow()
        #expect(panel.hasStatus && panel.lost > 0)
        rig.model.settings[portA].isMuted = true
        #expect(panel.spokenStatus == "Quiet, Muted, \(Formatting.lost(panel.lost))")
    }

    @Test("Clock and transport are spoken")
    func spoken() {
        #expect(ClockDisplay(bpm: 120, isRunning: true, isOnBeat: true).spoken == "Running, 120.0 BPM")
        #expect(ClockDisplay(bpm: nil, isRunning: true, isOnBeat: false).spoken == "Running")
        #expect(ClockDisplay(bpm: nil, isRunning: false, isOnBeat: false).spoken == "Not running")
    }

    @Test("Transport is spoken with its position")
    func spokenTransport() async throws {
        let rig = Rig.running()
        try await rig.send(0x10FA_0000)
        #expect(rig.panel()?.transport?.spoken == "Playing, bar 1, beat 1")
        try await rig.send(0x10FC_0000)
        #expect(rig.panel()?.transport?.spoken == "Stopped, bar 1, beat 1")
    }

    // MARK: Knob names

    @Test("A knob has the user's name, or the standard one; emptied, or the same as that, it is the standard one's")
    func knobNames() {
        let rig = Rig()
        #expect(rig.model.name(of: knob, on: portA) == "Brightness")
        rig.model.rename(knob, on: portA, to: " Cutoff ")
        #expect(rig.model.name(of: knob, on: portA) == "Cutoff" && rig.model.name(of: knob, on: portB) == "Brightness")
        rig.model.rename(knob, on: portA, to: "Brightness")
        #expect(rig.model.settings[portA][knob] == nil)
        rig.model.rename(knob, on: portA, to: "Cutoff")
        rig.model.rename(knob, on: portA, to: " ")
        #expect(rig.model.settings[portA][knob] == nil)
        #expect(rig.model.name(of: KnobKey(channel: channel(0), control: .parameter(.nrpn(74))), on: portA) == nil)
    }

    @Test("A rename is taken when it is committed, when another begins, and at quit; not when cancelled")
    func knobRename() {
        let rig = Rig()
        let other = KnobKey(channel: channel(0), control: .cc(1))
        rig.model.beginRename(knob, in: one, on: portA)
        #expect(rig.model.knobRenaming?.text == "Brightness")
        rig.model.knobRenaming?.text = "Cutoff"
        rig.model.commitKnobRename(other, in: one, on: portA)
        #expect(rig.model.settings[portA][knob] == nil, "not the one that is renamed")
        rig.model.commitKnobRename(knob, in: all, on: portA)
        #expect(rig.model.settings[portA][knob] == nil, "the field of another section")
        rig.model.beginRename(other, in: one, on: portA)
        #expect(rig.model.settings[portA][knob] == "Cutoff")
        rig.model.knobRenaming?.text = "Wheel"
        rig.model.cancelKnobRename()
        rig.model.commitKnobRename(other, in: one, on: portA)
        #expect(rig.model.settings[portA][other] == nil && rig.model.knobRenaming == nil)
        rig.model.beginRename(other, in: all, on: portA)
        rig.model.knobRenaming?.text = "Wheel"
        rig.model.saveSettings()
        #expect(rig.store.load()[portA][other] == "Wheel" && rig.store.load()[portA][knob] == "Cutoff")
    }

    // MARK: The log

    private func ids(_ log: LogModel) -> [Int] { log.pager.rows.map(\.id) }

    @Test("The log's version changes with an entry and with the filter, not with the clock")
    func logVersion() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let panel = try #require(rig.panel())
        let first = panel.logVersion
        try await rig.sendClock()
        #expect(panel.logVersion == first)
        try await rig.send(cc(1, 2))
        #expect(panel.logVersion != first)
        let second = panel.logVersion
        rig.model.settings[portA].enabledKinds = [.controllers]
        #expect(panel.logVersion != second)
    }

    @Test("The log's version stands still while the panel is muted")
    func mutedLogVersion() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let panel = try #require(rig.panel())
        rig.model.settings[portA].isMuted = true
        let muted = panel.logVersion
        try await rig.send(cc(1, 2))
        #expect(panel.logVersion == muted)
        rig.model.settings[portA].isMuted = false
        #expect(panel.logVersion != muted)
    }

    @Test("The log asks at once, then at most every 0.1 s, and ends with the newest")
    func logQueries() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        log.versionChanged()
        #expect(ids(log) == [0])
        try await rig.send(cc(1, 2))
        log.versionChanged()
        #expect(ids(log) == [0], "too early")
        try await Task.sleep(for: .seconds(3 * LogModel.interval))
        #expect(ids(log) == [0, 1])
        try await rig.send(cc(1, 3))
        log.versionChanged()
        #expect(ids(log) == [0, 1, 2], "the wait is over")
    }

    @Test("A muted log does not grow, and is right after unmute")
    func mutedLog() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        log.versionChanged()
        rig.model.settings[portA].isMuted = true
        try await rig.send(cc(1, 2))
        log.versionChanged()
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
        #expect(ids(log) == [0])
        rig.model.settings[portA].isMuted = false
        log.versionChanged()
        #expect(ids(log) == [0, 1])
    }

    @Test("A composed line shows its raw messages and hides them again")
    func expand() async throws {
        let rig = Rig.running()
        try await rig.send(cc(99, 0), cc(98, 123), cc(6, 3))
        let log = LogModel(try #require(rig.panel()), rig.model)
        log.versionChanged()
        let line = try #require(log.pager.rows.first)
        #expect(log.pager.rows.count == 1 && Formatting.log(line).message == "NRPN 123")
        log.toggle(line)
        #expect(log.expanded[line.id]?.map { Formatting.log($0, raw: true).message } == ["CC 99", "CC 98", "CC 6"])
        log.toggle(line)
        #expect(log.expanded[line.id] == nil)
    }

    @Test("Scrolling up and back pauses and resumes following")
    func logScroll() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        log.versionChanged()
        let end = LogScroll(offset: 100, contentHeight: 280, height: 180), up = LogScroll(offset: 50, contentHeight: 280, height: 180)
        log.scrolled(to: up)
        #expect(!log.pager.isFollowing)
        log.scrolled(to: end)
        #expect(log.pager.isFollowing)
    }

    @Test("An entry has the time of day it arrived at")
    func date() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let entry = try #require(rig.model.log(portA, limit: 1).first)
        let date = try #require(rig.model.date(of: entry.time))
        #expect(abs(date.timeIntervalSinceNow) < 5)
    }

    @Test("The log and whether it is open are the port's")
    func logOpen() {
        let rig = Rig()
        rig.model.settings[portA].isLogOpen = true
        rig.model.saveSettings()
        #expect(rig.store.load()[portA].isLogOpen && !rig.store.load()[portB].isLogOpen)
    }
}
