import Foundation
import Synchronization
import os

/// How a piano roll runs.
public enum RollOrientation: String, Codable, CaseIterable, Sendable {
    /// The trails run up from the keys.
    case rising
    /// The keys are on the left, and the newest is at the right edge.
    case leftToRight
}

/// The keys a keyboard shows.
public enum KeyRange: String, Codable, CaseIterable, Sendable {
    /// What has been played.
    case automatic
    case full88, full128
}

/// A section of a panel.
public enum SectionID: Hashable, Sendable {
    /// All channels together.
    case all
    case channel(ChannelKey)

    /// The key of the section's settings.
    var settingsKey: String {
        switch self {
        case .all: "all"
        case .channel(let key): key.settingsKey
        }
    }
}

private extension ChannelKey {
    var settingsKey: String { "\(group).\(channel)" }
}

private extension KnobKey {
    var settingsKey: String {
        let control = switch control {
        case .cc(let number): "cc\(number)"
        case .parameter(.nrpn(let number)): "nrpn\(number)"
        case .parameter(.rpn(let number)): "rpn\(number)"
        }
        return "\(channel.settingsKey) \(control)"
    }
}

// MARK: - The settings

public struct SectionSettings: Codable, Equatable, Sendable {
    /// The seconds a roll can span.
    public static let windowRange = 2.0...32.0

    public var isMuted: Bool
    /// Nil is automatic, see `SectionRules.isHidden`.
    public var isHidden: Bool?
    public var rollOpen: Bool
    public var view: RollOrientation
    /// The seconds the roll spans, always within `windowRange`.
    public var window: Double {
        didSet { window = Self.clamped(window) }
    }
    public var range: KeyRange

    public init(
        isMuted: Bool = false, isHidden: Bool? = nil, rollOpen: Bool = false,
        view: RollOrientation = .rising, window: Double = 8, range: KeyRange = .automatic
    ) {
        self.isMuted = isMuted
        self.isHidden = isHidden
        self.rollOpen = rollOpen
        self.view = view
        self.window = Self.clamped(window)
        self.range = range
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SectionSettings()
        self.init(
            isMuted: try values.value(.isMuted, or: defaults.isMuted),
            isHidden: try values.decodeIfPresent(Bool.self, forKey: .isHidden),
            rollOpen: try values.value(.rollOpen, or: defaults.rollOpen),
            view: try values.known(.view, or: defaults.view),
            window: try values.value(.window, or: defaults.window),
            range: try values.known(.range, or: defaults.range)
        )
    }

    private static func clamped(_ window: Double) -> Double {
        min(max(window, windowRange.lowerBound), windowRange.upperBound)
    }
}

public struct PortSettings: Codable, Equatable, Sendable {
    /// The user's name for the port.
    public var displayName: String?
    /// The filter: what is not in here is not shown.
    public var enabledKinds: Set<MessageKind>
    public var isMuted: Bool
    public var isHidden: Bool
    /// Whether the panel shows its log.
    public var isLogOpen: Bool
    /// By `SectionID.settingsKey`; the subscript reads and writes it.
    public var sections: [String: SectionSettings]
    /// The user's names of knobs, by channel and control; the subscript reads and writes it.
    public var controlNames: [String: String]

    public init(
        displayName: String? = nil, enabledKinds: Set<MessageKind> = Set(MessageKind.allCases),
        isMuted: Bool = false, isHidden: Bool = false, isLogOpen: Bool = false,
        sections: [String: SectionSettings] = [:], controlNames: [String: String] = [:]
    ) {
        self.displayName = displayName
        self.enabledKinds = enabledKinds
        self.isMuted = isMuted
        self.isHidden = isHidden
        self.isLogOpen = isLogOpen
        self.sections = sections
        self.controlNames = controlNames
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PortSettings()
        self.init(
            displayName: try values.decodeIfPresent(String.self, forKey: .displayName),
            enabledKinds: try values.decodeIfPresent([String].self, forKey: .enabledKinds)
                .map { Set($0.compactMap(MessageKind.init(rawValue:))) } ?? defaults.enabledKinds,
            isMuted: try values.value(.isMuted, or: defaults.isMuted),
            isHidden: try values.value(.isHidden, or: defaults.isHidden),
            isLogOpen: try values.value(.isLogOpen, or: defaults.isLogOpen),
            sections: try values.value(.sections, or: defaults.sections),
            controlNames: try values.value(.controlNames, or: defaults.controlNames)
        )
    }

    public subscript(section: SectionID) -> SectionSettings {
        get { sections[section.settingsKey] ?? SectionSettings() }
        set { sections[section.settingsKey] = newValue }
    }

