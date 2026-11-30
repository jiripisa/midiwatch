import MidiWatchCore
import MidiWatchLayout
import Observation

/// The time a roll shows as "now", and the clock its grid follows; without one it is in seconds.
struct DisplayTime: Sendable {
    let now: Double
    let grid: ClockTracker?
}

/// What was shown at the moment of muting.
struct FrozenData {
    let port: PortSnapshot
    let time: DisplayTime
}

/// One section of a panel. What is set to the value it has already does not notify its observers
/// (`@Observable` compares what is `Equatable`), so a view redraws only for what it really shows.
@MainActor
@Observable
final class SectionModel: Identifiable {

    let id: SectionID
    private(set) var settings: SectionSettings
    /// Minimised to a strip.
    private(set) var isHidden = false
    private(set) var content: SectionContent
    // The parts of `content` that some views need alone: the keys change far more often.
    private(set) var hasNotes = false
    private(set) var playedOctaves = PlayedOctaves()
    private(set) var knobs: [KnobState] = []
    private(set) var lastMovedKnob: KnobKey?
    private(set) var indicators: [ChannelIndicators] = []
    /// The activity lamp; dark while the section or its panel is muted.
    private(set) var isActive = false
    /// How many seconds the roll is scrolled back; 0 while it is live.
    private(set) var scrollBack = 0.0
    /// How far it can be scrolled back, as the kept messages reach; 0 while it is live.
    private(set) var scrollLimit = 0.0
    /// For the roll to ask as it draws; nil when there is none. Not observed, see `content`.
    @ObservationIgnored private(set) var roll: RollSource?
    /// Set while muted, by the section itself or by its panel.
    @ObservationIgnored private(set) var frozenTime: DisplayTime?
    /// Where the roll begins; nil before the first note.
    @ObservationIgnored private(set) var origin: Double?
    @ObservationIgnored private var lastActivity = 0.0
    @ObservationIgnored private var oldestTime: Double?
    /// The end of the roll that `scrollBack` counts from.
    @ObservationIgnored private var end: Double?

    init(_ id: SectionID) {
        self.id = id
        settings = SectionSettings()
        content = SectionContent(id, PortSnapshot(), enabled: [])
    }

    /// `origin` says where a roll with that first note begins.
    func update(
        _ port: PortSnapshot, _ portSettings: PortSettings, channelCount: Int, frozenTime: DisplayTime?, origin: (Double) -> Double
    ) {
        roll = RollSource(id, port, enabled: portSettings.enabledKinds)
        self.frozenTime = frozenTime
        lastActivity = port.lastActivity(of: id)
        settings = portSettings[id]
        isHidden = SectionRules.isHidden(id, settings, channelCount: channelCount)
        content = SectionContent(id, port, enabled: portSettings.enabledKinds)
        self.origin = content.firstNote.map(origin)
        // The clock of the beat that the roll begins with is not kept.
        oldestTime = port.oldestTime.map { oldest in
            guard let start = self.origin, let firstNote = content.firstNote, oldest <= firstNote else { return oldest }
            return min(oldest, start)
        }
        hasNotes = content.hasNotes
        var octaves = playedOctaves
        octaves.add(content.playedNotes)
        playedOctaves = octaves
        knobs = content.knobs
        lastMovedKnob = content.lastMovedKnob
        indicators = content.indicators
    }

    func updateTime(now: Double, isRunning: Bool) {
        let isLive = isRunning && frozenTime == nil
        isActive = isLive && ActivityLamp.isLit(lastActivity: lastActivity, now: now)
        let newEnd = frozenTime?.now ?? now
        scrollLimit = isLive ? 0 : ScrollBack.limit(
            now: newEnd, oldest: oldestTime, origin: settings.view == .leftToRight ? origin : nil, window: settings.window
        )
        // It was another time.
        scroll(to: newEnd == end ? scrollBack : 0)
        end = newEnd
    }

    /// Scrolls the roll, as far as it goes.
    func scroll(to seconds: Double) {
        scrollBack = ScrollBack.clamped(seconds, limit: scrollLimit)
    }
}

/// The panel of one port. It also keeps what is known of a selected port that has no panel yet.
@MainActor
@Observable
final class PanelModel: Identifiable {

    let id: PortID
    private(set) var name: String
    private(set) var settings: PortSettings
    private(set) var sections: [SectionModel] = []
    /// Nil when there has been no clock, or it is filtered out.
    private(set) var clock: ClockDisplay?
    /// Nil when there has been no transport message, or they are filtered out.
    private(set) var transport: TransportDisplay?
    // For the layout, which need not know more of them.
    private(set) var hasClock = false
    private(set) var hasTransport = false
    private(set) var hasPosition = false
    /// The lamp of its strip; dark while muted. A clock does not light it, see `shownActivity`.
    private(set) var isActive = false
    /// The port uses more than one UMP group, so a channel's group is shown.
    private(set) var showsGroups = false
    /// For the log, which asks for its entries when this changes.
    private(set) var logVersion = LogVersion(newest: nil, kinds: [])
    // The state of the port, shown also while muted.
    private(set) var isOnline = false
    /// The source is there but could not be connected.
    private(set) var linkFailed = false
    /// Messages lost since the last reset.
    private(set) var lost = 0

