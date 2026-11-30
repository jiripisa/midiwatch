import Foundation
import Synchronization
import Testing
@testable import MidiWatchCore

private func id(_ n: Int32) -> PortID { PortID(rawValue: n) }

private func source(_ n: Int32, _ name: String = "Keys", device: String = "Device", online: Bool = true) -> MIDISourceInfo {
    MIDISourceInfo(id: id(n), portName: name, deviceName: device, isOnline: online)
}

/// Settings that have seen `sources`, with a display name for each.
private func saved(_ sources: MIDISourceInfo...) -> AppSettings {
    var settings = AppSettings()
    settings.adopt(sources)
    for source in sources { settings[source.id].displayName = "Mine \(source.id.rawValue)" }
    return settings
}

@Suite("Settings")
struct SettingsTests {

    private let knob = KnobKey(channel: ChannelKey(group: 1, channel: 3), control: .parameter(.nrpn(260)))

    private var everything: AppSettings {
        var settings = saved(source(1, "Port 1"), source(-5, "Port 2"))
        settings.selectedPorts = [id(1), id(-5)]
        settings.sidebarVisible = false
        settings.followActivity = true
        settings.keepDisplayAwake = true
        settings.mainClock = id(-5)
        settings[id(1)] = PortSettings(
            displayName: "TEO-5", enabledKinds: [.notes, .clock], isMuted: true, isHidden: true, isLogOpen: true,
            sections: ["all": SectionSettings(isHidden: false)], controlNames: [:]
        )
        settings[id(1)][knob] = "Cutoff"
        settings[id(1)][.channel(knob.channel)] = SectionSettings(
            isMuted: true, isHidden: true, rollOpen: true, view: .leftToRight, window: 24, range: .full128
        )
        return settings
    }