    /// The user's name of a knob; nil or an empty one removes it.
    public subscript(knob: KnobKey) -> String? {
        get { controlNames[knob.settingsKey] }
        set { controlNames[knob.settingsKey] = newValue.flatMap { $0.isEmpty ? nil : $0 } }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {

    /// A port that was seen at some time.
    public struct SavedPort: Codable, Equatable, Sendable {
        /// As the source was called when it was last seen.
        public internal(set) var portName: String?
        public internal(set) var deviceName: String?
        public internal(set) var settings = PortSettings()

        init() {}

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            portName = try values.decodeIfPresent(String.self, forKey: .portName)
            deviceName = try values.decodeIfPresent(String.self, forKey: .deviceName)
            settings = try values.value(.settings, or: PortSettings())
        }
    }

    public var selectedPorts: Set<PortID> = []
    public var sidebarVisible = true
    public var followActivity = false
    public var keepDisplayAwake = false
    /// The port whose clock makes the grid of all rolls; nil is automatic, see `MainClock`.
    public var mainClock: PortID?
    public private(set) var ports: [PortID: SavedPort] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        selectedPorts = try values.value(.selectedPorts, or: defaults.selectedPorts)
        sidebarVisible = try values.value(.sidebarVisible, or: defaults.sidebarVisible)
        followActivity = try values.value(.followActivity, or: defaults.followActivity)
        keepDisplayAwake = try values.value(.keepDisplayAwake, or: defaults.keepDisplayAwake)
        mainClock = try values.decodeIfPresent(PortID.self, forKey: .mainClock)
        ports = try values.value(.ports, or: defaults.ports)
    }

    public subscript(port: PortID) -> PortSettings {
        get { ports[port]?.settings ?? PortSettings() }
        set { ports[port, default: SavedPort()].settings = newValue }
    }

    // MARK: Which saved port a source is

    /// The saved port that `source` is, nil for a new one. `all` are the sources that are there now.
    ///
    /// CoreMIDI can give a port a new unique ID. Then it is recognised by its name and its device's
    /// name, but only if there is no doubt: exactly one saved port of both names is absent, and
    /// exactly one source of both names is not saved. The port name alone would not do, as many
    /// devices have a "Port 1". Every source that was ever seen is saved (`adopt`), so a controller
    /// cannot be taken for its identical twin when one of them is away.
    public func resolve(_ source: MIDISourceInfo, among all: [MIDISourceInfo]) -> PortID? {
        if ports[source.id] != nil { return source.id }
        let present = Set(all.map(\.id))
        let absent = ports.filter { id, port in
            port.portName == source.portName && port.deviceName == source.deviceName && !present.contains(id)
        }
        let unsaved = all.filter {
            $0.portName == source.portName && $0.deviceName == source.deviceName && ports[$0.id] == nil
        }
        guard absent.count == 1, unsaved.count == 1 else { return nil }
        return absent.first?.key
    }

    /// Takes note of the sources that are there now. A saved port that has a new ID is re-keyed,
    /// everywhere, with its settings.
    public mutating func adopt(_ sources: [MIDISourceInfo]) {
        let saved = sources.map { resolve($0, among: sources) }
        for (source, old) in zip(sources, saved) {
            if let old, old != source.id { rekey(old, to: source.id) }
            ports[source.id, default: SavedPort()].portName = source.portName
            ports[source.id]?.deviceName = source.deviceName
        }
    }

    private mutating func rekey(_ old: PortID, to new: PortID) {
        ports[new] = ports.removeValue(forKey: old)
        if selectedPorts.remove(old) != nil { selectedPorts.insert(new) }
        if mainClock == old { mainClock = new }
    }
}

/// Makes a dictionary by port a JSON object.
extension PortID: CodingKeyRepresentable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public var codingKey: any CodingKey { Key(stringValue: String(rawValue)) }

    public init?(codingKey: some CodingKey) {
        guard let rawValue = Int32(codingKey.stringValue) else { return nil }
        self.init(rawValue: rawValue)
    }
}

private extension KeyedDecodingContainer {
    /// So that a file written before a setting existed can still be read.
    func value<T: Decodable>(_ key: Key, or defaultValue: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? defaultValue
    }

    /// The default also for a value that only a newer version of the app knows.
    func known<T: RawRepresentable<String>>(_ key: Key, or defaultValue: T) throws -> T {
        try decodeIfPresent(String.self, forKey: key).flatMap(T.init(rawValue:)) ?? defaultValue
    }
}

// MARK: - The store

/// Keeps the settings in a JSON file.
public final class SettingsStore: Sendable {

