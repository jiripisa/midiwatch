import Foundation
import MidiWatchCore
import Observation

/// What "Follow activity" asks the canvas to do; a new one is never equal to the last one.
struct ScrollRequest: Equatable {
    let port: PortID
    fileprivate let number: Int
}

/// A port whose name is being edited.
struct Renaming: Equatable {
    let port: PortID
    var text: String
}

/// A knob whose name is being edited, in one of the sections that show it.
struct KnobRenaming: Equatable {
    let port: PortID
    let section: SectionID
    let knob: KnobKey
    var text: String
}

/// Why no panel is shown on the canvas.
enum EmptyCanvas {
    /// There is nothing to monitor.
    case nothingSelected
    case stopped
    /// Nothing has been received yet.
    case waiting
    /// All panels are hidden.
    case allHidden
}

/// What the window shows and does. The views read it, change `settings`, and call its methods; the
/// display link calls `refresh` each frame.
@MainActor
@Observable
final class MonitorModel {

    private(set) var isRunning = false
    /// The selected ports that have received something to show, in the order they were first seen.
    /// The hidden ones are among them.
    private(set) var panels: [PanelModel] = []
    private(set) var portGroups: [PortGroup] = []
    /// The ports whose activity lamp in the port list is lit, whatever is filtered or muted.
    private(set) var activePorts: Set<PortID> = []
    /// Of the selected ports with something to warn of.
    private(set) var portStatus: [PortID: PortStatus] = [:]
    /// Set when the canvas is to scroll to a panel.
    private(set) var scrollRequest: ScrollRequest?
    /// Kept here rather than in the view, so that it is not lost with that.
    var renaming: Renaming?
    var knobRenaming: KnobRenaming?
    /// The port whose clock makes the grid of the rolls; nil when the grid is in seconds.
    private(set) var gridPort: PortID?
    /// The selected ports that have sent a clock, in the order they were first seen.
    private(set) var clockPorts: [PortID] = []
    /// The settings file that could not be used, for the user to be told of; nil once they have been.
    private(set) var keptSettings: URL?
    /// A change takes effect at once and is saved.
    var settings: AppSettings {
        didSet { settingsChanged(from: oldValue) }
    }

    @ObservationIgnored private let engine: MonitorEngine
    @ObservationIgnored private let readSources: () -> [MIDISourceInfo]
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let activity: MonitoringActivity
    @ObservationIgnored private var sources: [MIDISourceInfo] = []
    /// What the engine was told of the ports; it takes the others for available.
    @ObservationIgnored private var isAvailable: [PortID: Bool] = [:]
    /// Of all selected ports with a state, also those that have no panel.
    @ObservationIgnored private var ports: [PortID: PanelModel] = [:]
    @ObservationIgnored private var follow = FollowActivity()
    /// As of the last refresh.
    @ObservationIgnored private var time: DisplayTime
    @ObservationIgnored private var wallClock = WallClock()

    /// Does not start monitoring. `sources` lists the sources there are now.
    init(
        engine: MonitorEngine, sources: @escaping () -> [MIDISourceInfo], store: SettingsStore,
        activity: MonitoringActivity = MonitoringActivity()
    ) {
        self.engine = engine
        self.readSources = sources
        self.store = store
        self.activity = activity
        settings = store.load()
        keptSettings = store.keptFile
        time = DisplayTime(now: engine.now, grid: nil)
        engine.setSelection(settings.selectedPorts)
        activity.keepsDisplayAwake = settings.keepDisplayAwake
        sourcesChanged()
    }

    // MARK: What the controls show

    var canStart: Bool { !isRunning && !settings.selectedPorts.isEmpty }
    var canStop: Bool { isRunning }
    var canToggle: Bool { canStart || canStop }
    /// Whether anything is shown.
    var canReset: Bool { !panels.isEmpty || portStatus.values.contains { $0.lost > 0 } }

    /// The panels on the canvas, in the order they were first seen.
    var shownPanels: [PanelModel] { panels.filter { !$0.settings.isHidden } }
    /// The panels that are strips, in the order they were first seen.
    var hiddenPanels: [PanelModel] { panels.filter(\.settings.isHidden) }

    /// Nil when there are panels on the canvas.
    var emptyCanvas: EmptyCanvas? {
        guard shownPanels.isEmpty else { return nil }
        if !panels.isEmpty { return .allHidden }
        if settings.selectedPorts.isEmpty { return .nothingSelected }
        return isRunning ? .waiting : .stopped
    }

    /// The ports to choose the main clock from: those with a clock, and the chosen one.
    var clockChoices: [PortID] {
        guard let chosen = settings.mainClock, !clockPorts.contains(chosen) else { return clockPorts }
        return clockPorts + [chosen]
    }

    // MARK: Actions

    func start() {
        // First, so that the engine is never slowed down.
        activity.isOn = true
        engine.start()
        isRunning = true
        refresh()
    }

    func stop() {
        engine.stop()
        activity.isOn = false
        isRunning = false
        refresh()
    }

