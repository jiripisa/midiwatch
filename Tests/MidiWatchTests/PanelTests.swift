import Foundation
import MidiWatchCore
import MidiWatchLayout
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
        #expect(inputs.isRollOpen && inputs.orientation == .leftToRight && inputs.window == 16 && inputs.range == .fixed(21...108))
        #expect(inputs.keys.map(\.note) == [60] && inputs.source != nil && inputs.isLive && inputs.dim == 1)
        rig.model.settings[portA][one].rollOpen = false
        rig.model.settings[portA][one].range = .automatic
        inputs = rig.model.rollInputs(section, of: panel)
        #expect(!inputs.isRollOpen && inputs.frames(size: CGSize(width: 400, height: 100)).orientation == .rising)
        #expect(inputs.range == .automatic(PlayedOctaves(60...60)))
        // In the order they were played in.
        try await rig.send(noteOn(50), noteOff(50))
        try await rig.send(noteOn(90))
        var played = PlayedOctaves(60...60)
        played.add(50...60)
        played.add(50...90)
        #expect(rig.model.rollInputs(section, of: panel).range == .automatic(played))
        rig.model.settings[portA][one].range = .full88
        #expect(section.range == .fixed(21...108), "the notes do not matter")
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

    @Test("Scrolled back while stopped, an unmute goes to the end: that is another time")
    func scrollBackUnmuteStopped() async throws {
        let rig = Rig.running()
        rig.model.settings[portA][one].rollOpen = true
        try await sendNote(rig, ago: 100)
        rig.model.settings[portA][one].isMuted = true
        try await Task.sleep(for: .milliseconds(50))
        rig.model.stop()
        let section = try section(rig)
        section.scroll(to: 10)
        rig.model.refresh()
        #expect(section.scrollBack == 10)
        rig.model.settings[portA][one].isMuted = false
        #expect(section.scrollBack == 0)
        // A mute while stopped shows the same.
        section.scroll(to: 10)
        rig.model.settings[portA][one].isMuted = true
        #expect(section.scrollBack == 10)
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
        #expect(section.hasNotes && section.playedOctaves == PlayedOctaves(60...60) && section.lastMovedKnob?.control == .cc(1))
        #expect(section.knobs == section.content.knobs && section.indicators == section.content.indicators)
        #expect(section.indicators.map { $0.pitchBend.map(Formatting.pitchBend) } == ["+1024"])
        rig.model.settings[portA].enabledKinds = [.program, .controllers]
        #expect(!section.hasNotes && section.playedOctaves == PlayedOctaves() && section.indicators.isEmpty && section.knobs.count == 2)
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

    @Test("A strip of an offline port says so")
    func spokenStrip() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let panel = try #require(rig.panel()), section = try section(rig, all)
        #expect(section.spokenStatus(of: panel) == "Receiving")
        rig.model.stop()
        #expect(section.spokenStatus(of: panel) == "Quiet")
        rig.sources = []
        rig.model.sourcesChanged()
        #expect(section.spokenStatus(of: panel) == "Offline")
        rig.model.settings[portA][all].isMuted = true
        #expect(section.spokenStatus(of: panel) == "Offline, Muted")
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

    @Test("The log keeps up by itself, asking at most every 0.1 s, and ends with the newest")
    func logQueries() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        #expect(ids(log) == [0] && !log.isEmpty && log.queries == 1)
        for value in 0..<10 as Range<UInt32> { try await rig.send(cc(1, value)) }
        try await Task.sleep(for: .seconds(3 * LogModel.interval))
        #expect(ids(log) == Array(0...10))
        #expect(log.queries <= 4)
        let queries = log.queries
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
        #expect(log.queries == queries, "nothing came")
        try await rig.send(cc(1, 3))
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
        #expect(ids(log) == Array(0...11))
    }

    @Test("A log that is closed asks for nothing")
    func closedLog() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        weak var log: LogModel?
        do {
            let open = LogModel(try #require(rig.panel()), rig.model)
            log = open
        }
        #expect(log == nil)
        try await rig.send(cc(1, 2))
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
    }

    @Test("A muted log does not grow, and is right after unmute")
    func mutedLog() async throws {
        let rig = Rig.running()
        try await rig.send(cc(99, 0), cc(98, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        rig.model.settings[portA].isMuted = true
        try await rig.send(cc(6, 2))
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
        #expect(ids(log) == [0, 1])
        rig.model.settings[portA].isMuted = false
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
        #expect(ids(log) == [2])
    }

    @Test("While held the log stays, then it catches up")
    func heldLog() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        log.hold()
        try await rig.send(cc(1, 2))
        try await Task.sleep(for: .seconds(2 * LogModel.interval))
        #expect(ids(log) == [0])
        log.release()
        #expect(ids(log) == [0, 1])
    }

    @Test("Copy gives the whole message with F0 and F7, also of one that was dropped but is shown whole")
    func copySysEx() async throws {
        let rig = Rig.running()
        // 78 bytes of content in 13 packets.
        for index in 0..<13 as Range<UInt32> {
            let status: UInt32 = index == 0 ? 1 : index == 12 ? 3 : 2
            _ = rig.capture.ring(portA)?.push(RawPacket(
                timestamp: mach_absolute_time(), wordCount: 2, words: (0x3006_0000 | status << 20 | index, 0x0102_0304, 0, 0)
            ))
        }
        try await rig.send(0x10FA_0000)
        let log = LogModel(try #require(rig.panel()), rig.model)
        var copied: [String] = []
        log.copyText = { copied.append($0) }
        let entry = try #require(log.pager.rows.first)
        log.copySysEx(entry.id)
        #expect(copied.map { $0.split(separator: " ").count } == [80])
        #expect(copied.first?.hasPrefix("F0 00 00 01") == true && copied.first?.hasSuffix("04 F7") == true)
        #expect(Formatting.log(entry).value == "80 bytes")
        log.copySysEx(entry.id + 1)
        #expect(copied.count == 1, "no SysEx")
        rig.model.reset()
        log.copySysEx(entry.id)
        #expect(copied.count == 1, "its content is gone")
    }

    @Test("A muted log keeps the raw lines that a later data entry claims, until unmute")
    func mutedClaims() async throws {
        let rig = Rig.running()
        try await rig.send(cc(7, 1), cc(99, 0), cc(98, 1))
        rig.model.settings[portA].isMuted = true
        let before = rig.model.log(portA, limit: 10).map(\.id)
        try await rig.send(cc(6, 3))
        #expect(before == [2, 1, 0] && rig.model.log(portA, limit: 10).map(\.id) == before)
        #expect(rig.model.log(portA, limit: 10, before: 2).map(\.id) == [1, 0])
        rig.model.settings[portA].isMuted = false
        #expect(rig.model.log(portA, limit: 10).map(\.id) == [3, 0])
    }

    @Test("A composed line shows its raw messages and hides them again")
    func expand() async throws {
        let rig = Rig.running()
        try await rig.send(cc(99, 0), cc(98, 123), cc(6, 3))
        let log = LogModel(try #require(rig.panel()), rig.model)
        let line = try #require(log.pager.rows.first)
        #expect(log.pager.rows.count == 1 && Formatting.log(line).message == "NRPN 123")
        log.toggle(line.id)
        #expect(log.expanded[line.id]?.map { Formatting.log($0, raw: true).message } == ["CC 99", "CC 98", "CC 6"])
        log.toggle(line.id)
        #expect(log.expanded[line.id] == nil)
    }

    @Test("Scrolling up and back pauses and resumes following")
    func logScroll() async throws {
        let rig = Rig.running()
        try await rig.send(cc(1, 1))
        let log = LogModel(try #require(rig.panel()), rig.model)
        let end = LogScroll(offset: 100, contentHeight: 280, height: 180), up = LogScroll(offset: 50, contentHeight: 280, height: 180)
        log.scrolled(to: up)
        #expect(!log.isFollowing)
        log.scrolled(to: end)
        #expect(log.isFollowing)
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

    // MARK: Filling

    private func leftToRight(_ settings: inout AppSettings) {
        for section in [SectionID.all, .channel(channel(0)), .channel(channel(1))] {
            settings[portA][section].rollOpen = true
            settings[portA][section].view = .leftToRight
            settings[portA][section].isHidden = false
        }
    }

    private func origin(_ rig: Rig, _ id: SectionID) throws -> Double {
        let inputs = rig.model.rollInputs(try section(rig, id), of: try #require(rig.panel()))
        return try #require(inputs.origin)
    }

    @Test("A roll begins with its section's first note; a pause, Stop and Start change nothing, Reset begins anew")
    func origins() async throws {
        let rig = Rig.running(leftToRight)
        let first = mach_absolute_time() - hostTime(5)
        try await rig.deliver([(noteOn(60), first), (noteOff(60), first + hostTime(1)), (noteOn(62, channel: 1), first + hostTime(2))])
        rig.model.refresh()
        #expect(try abs(origin(rig, one) - seconds(first)) < 1e-6)
        #expect(try origin(rig, all) == origin(rig, one))
        #expect(try abs(origin(rig, two) - seconds(first) - 2) < 1e-6, "each section has its own")
        let before = try origin(rig, one)
        try await rig.send(noteOn(64))
        #expect(try origin(rig, one) == before)
        rig.model.stop()
        #expect(try origin(rig, one) == before)
        rig.model.start()
        try await rig.send(noteOn(65), noteOn(66, channel: 1))
        #expect(try origin(rig, one) == before)
        // A change of the view or the window, either.
        rig.model.settings[portA][one].window = 32
        rig.model.settings[portA][one].view = .rising
        rig.model.settings[portA][one].view = .leftToRight
        #expect(try origin(rig, one) == before)
        rig.model.reset()
        #expect(rig.panel() == nil)
        try await rig.send(noteOn(60))
        #expect(try origin(rig, one) > before + 4)
    }

    @Test("Mute keeps what is shown, unmute shows the truth")
    func mutedOrigin() async throws {
        let rig = Rig.running { leftToRight(&$0); $0[portA][.channel(channel(0))].isMuted = true }
        let first = mach_absolute_time() - hostTime(3)
        try await rig.deliver([(noteOn(60), first), (noteOn(62, channel: 1), mach_absolute_time())])
        rig.model.refresh()
        // Muted before its first note: there is none yet.
        #expect(try !section(rig).hasNotes)
        rig.model.settings[portA][one].isMuted = false
        #expect(try abs(origin(rig, one) - seconds(first)) < 1e-6)
        rig.model.settings[portA][one].isMuted = true
        let frozen = rig.model.rollInputs(try section(rig), of: try #require(rig.panel()))
        try await rig.send(noteOn(64))
        let later = rig.model.rollInputs(try section(rig), of: try #require(rig.panel()))
        #expect(later.origin == frozen.origin && later.now == frozen.now)
    }

    @Test("Without a note it begins now")
    func noOrigin() async throws {
        let rig = Rig.running(leftToRight)
        try await rig.send(noteOff(60))
        let inputs = rig.model.rollInputs(try section(rig), of: try #require(rig.panel()))
        #expect(inputs.origin == inputs.now)
    }

    @Test("Left to right, a stopped roll does not scroll back before its first note; rising it does, to the oldest message")
    func originScrollBack() async throws {
        let rig = Rig.running(leftToRight)
        let now = mach_absolute_time()
        try await rig.deliver([(cc(1, 1), now - hostTime(100)), (noteOn(60), now - hostTime(50)), (noteOff(60), now - hostTime(49))])
        rig.model.refresh()
        rig.model.stop()
        let section = try section(rig)
        #expect(abs(section.scrollLimit - 42) < 1)
        section.scroll(to: 1000)
        let inputs = rig.model.rollInputs(section, of: try #require(rig.panel()))
        #expect(try abs(inputs.shownNow - 8 - #require(inputs.origin)) < 0.001, "the first note is at the keys")
        rig.model.settings[portA][one].view = .rising
        #expect(abs(section.scrollLimit - 92) < 1)
        rig.model.settings[portA][one].view = .leftToRight
        rig.model.settings[portA][one].window = 32
        #expect(abs(section.scrollLimit - 18) < 1)
        #expect(section.scrollBack <= section.scrollLimit)
    }

    @Test("What fits has nothing to scroll back to")
    func fitting() async throws {
        let rig = Rig.running(leftToRight)
        let now = mach_absolute_time()
        try await rig.deliver([(cc(1, 1), now - hostTime(100)), (noteOn(60), now - hostTime(5)), (noteOff(60), now - hostTime(4))])
        rig.model.refresh()
        rig.model.stop()
        #expect(try section(rig).scrollLimit == 0)
        rig.model.settings[portA][one].window = 2
        #expect(try abs(section(rig).scrollLimit - 3) < 0.5)
    }

    /// 2 s of clock at 120 BPM, until 1.98 s ago, with a Start before it; then the first note 20 ms after a beat.
    private func playOnBeat(_ rig: Rig, clockPort: PortID = portA) async throws -> (beat: Double, note: Double) {
        let now = mach_absolute_time(), beat = now - hostTime(2)
        var messages: [(word: UInt32, time: UInt64)] = [(0x10FA_0000, now - hostTime(4.01))]
        messages += (0...192).map { (0x10F8_0000, now - hostTime(4 - Double($0) / 48)) }
        try await rig.deliver(messages.filter { $0.time <= now }, to: clockPort)
        // After it in this test, though not in time, so that the port has both at once.
        _ = rig.capture.ring(portA)?.push(RawPacket(timestamp: beat + hostTime(0.02), wordCount: 1, words: (noteOn(60), 0, 0, 0)))
        _ = rig.capture.ring(portA)?.push(RawPacket(timestamp: beat + hostTime(0.5), wordCount: 1, words: (noteOff(60), 0, 0, 0)))
        try await rig.deliver([(cc(1, 1), now + 1)], to: portA)
        rig.model.refresh()
        return (seconds(beat), seconds(beat + hostTime(0.02)))
    }

    @Test("A roll begins with the beat just before its first note, also of another port's clock, and it stays so", arguments: [portA, portB])
    func originOnBeat(clockPort: PortID) async throws {
        let rig = Rig.running(leftToRight)
        let (beat, note) = try await playOnBeat(rig, clockPort: clockPort)
        let before = try origin(rig, one)
        #expect(abs(before - beat) < 1e-5 && before < note - 0.015)
        #expect(try origin(rig, all) == before)
        // Nothing that comes later changes it: no clock at all, other sections, a filter.
        rig.model.settings.mainClock = PortID(rawValue: 99)
        try await rig.send(noteOn(62), noteOff(62))
        #expect(try origin(rig, one) == before)
        rig.model.settings[portA].enabledKinds = [.controllers, .clock]
        rig.model.settings[portA].enabledKinds = [.pitchBend]
        rig.model.settings[portA].enabledKinds = Set(MessageKind.allCases)
        #expect(try origin(rig, one) == before, "also in a section made anew")
        rig.model.settings[portA][one].isMuted = true
        #expect(try origin(rig, one) == before)
        rig.model.settings[portA][one].isMuted = false
        rig.model.stop()
        #expect(try origin(rig, one) == before)
    }

    @Test("The kept messages begin with the first note: the beat before it is still the start to scroll back to")
    func originScrollBackOnBeat() async throws {
        let rig = Rig.running(leftToRight)
        let now = mach_absolute_time(), beat = now - hostTime(30)
        // On the other port, whose clock is not stored.
        try await rig.deliver((0...(48 * 30)).map { (0x10F8_0000, beat + hostTime(Double($0) / 48)) }.filter { $0.1 <= now }, to: portB)
        try await rig.deliver([(noteOn(60), beat + hostTime(0.02)), (noteOff(60), beat + hostTime(1))])
        rig.model.refresh()
        rig.model.stop()
        let section = try section(rig)
        section.scroll(to: 1000)
        let inputs = rig.model.rollInputs(section, of: try #require(rig.panel()))
        #expect(abs(inputs.shownNow - 8 - seconds(beat)) < 1e-4)
    }

    @Test("Without a beat nearby a roll begins with the note")
    func originOffBeat() async throws {
        let rig = Rig.running(leftToRight)
        let now = mach_absolute_time()
        try await rig.deliver((0...96).map { (0x10F8_0000, now - hostTime(2 - Double($0) / 48)) }, to: portB)
        try await rig.deliver([(noteOn(60), now - hostTime(0.7))])
        rig.model.refresh()
        #expect(try abs(origin(rig, one) - seconds(now - hostTime(0.7))) < 1e-6)
    }
}