    @Test("Round trip through JSON keeps everything")
    func roundTrip() throws {
        let data = try JSONEncoder().encode(everything)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == everything)
        #expect(everything[id(1)][knob] == "Cutoff")
        #expect(everything[id(1)].controlNames.count == 1)
        #expect(everything[id(1)].isLogOpen)
        #expect(everything[id(1)][.channel(knob.channel)].window == 24)
    }

    @Test("Defaults")
    func defaults() {
        let settings = AppSettings()
        #expect(settings.selectedPorts.isEmpty && settings.mainClock == nil)
        #expect(settings.sidebarVisible && !settings.followActivity && !settings.keepDisplayAwake)
        let port = settings[id(9)]
        #expect(port.enabledKinds == Set(MessageKind.allCases))
        #expect(!port.isMuted && !port.isHidden && !port.isLogOpen && port.displayName == nil)
        let section = port[.all]
        #expect(!section.isMuted && section.isHidden == nil && !section.rollOpen)
        #expect(section.view == .rising && section.range == .automatic)
        #expect(SectionSettings.windowRange.contains(section.window))
    }

    @Test("Settings that a file lacks get their defaults")
    func missingKeys() throws {
        let json = #"{"sidebarVisible": false, "ports": {"7": {"settings": {"isMuted": true, "sections": {"all": {}}}}}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(!settings.sidebarVisible)
        #expect(settings[id(7)].isMuted && !settings[id(7)].isLogOpen)
        #expect(settings[id(7)].enabledKinds == Set(MessageKind.allCases))
        #expect(settings[id(7)][.all] == SectionSettings())
    }

    @Test("The window is kept within 2 to 32 s, also when read", arguments: [(0.5, 2.0), (8, 8), (100, 32)])
    func window(value: Double, expected: Double) throws {
        var section = SectionSettings()
        section.window = value
        #expect(section.window == expected)
        #expect(SectionSettings(window: value).window == expected)
        let json = #"{"window": \#(value)}"#
        #expect(try JSONDecoder().decode(SectionSettings.self, from: Data(json.utf8)).window == expected)
    }

    @Test("An emptied control name is removed")
    func emptyName() {
        var port = PortSettings()
        port[knob] = "Cutoff"
        port[KnobKey(channel: knob.channel, control: .cc(4))] = "Other"
        port[knob] = ""
        #expect(port[knob] == nil && port.controlNames.count == 1)
        let rpn = KnobKey(channel: knob.channel, control: .parameter(.rpn(260)))
        let otherChannel = KnobKey(channel: ChannelKey(group: 0, channel: 3), control: knob.control)
        port[rpn] = "A"
        port[otherChannel] = "B"
        #expect(port[rpn] == "A" && port[otherChannel] == "B" && port[knob] == nil)
    }

    // MARK: Which saved port a source is

    @Test("The same ID is the same port, whatever its name")
    func sameID() {
        let settings = saved(source(1, "Keys"))
        #expect(settings.resolve(source(1, "Renamed"), among: [source(1, "Renamed")]) == id(1))
    }

    @Test("One saved port of the name is absent and one new port has the name: it is the same port")
    func nameFallback() {
        let settings = saved(source(1), source(2, "Pads"))
        let now = [source(7), source(2, "Pads")]
        #expect(settings.resolve(now[0], among: now) == id(1))
        #expect(settings.resolve(now[1], among: now) == id(2))
    }

    @Test("A name no saved port has is a new port")
    func otherName() {
        let settings = saved(source(1))
        #expect(settings.resolve(source(7, "Pads"), among: [source(7, "Pads")]) == nil)
    }

    @Test("A port of the same name on another device is a new port, and takes over nothing")
    func otherDevice() {
        var settings = saved(source(1, "Port 1", device: "A"))
        settings.selectedPorts = [id(1)]
        settings.mainClock = id(1)
        let before = settings
        let new = source(7, "Port 1", device: "B")
        #expect(settings.resolve(new, among: [new]) == nil)
        settings.adopt([new])
        #expect(settings[id(1)] == before[id(1)] && settings[id(7)] == PortSettings())
        #expect(settings.selectedPorts == [id(1)] && settings.mainClock == id(1))
        // The right one is still found, also with the other one there.
        let back = source(8, "Port 1", device: "A")
        #expect(settings.resolve(back, among: [new, back]) == id(1))
    }

    @Test("The same port name on other devices makes a port neither ambiguous nor another one")
    func sameNameOnDevices() {
        var settings = saved(source(1, "Port 1", device: "A"), source(2, "Port 1", device: "B"))
        let a = settings[id(1)], b = settings[id(2)]
        // Two absent and two new of the name, one of each on each device.
        let now = [source(7, "Port 1", device: "B"), source(8, "Port 1", device: "A")]
        #expect(now.map { settings.resolve($0, among: now) } == [id(2), id(1)])
        settings.adopt(now)
        #expect(settings[id(8)] == a && settings[id(7)] == b)
    }

    @Test("Another port of the same device is a new port")
    func otherPortOfDevice() {
        let new = source(7, "Port 2", device: "A")
        #expect(saved(source(1, "Port 1", device: "A")).resolve(new, among: [new]) == nil)
    }

    @Test("The saved port is still there: a second one of its name is a new port")
    func notAbsent() {
        let settings = saved(source(1))
        let now = [source(1), source(7)]
        #expect(settings.resolve(now[0], among: now) == id(1))
        #expect(settings.resolve(now[1], among: now) == nil)
    }

    @Test("Present but offline is not absent")
    func offline() {
        let now = [source(1, online: false), source(7)]
        #expect(saved(source(1)).resolve(now[1], among: now) == nil)
    }

    @Test("Two new ports of the name: neither is the saved one")
    func twoNew() {
        let now = [source(7), source(8)]
        #expect(now.allSatisfy { saved(source(1)).resolve($0, among: now) == nil })
    }

    @Test("Two absent saved ports of the name: the new one is neither")
    func twoAbsent() {
        #expect(saved(source(1), source(2)).resolve(source(7), among: [source(7)]) == nil)
    }

    @Test("Two identical controllers never swap, however they come and go")
    func neverSwap() {
        var settings = saved(source(1), source(2))
        let one = settings[id(1)], two = settings[id(2)]
        #expect(one != two)
        for now in [[source(2)], [source(1)], [source(2), source(1)], [], [source(1), source(2)]] {
            settings.adopt(now)
            #expect(settings[id(1)] == one && settings[id(2)] == two)
        }
    }

    @Test("A controller that was only seen, never set up, does not take over its absent twin's settings")
    func seenTwin() {
        var settings = saved(source(1))
        let one = settings[id(1)]
        settings.adopt([source(1), source(2)])
        settings.adopt([source(2)])
        #expect(settings[id(1)] == one && settings[id(2)] == PortSettings())
    }

    @Test("One of two identical controllers comes back with a new ID while the other stays")
    func oneOfTwo() {
        var settings = saved(source(1), source(2))
        let one = settings[id(1)], two = settings[id(2)]
        settings.adopt([source(2), source(7)])
        #expect(settings[id(7)] == one && settings[id(2)] == two && settings[id(1)] == PortSettings())
    }

    @Test("A re-keyed port keeps its settings, selection and main clock under the new ID only")
    func rekey() {
        var settings = saved(source(1), source(2, "Pads"))
        let before = settings[id(1)]
        settings.selectedPorts = [id(1), id(2)]
        settings.mainClock = id(1)
        settings.adopt([source(7), source(2, "Pads")])
        #expect(settings[id(7)] == before && settings[id(1)] == PortSettings())
        #expect(settings.selectedPorts == [id(7), id(2)] && settings.mainClock == id(7))
        // The old ID is not known any more, and the new one is.
        #expect(settings.resolve(source(1), among: [source(1), source(7)]) == nil)
        #expect(settings.resolve(source(7), among: [source(7)]) == id(7))
    }

    @Test("A source's new name is remembered, and an absent one keeps its last")
    func remembersNames() {
        var settings = saved(source(1))
        settings.adopt([source(1, "Renamed", device: "New")])
        settings.adopt([])
        #expect(settings.ports[id(1)]?.portName == "Renamed" && settings.ports[id(1)]?.deviceName == "New")
        let new = source(7, "Renamed", device: "New")
        #expect(settings.resolve(new, among: [new]) == id(1))
    }

    @Test("A change of settings alone does not lose the remembered name")
    func subscriptKeepsName() {
        var settings = saved(source(1))
        settings[id(1)].isMuted = true
        #expect(settings.ports[id(1)]?.portName == "Keys")
    }
}