    /// Starts or stops, as the one button does that is on.
    func toggleMonitoring() {
        if isRunning {
            stop()
        } else if canStart {
            start()
        }
    }

    /// Removes all panels; they return with their next message.
    func reset() {
        engine.reset()
        // With them goes what they show while muted.
        ports.removeAll()
        refresh()
    }

    func setSelected(_ ports: some Sequence<PortID>, _ isSelected: Bool) {
        if isSelected {
            settings.selectedPorts.formUnion(ports)
        } else {
            settings.selectedPorts.subtract(ports)
        }
    }

    /// Selects all ports of a device, or none when all of them are.
    func toggle(_ group: PortGroup) {
        setSelected(group.ports.map(\.id), group.checkState(selected: settings.selectedPorts) != .on)
    }

    /// An empty name, or the one the source has, removes the user's.
    func rename(_ port: PortID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        settings[port].displayName = name.isEmpty || name == settings.ports[port]?.portName ? nil : name
    }

    /// Takes a rename of another port that is in progress.
    func beginRename(_ port: PortID) {
        guard renaming?.port != port else { return }
        commitRename()
        renaming = Renaming(port: port, text: settings.name(of: port))
    }

    /// Takes the rename of this port, if it is in progress; of any port without one.
    func commitRename(_ port: PortID? = nil) {
        guard let current = renaming, port == nil || current.port == port else { return }
        renaming = nil
        rename(current.port, to: current.text)
    }

    func commitRename(in group: PortGroup) {
        for port in group.ports { commitRename(port.id) }
    }

    func cancelRename() {
        renaming = nil
    }

    /// The user's name of a knob, or the standard one; nil when it has none.
    func name(of knob: KnobKey, on port: PortID) -> String? {
        settings[port][knob] ?? Formatting.standardName(knob.control)
    }

    /// An empty name, or the standard one, removes the user's.
    func rename(_ knob: KnobKey, on port: PortID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        settings[port][knob] = name.isEmpty || name == Formatting.standardName(knob.control) ? nil : name
    }

    /// Takes a rename of another knob that is in progress.
    func beginRename(_ knob: KnobKey, in section: SectionID, on port: PortID) {
        commitKnobRename()
        knobRenaming = KnobRenaming(port: port, section: section, knob: knob, text: name(of: knob, on: port) ?? "")
    }

    /// Takes the rename of a knob that is in progress, if it is one of `knob` there; of any without one.
    func commitKnobRename(_ knob: KnobKey? = nil, in section: SectionID? = nil, on port: PortID? = nil) {
        guard let current = knobRenaming, knob == nil || current.knob == knob,
              section == nil || current.section == section, port == nil || current.port == port
        else { return }
        knobRenaming = nil
        rename(current.knob, on: current.port, to: current.text)
    }

    func cancelKnobRename() {
        knobRenaming = nil
    }

    /// The user began or ended to scroll the canvas.
    func userScrolling(_ isScrolling: Bool) {
        follow.userScrolling(isScrolling, now: ProcessInfo.processInfo.systemUptime)
    }

    /// The panels are no longer on the canvas.
    func canvasDisappeared() {
        follow.canvasDisappeared(now: ProcessInfo.processInfo.systemUptime)
    }

    /// The canvas moved, for whatever reason.
    func canvasMoved() {
        follow.moved(now: ProcessInfo.processInfo.systemUptime)
    }

    /// Takes a rename in progress and writes settings that wait to be written. To be called when
    /// the app quits.
    func saveSettings() {
        commitRename()
        commitKnobRename()
        store.flush()
    }

    /// The user has read it.
    func dismissSettingsNotice() {
        keptSettings = nil
    }

    /// To be called after every change of the MIDI setup. Reads the list of sources itself, as an
    /// older one could tell the engine that a port has gone that is back already.
    func sourcesChanged() {
        sources = readSources()
        reportAvailability()
        // May change the selection, if a port has a new ID.
        var adopted = settings
        adopted.adopt(sources)
        if adopted != settings {
            settings = adopted
        } else {
            updatePortGroups()
            refresh()
        }
    }

    /// Brings everything up to date, and returns whether anything changed. Cheap when nothing did.
    @discardableResult
    func refresh() -> Bool {
        var hasChanged = false
        // It may have been moved when others were saved.
        if keptSettings != nil, let kept = store.keptFile, kept != keptSettings { keptSettings = kept }
        let summaries = engine.summaries().filter { settings.selectedPorts.contains($0.id) }
        let known = Set(summaries.map(\.id))
        for id in ports.keys where !known.contains(id) { ports[id] = nil }
        for summary in summaries {
            let panel = ports[summary.id] ?? PanelModel(
                id: summary.id, name: settings.name(of: summary.id), settings: settings[summary.id], time: time
            )
            ports[summary.id] = panel
            panel.update(summary, panel.needsRead(summary) ? engine.read(summary.id) { PortSnapshot($0) } : nil)
        }
        // After reading, so that no message is newer.
        let now = engine.now
        // While stopped, `now` stands still.
        if isRunning { wallClock.sample(host: now, wall: Date.now.timeIntervalSince1970) }
        updateGrid(now)
        for panel in ports.values {
            if panel.rebuildIfNeeded(time: time) { hasChanged = true }
            panel.updateTime(now: now, isRunning: isRunning)
        }
        if updateLists(now) { hasChanged = true }
        updateFollow(now)
        return hasChanged
    }