    @ObservationIgnored private(set) var firstSeen: Double?
    @ObservationIgnored private(set) var lastActivity = 0.0
    /// How often the displayed data were built; for tests.
    @ObservationIgnored private(set) var rebuilds = 0

    @ObservationIgnored private var version: Int?
    @ObservationIgnored private(set) var live = PortSnapshot()
    @ObservationIgnored private var frozen: FrozenData?
    /// Of all muted sections, also those the filter hides now.
    @ObservationIgnored private var frozenSections: [SectionID: FrozenData] = [:]
    @ObservationIgnored private var needsRebuild = true
    /// Where the rolls begin, each chosen once. Also of the sections the filter hides now.
    @ObservationIgnored private var origins: [SectionID: (firstNote: Double, start: Double)] = [:]

    /// What is muted from the beginning shows nothing until it is unmuted.
    init(id: PortID, name: String, settings: PortSettings, time: DisplayTime) {
        self.id = id
        self.name = name
        self.settings = settings
        if settings.isMuted { frozen = FrozenData(port: PortSnapshot(), time: time) }
    }

    /// Whether the port has a panel.
    var hasPanel: Bool {
        PanelRules.hasPanel(firstSeen: firstSeen, seen: live.seenKinds.keys, enabled: settings.enabledKinds)
    }

    /// The time of the newest message that the panel shows, 0 when there is none. The clock does not
    /// count, as it never ends.
    var shownActivity: Double {
        guard frozen == nil else { return 0 }
        return live.seenKinds.filter { $0.key != .clock && settings.enabledKinds.contains($0.key) }.values.max() ?? 0
    }

    func needsRead(_ summary: PortSummary) -> Bool { summary.version != version }

    /// `snapshot` is nil when it did not change, see `needsRead`.
    func update(_ summary: PortSummary, _ snapshot: PortSnapshot?) {
        firstSeen = summary.firstSeen
        lastActivity = summary.lastActivity
        isOnline = summary.isOnline
        linkFailed = summary.linkFailed
        lost = summary.lost
        guard let snapshot else { return }
        // The snapshot may be newer than the summary; then the next version only repeats it.
        version = summary.version
        live = snapshot
        needsRebuild = true
    }

    /// `time` is what is displayed now.
    func update(name: String, settings new: PortSettings, time: DisplayTime) {
        self.name = name
        let old = settings
        guard new != old else { return }
        let shown = frozen ?? FrozenData(port: live, time: time)
        if new.isMuted != old.isMuted { frozen = new.isMuted ? shown : nil }
        for section in SectionRules.sections(live.channels, enabled: Set(MessageKind.allCases)) {
            if !new[section].isMuted {
                frozenSections[section] = nil
            } else if !old[section].isMuted {
                frozenSections[section] = shown
            }
        }
        settings = new
        needsRebuild = true
    }

    /// Builds what is displayed, if it may have changed; then it returns true.
    func rebuildIfNeeded(time: DisplayTime) -> Bool {
        guard needsRebuild else { return false }
        needsRebuild = false
        rebuilds += 1
        let port = frozen?.port ?? live
        showsGroups = Set(port.channels.keys.map(\.group)).count > 1
        logVersion = LogVersion(newest: port.newestEntry, kinds: settings.enabledKinds)
        let ids = SectionRules.sections(port.channels, enabled: settings.enabledKinds)
        if ids != sections.map(\.id) {
            let existing = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })
            sections = ids.map { existing[$0] ?? SectionModel($0) }
        }
        for section in sections {
            if settings[section.id].isMuted, frozenSections[section.id] == nil {
                frozenSections[section.id] = FrozenData(port: PortSnapshot(), time: time)
            }
            let shown = frozenSections[section.id] ?? frozen
            section.update(
                shown?.port ?? live, settings, channelCount: ids.count - 1, frozenTime: shown?.time,
                origin: { self.origin(of: section.id, firstNote: $0, grid: (shown?.time ?? time).grid) }
            )
        }
        return true
    }

    private func origin(of section: SectionID, firstNote: Double, grid: ClockTracker?) -> Double {
        if let known = origins[section], known.firstNote == firstNote { return known.start }
        let start = BeatGrid.origin(firstNote: firstNote, clock: grid)
        origins[section] = (firstNote, start)
        return start
    }

    /// Lamps and tempo depend also on the time.
    func updateTime(now: Double, isRunning: Bool) {
        let isLive = isRunning && frozen == nil
        let port = frozen?.port ?? live, shownNow = frozen?.time.now ?? now
        isActive = isLive && ActivityLamp.isLit(lastActivity: shownActivity, now: now)
        clock = ClockDisplay(port, enabled: settings.enabledKinds, now: shownNow, isLive: isLive)
        transport = TransportDisplay(port, enabled: settings.enabledKinds, now: shownNow, isLive: isLive)
        hasClock = clock != nil
        hasTransport = transport != nil
        hasPosition = transport?.position != nil
        for section in sections { section.updateTime(now: now, isRunning: isRunning) }
    }

    /// While muted, the newest log entry to show, -1 for none.
    var newestLogEntry: Int? { frozen.map { $0.port.newestEntry ?? -1 } }
}