    private struct File: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var settings: AppSettings
    }

    /// What is done with files, or what a test puts in its place.
    struct Files: Sendable {
        var read: @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) }
        var write: @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
        /// Fails when there is something at the new place.
        var move: @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    }

    private let directory: URL
    private let delay: Double
    private let retryDelay: Double
    private let files: Files
    private struct State {
        /// What is to be written, nil when all is.
        var pending: AppSettings?
        /// `writePending` will run by itself. As it is cleared before `pending` is taken, a save
        /// that comes later always finds a run to come or asks for one.
        var isScheduled = false
        /// The file could not be read, or not be understood, and must not be written over.
        var mustMoveAside = false
        var keptFile: URL?
    }

    private let state = Mutex(State())
    /// All reading and writing happens here.
    private let queue = DispatchQueue(label: "MidiWatch.SettingsStore", qos: .utility)
    private static let log = Logger(subsystem: "MidiWatch", category: "Settings")

    /// `~/Library/Application Support/MidiWatch`, unless the environment variable
    /// `MIDIWATCH_SETTINGS_DIR` names another directory: with it the app can be tried out without
    /// touching the user's settings.
    public static func directory(environment: [String: String]) -> URL {
        if let path = environment["MIDIWATCH_SETTINGS_DIR"], !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory.appending(path: "MidiWatch", directoryHint: .isDirectory)
    }

    /// Changes within `delay` seconds are written together.
    public convenience init(directory: URL, delay: Double = 0.5) {
        self.init(directory: directory, delay: delay, retryDelay: 5, files: Files())
    }

    init(directory: URL, delay: Double, retryDelay: Double, files: Files) {
        self.directory = directory
        self.delay = delay
        self.retryDelay = retryDelay
        self.files = files
    }

    /// Where the file is that the last `load` could not use; nil when it could.
    public var keptFile: URL? { state.withLock { $0.keptFile } }

    private var file: URL { directory.appending(path: "settings.json", directoryHint: .notDirectory) }

    /// The defaults if there is no file. Also if it cannot be understood, which moves it to
    /// `settings.json.bad` (or `.bad.2` and so on, earlier ones are kept), and if it cannot be read.
    /// Then it stays until there is something to save, as it may be readable the next time. What
    /// cannot be moved is not written over.
    public func load() -> AppSettings {
        queue.sync {
            state.withLock {
                $0.mustMoveAside = false
                $0.keptFile = nil
            }
            let data: Data
            do {
                data = try files.read(file)
            } catch CocoaError.fileReadNoSuchFile {
                return AppSettings()
            } catch {
                Self.log.error("settings not read: \(error)")
                keep()
                return AppSettings()
            }
            do {
                let file = try JSONDecoder().decode(File.self, from: data)
                if file.version == File.currentVersion { return file.settings }
                Self.log.error("unknown settings version \(file.version)")
            } catch {
                Self.log.error("damaged settings: \(error)")
            }
            keep()
            do {
                try moveAsideIfNeeded()
            } catch {
                Self.log.error("damaged settings not moved: \(error)")
            }
            return AppSettings()
        }
    }

    /// Writes `settings` soon, and atomically. A write that fails is tried again.
    public func save(_ settings: AppSettings) {
        state.withLock { $0.pending = settings }
        schedule(after: delay)
    }

    /// Writes what is still to be written; when it returns, that is done, or has failed. For when
    /// the app quits.
    public func flush() {
        queue.sync { writePending() }
    }

    private func schedule(after delay: Double) {
        let isNew = state.withLock { state in
            defer { state.isScheduled = true }
            return !state.isScheduled
        }
        guard isNew else { return }
        // Holds on to the store until the settings are written.
        queue.asyncAfter(deadline: .now() + delay) {
            self.state.withLock { $0.isScheduled = false }
            self.writePending()
        }
    }

    private func writePending() {
        let taken = state.withLock { state in
            defer { state.pending = nil }
            return state.pending
        }
        guard let settings = taken else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(File(settings: settings))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try moveAsideIfNeeded()
            try files.write(data, file)
        } catch {
            Self.log.error("settings not saved: \(error)")
            // Unless newer ones came meanwhile.
            state.withLock { state in
                if state.pending == nil { state.pending = settings }
            }
            schedule(after: retryDelay)
        }
    }

    private func keep() {
        state.withLock {
            $0.mustMoveAside = true
            $0.keptFile = file
        }
    }

    private func moveAsideIfNeeded() throws {
        guard state.withLock({ $0.mustMoveAside }) else { return }
        var kept: URL?
        let bad = file.appendingPathExtension("bad")
        var target = bad, number = 1
        while true {
            do {
                try files.move(file, target)
                kept = target
                break
            } catch CocoaError.fileWriteFileExists {
                number += 1
                target = bad.appendingPathExtension(String(number))
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                // It has gone by itself.
                break
            }
        }
        state.withLock {
            $0.mustMoveAside = false
            $0.keptFile = kept
        }
    }
}