    // MARK: Queries

    /// What the roll of a section shows as "now", and its grid; for each frame.
    func displayTime(_ section: SectionModel) -> DisplayTime {
        section.frozenTime ?? DisplayTime(now: engine.now, grid: time.grid)
    }

    /// A page of a port's log, newest first, starting below the entry `before` and ending above `after`.
    /// It has the kinds the filter lets through; that of a muted panel is as it was when it was muted.
    func log(_ port: PortID, limit: Int, before: Int? = nil, after: Int? = nil) -> [LogEntry] {
        let kinds = settings[port].enabledKinds
        var end = before
        let newest = ports[port]?.newestLogEntry
        if let newest { end = min(end ?? .max, newest + 1) }
        return engine.read(port) {
            $0.history.entries(matching: kinds, limit: limit, before: end, after: after, asOf: newest)
        } ?? []
    }

    /// When a message arrived; nil before anything was monitored.
    func date(of time: Double) -> Date? { wallClock.date(of: time) }

    /// The given entries, for the raw messages of a composed line; those that are no longer kept are left out.
    func logEntries(_ port: PortID, ids: [Int]) -> [LogEntry] {
        engine.read(port) { state in ids.compactMap { state.history.entry(id: $0) } } ?? []
    }

    // MARK: Changes

    private func settingsChanged(from old: AppSettings) {
        guard settings != old else { return }
        store.save(settings)
        activity.keepsDisplayAwake = settings.keepDisplayAwake
        if settings.selectedPorts != old.selectedPorts { engine.setSelection(settings.selectedPorts) }
        for panel in ports.values {
            panel.update(name: settings.name(of: panel.id), settings: settings[panel.id], time: time)
        }
        updatePortGroups()
        refresh()
    }

    private func updatePortGroups() {
        portGroups = PortGroup.groups(of: sources, settings: settings)
    }

    /// Tells the engine of the ports that went away or offline, and of those that came back. Also
    /// of the ones that are not selected, so that it knows when they are.
    private func reportAvailability() {
        let online = Set(sources.filter(\.isOnline).map(\.id))
        for id in online.union(sources.map(\.id)).union(settings.selectedPorts).union(isAvailable.keys) {
            let wasAvailable = isAvailable[id] ?? true
            isAvailable[id] = online.contains(id)
            if wasAvailable, !online.contains(id) { engine.portDisappeared(id) }
            if !wasAvailable, online.contains(id) { engine.portReappeared(id) }
        }
    }

    private func updateGrid(_ now: Double) {
        let candidates = ports.values.map {
            MainClock.Candidate(
                id: $0.id, firstSeen: $0.firstSeen, isOnline: $0.isOnline, isRunning: $0.live.clock.isRunning(now: now)
            )
        }
        gridPort = MainClock.port(chosen: settings.mainClock, among: candidates)
        time = DisplayTime(now: now, grid: gridPort.flatMap { ports[$0]?.live.clock })
    }

    /// Returns whether anything changed.
    private func updateLists(_ now: Double) -> Bool {
        let seen = ports.values.filter { $0.firstSeen != nil }
            .sorted { ($0.firstSeen ?? 0, $0.id.rawValue) < ($1.firstSeen ?? 0, $1.id.rawValue) }
        let newPanels = seen.filter(\.hasPanel)
        // Panels are not `Equatable`, so setting the same ones would notify the observers.
        let hasNewPanels = !newPanels.elementsEqual(panels, by: ===)
        if hasNewPanels { panels = newPanels }
        let old = (clockPorts, activePorts, portStatus)
        clockPorts = seen.filter { $0.live.seenKinds[.clock] != nil }.map(\.id)
        activePorts = Set(
            seen.filter { isRunning && ActivityLamp.isLit(lastActivity: $0.lastActivity, now: now) }.map(\.id)
        )
        portStatus = ports.compactMapValues { panel in
            panel.linkFailed || panel.lost > 0 ? PortStatus(linkFailed: panel.linkFailed, lost: panel.lost) : nil
        }
        return hasNewPanels || old != (clockPorts, activePorts, portStatus)
    }

    private func updateFollow(_ now: Double) {
        guard isRunning, settings.followActivity else { return }
        let candidates = shownPanels.map { FollowActivity.Candidate(id: $0.id, lastActivity: $0.shownActivity) }
        guard let port = follow.target(among: candidates, now: now) else { return }
        scrollRequest = ScrollRequest(port: port, number: (scrollRequest?.number ?? 0) + 1)
    }
}