@Suite("SettingsStore")
struct SettingsStoreTests {

    /// A directory that does not exist yet, removed afterwards.
    private func withDirectory(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "MidiWatchTests-\(UUID().uuidString)/MidiWatch", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        try await body(directory)
    }

    private func file(_ directory: URL) -> URL { directory.appending(path: "settings.json") }
    private func bad(_ directory: URL, _ number: Int = 1) -> URL {
        directory.appending(path: "settings.json.bad" + (number > 1 ? ".\(number)" : ""))
    }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    private func write(_ content: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: file)
    }

    private func permissions(_ mode: Int, _ file: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    private func saved(in directory: URL) -> AppSettings { SettingsStore(directory: directory).load() }

    private struct Failure: Error {}

    /// The settings in a file.
    private struct Written: Decodable {
        let settings: AppSettings
    }

    private func muted(_ n: Int32) -> AppSettings {
        var settings = AppSettings()
        settings[id(n)].isMuted = true
        return settings
    }

    @Test("First launch: defaults, and nothing is written")
    func firstLaunch() async throws {
        try await withDirectory { directory in
            #expect(SettingsStore(directory: directory).load() == AppSettings())
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test("What was saved is loaded by the next store")
    func saveAndLoad() async throws {
        try await withDirectory { directory in
            let store = SettingsStore(directory: directory)
            store.save(muted(1))
            store.flush()
            #expect(SettingsStore(directory: directory).load() == muted(1))
            let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(files == ["settings.json"])
        }
    }

    @Test("Saving waits, and then writes the newest settings once")
    func debounce() async throws {
        try await withDirectory { directory in
            let writes = Mutex<[ContinuousClock.Instant]>([])
            var files = SettingsStore.Files()
            let write = files.write
            files.write = { data, url in
                writes.withLock { $0.append(.now) }
                try write(data, url)
            }
            let store = SettingsStore(directory: directory, delay: 0.5, retryDelay: 60, files: files)
            let start = ContinuousClock.now
            for n in 1...5 { store.save(muted(Int32(n))) }
            #expect(await eventually { exists(file(directory)) })
            #expect(saved(in: directory) == muted(5))
            #expect(writes.withLock { $0.count == 1 && $0[0] - start >= .milliseconds(499) })
            // Nothing is left to be written over a later file.
            try Data("{}".utf8).write(to: file(directory))
            store.flush()
            let content = try Data(contentsOf: file(directory))
            #expect(content == Data("{}".utf8))
        }
    }

    @Test("Settings that were not written yet are, also when the store is let go of")
    func lateWrite() async throws {
        try await withDirectory { directory in
            SettingsStore(directory: directory, delay: 0.05).save(muted(3))
            #expect(await eventually { exists(file(directory)) })
            #expect(saved(in: directory) == muted(3))
        }
    }

    @Test("A damaged or unknown file gives defaults and is kept", arguments: [
        "not json", "", "{}", "[]",
        #"{"version": 2, "settings": {}}"#,
        #"{"version": 1}"#,
        #"{"version": 1, "settings": {"sidebarVisible": "yes"}}"#,
        #"{"version": 1, "settings": {"ports": {"x": {}}}}"#,
    ])
    func damaged(content: String) async throws {
        try await withDirectory { directory in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("older".utf8).write(to: bad(directory))
            try Data(content.utf8).write(to: file(directory))
            let store = SettingsStore(directory: directory)
            #expect(store.load() == AppSettings())
            // The earlier backup stays as it was.
            let older = try Data(contentsOf: bad(directory)), kept = try Data(contentsOf: bad(directory, 2))
            #expect(older == Data("older".utf8) && kept == Data(content.utf8))
            #expect(!FileManager.default.fileExists(atPath: file(directory).path))
            #expect(store.keptFile?.path == bad(directory, 2).path)
            store.save(muted(1))
            store.flush()
            #expect(store.keptFile?.path == bad(directory, 2).path)
            #expect(store.load() == muted(1) && store.keptFile == nil)
            let stillKept = try Data(contentsOf: bad(directory, 2))
            #expect(stillKept == kept)
        }
    }

    @Test("A save that fails is tried again by the next flush")
    func failedSave() async throws {
        try await withDirectory { directory in
            // A file where the directory should be.
            let parent = directory.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try Data().write(to: URL(filePath: parent.path + "/MidiWatch"))
            let store = SettingsStore(directory: directory)
            store.save(muted(1))
            store.flush()
            try FileManager.default.removeItem(at: URL(filePath: parent.path + "/MidiWatch"))
            store.flush()
            #expect(store.load() == muted(1))
        }
    }

    // MARK: Nothing gets lost on the way to the disk

    @Test("A save that comes during a write is written too, without a flush", arguments: [false, true])
    func saveDuringWrite(fails: Bool) async throws {
        try await withDirectory { directory in
            let box = Mutex<SettingsStore?>(nil)
            let count = Atomic<Int>(0)
            var files = SettingsStore.Files()
            let write = files.write
            let newer = muted(2)
            files.write = { data, url in
                if count.add(1, ordering: .relaxed).oldValue == 0 {
                    box.withLock { $0 }?.save(newer)
                    if fails { throw Failure() }
                }
                try write(data, url)
            }
            let store = SettingsStore(directory: directory, delay: 0.05, retryDelay: 60, files: files)
            box.withLock { $0 = store }
            store.save(muted(1))
            #expect(await eventually { count.load(ordering: .relaxed) == 2 && saved(in: directory) == newer })
            // And so is the next one.
            store.save(muted(3))
            #expect(await eventually { saved(in: directory) == muted(3) })
            box.withLock { $0 = nil }
        }
    }

    @Test("A write that failed is tried again by itself, with what is newest then")
    func retry() async throws {
        try await withDirectory { directory in
            let attempts = Atomic<Int>(0)
            var files = SettingsStore.Files()
            let write = files.write
            let existedBefore = Atomic<Bool>(false)
            files.write = { data, url in
                if attempts.add(1, ordering: .relaxed).oldValue < 2 { throw Failure() }
                if FileManager.default.fileExists(atPath: url.path) { existedBefore.store(true, ordering: .relaxed) }
                try write(data, url)
            }
            let store = SettingsStore(directory: directory, delay: 0.02, retryDelay: 0.1, files: files)
            store.save(muted(1))
            #expect(await eventually { exists(file(directory)) })
            #expect(saved(in: directory) == muted(1) && attempts.load(ordering: .relaxed) == 3)
            #expect(existedBefore.load(ordering: .relaxed) == false)
            store.save(muted(2))
            #expect(await eventually { saved(in: directory) == muted(2) })
        }
    }

    @Test("A save after a failed write is written, and not replaced by the older settings")
    func saveAfterFailure() async throws {
        try await withDirectory { directory in
            // Whether each attempt had the newer settings. Those with the older ones fail, however many there
            // are until the newer come.
            let attempts = Mutex<[Bool]>([])
            var files = SettingsStore.Files()
            let write = files.write
            let newer = muted(2)
            files.write = { data, url in
                let isNewer = try JSONDecoder().decode(Written.self, from: data).settings == newer
                attempts.withLock { $0.append(isNewer) }
                if !isNewer { throw Failure() }
                try write(data, url)
            }
            let store = SettingsStore(directory: directory, delay: 0.02, retryDelay: 0.1, files: files)
            store.save(muted(1))
            #expect(await eventually { attempts.withLock { !$0.isEmpty } })
            store.save(newer)
            #expect(await eventually { exists(file(directory)) })
            // Longer than a retry would take.
            try await Task.sleep(for: .milliseconds(400))
            #expect(saved(in: directory) == newer)
            let all = attempts.withLock { $0 }
            #expect(all.first == false && all.last == true && all.count(where: \.self) == 1, "\(all)")
        }
    }

    @Test("Retries wait in between")
    func retriesWait() async throws {
        try await withDirectory { directory in
            let attempts = Mutex<[ContinuousClock.Instant]>([])
            var files = SettingsStore.Files()
            let isFailing = Atomic<Bool>(true)
            files.write = { _, _ in
                attempts.withLock { $0.append(.now) }
                if isFailing.load(ordering: .relaxed) { throw Failure() }
            }
            let store = SettingsStore(directory: directory, delay: 0.01, retryDelay: 0.1, files: files)
            store.save(muted(1))
            #expect(await eventually { attempts.withLock { $0.count >= 4 } })
            let times = attempts.withLock { $0 }
            #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= .milliseconds(99) })
            isFailing.store(false, ordering: .relaxed)
            store.flush()
        }
    }

    @Test("Hundreds of saves during the delay and the writes, then one more: that one is on the disk")
    func manySaves() async throws {
        try await withDirectory { directory in
            let store = SettingsStore(directory: directory, delay: 0.1)
            for n in 1...300 {
                store.save(muted(Int32(n)))
                try await Task.sleep(for: .milliseconds(8))
            }
            store.save(muted(1000))
            #expect(await eventually { exists(file(directory)) && saved(in: directory) == muted(1000) })
        }
    }

    // MARK: Nothing gets lost in reading

    @Test("Values of a newer version are left out, everything else is kept")
    func unknownValues() async throws {
        try await withDirectory { directory in
            let section = #"{"view": "spiral", "range": "full256", "rollOpen": true, "window": 24}"#
            let port = #"{"displayName": "TEO-5", "enabledKinds": ["notes", "unheardOf"], "sections": {"all": \#(section)}}"#
            let content = #"{"version": 1, "settings": {"sidebarVisible": false, "ports": {"1": {"settings": \#(port)}}}}"#
            try write(content, to: file(directory))
            let settings = SettingsStore(directory: directory).load()
            #expect(!settings.sidebarVisible && settings[id(1)].displayName == "TEO-5")
            #expect(settings[id(1)].enabledKinds == [.notes])
            #expect(settings[id(1)][.all] == SectionSettings(rollOpen: true, window: 24))
            let after = try String(contentsOf: file(directory), encoding: .utf8)
            #expect(after == content && !exists(bad(directory)))
        }
    }

    @Test("A file that cannot be read stays; saving moves it aside first")
    func unreadable() async throws {
        try await withDirectory { directory in
            try write("precious", to: file(directory))
            try permissions(0o000, file(directory))
            let store = SettingsStore(directory: directory)
            #expect(store.load() == AppSettings())
            #expect(exists(file(directory)) && !exists(bad(directory)))
            #expect(store.keptFile?.path == file(directory).path)
            store.save(muted(1))
            store.flush()
            #expect(store.keptFile?.path == bad(directory).path)
            #expect(saved(in: directory) == muted(1))
            try permissions(0o600, bad(directory))
            let kept = try String(contentsOf: bad(directory), encoding: .utf8)
            #expect(kept == "precious")
            // That is done once.
            store.save(muted(2))
            store.flush()
            #expect(saved(in: directory) == muted(2) && !exists(bad(directory, 2)))
        }
    }

    @Test("A file that could not be read once is read the next time, if nothing was saved")
    func unreadableOnce() async throws {
        try await withDirectory { directory in
            let first = SettingsStore(directory: directory)
            first.save(muted(1))
            first.flush()
            var files = SettingsStore.Files()
            files.read = { _ in throw CocoaError(.fileReadUnknown) }
            let failing = SettingsStore(directory: directory, delay: 1, retryDelay: 1, files: files)
            #expect(failing.load() == AppSettings())
            failing.flush()
            #expect(saved(in: directory) == muted(1))
        }
    }

    @Test("While the original cannot be moved aside, nothing is written over it", arguments: [true, false])
    func cannotMove(isReadable: Bool) async throws {
        try await withDirectory { directory in
            try write("precious", to: file(directory))
            let isMovable = Atomic<Bool>(false)
            let moves = Atomic<Int>(0)
            var files = SettingsStore.Files()
            let move = files.move
            files.move = { from, to in
                moves.add(1, ordering: .relaxed)
                if !isMovable.load(ordering: .relaxed) { throw Failure() }
                try move(from, to)
            }
            if !isReadable { files.read = { _ in throw CocoaError(.fileReadUnknown) } }
            let store = SettingsStore(directory: directory, delay: 0.02, retryDelay: 0.1, files: files)
            #expect(store.load() == AppSettings())
            let before = moves.load(ordering: .relaxed)
            store.save(muted(1))
            store.flush()
            #expect(await eventually { moves.load(ordering: .relaxed) > before })
            let untouched = try String(contentsOf: file(directory), encoding: .utf8)
            #expect(untouched == "precious")
            isMovable.store(true, ordering: .relaxed)
            #expect(await eventually { exists(bad(directory)) && exists(file(directory)) })
            let kept = try String(contentsOf: bad(directory), encoding: .utf8)
            #expect(kept == "precious" && saved(in: directory) == muted(1))
        }
    }

    @Test("A file that could not be read and is gone when it is to be moved does not keep from saving")
    func goneMeanwhile() async throws {
        try await withDirectory { directory in
            try write("precious", to: file(directory))
            try permissions(0o000, file(directory))
            let store = SettingsStore(directory: directory)
            #expect(store.load() == AppSettings())
            try FileManager.default.removeItem(at: file(directory))
            store.save(muted(1))
            store.flush()
            #expect(saved(in: directory) == muted(1) && !exists(bad(directory)))
        }
    }

    @Test("Every damaged file is kept")
    func backups() async throws {
        try await withDirectory { directory in
            for n in 1...4 {
                try write("damaged \(n)", to: file(directory))
                #expect(saved(in: directory) == AppSettings())
            }
            for n in 1...4 {
                let kept = try String(contentsOf: bad(directory, n), encoding: .utf8)
                #expect(kept == "damaged \(n)")
            }
        }
    }

    @Test("MIDIWATCH_SETTINGS_DIR takes the place of the settings directory", arguments: [nil, ""])
    func directoryOverride(none: String?) {
        #expect(SettingsStore.directory(environment: ["MIDIWATCH_SETTINGS_DIR": "/tmp/elsewhere"]).path == "/tmp/elsewhere")
        let usual = SettingsStore.directory(environment: none.map { ["MIDIWATCH_SETTINGS_DIR": $0] } ?? [:])
        #expect(usual.path.hasSuffix("/Library/Application Support/MidiWatch"))
    }
}
