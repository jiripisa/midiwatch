import Foundation
import Testing
@testable import MidiWatchCore
@testable import MidiWatchCapture

/// Checks `scripts/virtual-sources.swift` with the app's engine, for `MIDIWATCH_SOURCES`. Unlike the
/// sources of the other tests, the script's can be seen by all applications.
@Suite("Virtual sources", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MIDIWATCH_SOURCES"] != nil))
struct VirtualSourcesTests {

    @Test("The scenario: the clock shows 120.0 BPM, all that was sent arrives, and no note stays on", .timeLimit(.minutes(2)))
    func scenario() async throws {
        let run = try await Run("scenario", "12")
        var shown: [Double] = []
        while run.isRunning {
            if let bpm = run.clock()?.bpm { shown.append(bpm) }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(shown.count > 300)
        #expect(shown.allSatisfy { abs($0 - 120) <= 0.1 }, "\(Set(shown).sorted())")
        print("BPM shown: \(Dictionary(grouping: shown, by: { $0 }).mapValues(\.count))")
        try run.checkAllArrived()
        for port in run.ports { #expect(run.engine.read(port) { $0.notes.sounding().isEmpty } == true) }
        let sequencer = try #require(run.engine.read(run.ports[0]) { Set($0.channels.keys.map(\.channel)) })
        #expect(sequencer == [0, 1, 9])
        #expect(run.engine.read(run.ports[0]) { $0.clock.transport } == .stopped)
        let knobs = try #require(run.engine.read(run.ports[2]) { $0.channels.values.flatMap(\.knobs).map(\.key.control) })
        #expect(Set(knobs) == [.cc(74), .parameter(.nrpn(123))])
        #expect(run.engine.read(run.ports[2]) { $0.seenKinds[.sysEx] != nil } == true)
        let controller = try #require(run.engine.read(run.ports[3]) { $0.seenKinds })
        #expect(Set(controller.keys) == [.notes, .controllers, .pitchBend, .aftertouch])
    }

    @Test("Ports that are selected, and absent when monitoring starts, are taken in from their first message on",
          .timeLimit(.minutes(2)))
    func absentAtStart() async throws {
        let run = try await Run("scenario", "4", startsFirst: true)
        #expect(await waitUntil(timeout: .seconds(20)) { !run.isRunning })
        try run.checkAllArrived()
    }

    @Test("Ctrl-C releases the notes and takes the sources away", .timeLimit(.minutes(2)))
    func interrupt() async throws {
        let run = try await Run("scenario", "60")
        // Into the first bar, where the chord is held.
        try #require(await waitUntil(timeout: .seconds(10)) {
            run.engine.read(run.ports[0]) { $0.notes.sounding().count >= 3 } == true
        })
        run.interrupt()
        #expect(await waitUntil { !run.isRunning })
        try run.checkAllArrived()
        let raw = run.ports.flatMap { run.engine.lines($0).map(\.raw) }
        let on = raw.count { if case .noteOn = $0 { true } else { false } }
        let off = raw.count { if case .noteOff = $0 { true } else { false } }
        #expect(on > 0 && on == off)
        #expect(Set(MIDISources.all().map(\.id)).isDisjoint(with: run.ports))
    }
}

/// The numbered messages of the script's `load`, computed only: it makes no source and needs no CoreMIDI.
@Suite("Load messages")
struct LoadMessagesTests {

    @Test("300,000 messages of a source, 5 minutes, are valid channel messages and leave no note on", .timeLimit(.minutes(1)))
    func longLoad() throws {
        let count = 300_000
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/swift")
        process.arguments = [Run.script, "load-words", String(count)]
        process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let lines = text.split(separator: "\n").map { $0.split(separator: " ").compactMap { UInt32($0, radix: 16) } }
        try #require(lines.count == count && lines.allSatisfy { $0.count == 3 })

        var states = [PortState(), PortState()]
        var invalid = 0, undecoded = 0
        for (n, words) in lines.enumerated() {
            // Message type 2 or 4, group 1, the status of its place in the four, and data bytes of 7 bits.
            let status: UInt32 = [0x9, 0x8, 0xB, 0xE][n % 4]
            if words[0] >> 20 != 0x200 | status || words[0] & 0x8080 != 0 { invalid += 1 }
            if words[1] >> 20 != 0x400 | status || words[1] & 0x8080 != 0 { invalid += 1 }
            for (index, packet) in [FakeSource.packet([words[0]]), FakeSource.packet([words[1], words[2]])].enumerated() {
                if UMPDecoder.decode(packet)?.channel == nil { undecoded += 1 }
                states[index].apply(packet, seconds: Double(n) / 1_000)
            }
        }
        #expect(invalid == 0)
        #expect(undecoded == 0)
        for state in states { #expect(state.notes.sounding().count == 0) }
    }
}

/// The script, running, and an engine that monitors its sources from their first message on.
private final class Run {

    static let script = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../scripts/virtual-sources.swift").standardizedFileURL.path()

    let engine = MonitorEngine(capture: MIDICapture {})
    let ports: [PortID]
    private let names: [String]
    private let process = Process()
    private let output = Pipe()

    /// `startsFirst`: the engine runs before there are any sources; they have the same IDs each time.
    init(_ arguments: String..., startsFirst: Bool = false) async throws {
        let fixed = (1...4).map { PortID(rawValue: 716_000_000 + $0) }
        if startsFirst {
            try #require(Set(MIDISources.all().map(\.id)).isDisjoint(with: fixed))
            engine.setSelection(Set(fixed))
            engine.start()
        }
        process.executableURL = URL(filePath: "/usr/bin/swift")
        process.arguments = [Self.script] + arguments
        process.standardOutput = output
        try process.run()
        let names = ["Virtual Sequencer", "Virtual Arpeggiator", "Virtual Synthesizer", "Virtual Controller"]
        self.names = names
        var found: [MIDISourceInfo] = []
        let areThere = await waitUntil(timeout: .seconds(30)) {
            found = MIDISources.all()
            return names.allSatisfy { name in found.contains { $0.portName == name } }
        }
        ports = names.compactMap { name in found.first { $0.portName == name }?.id }
        try #require(areThere)
        if startsFirst {
            try #require(ports == fixed)
            return
        }
        engine.setSelection(Set(ports))
        engine.start()
    }

    deinit {
        if process.isRunning { process.interrupt() }
    }

    var isRunning: Bool { process.isRunning }

    func interrupt() { process.interrupt() }

    /// As a panel shows it.
    func clock() -> ClockDisplay? {
        engine.read(ports[0]) { PortSnapshot($0) }.flatMap {
            ClockDisplay($0, enabled: Set(MessageKind.allCases), now: engine.now, isLive: true)
        }
    }

    /// Each source's numbers, as the script prints them at its end, are in the engine.
    func checkAllArrived() throws {
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        print(text)
        for (name, port) in zip(names, ports) {
            let line = try #require(text.split(separator: "\n").first { $0.hasPrefix(name) })
            let numbers = line.split(separator: " ").compactMap { Int($0) }
            try #require(numbers.count == 2)
            // The log has all but the clock. The end of the source is a gap that only the app reports.
            #expect(engine.lines(port).count { !$0.isGap } == numbers[0] - numbers[1], "\(name)")
            #expect(engine.summary(port)?.lost == 0)
        }
    }
}
