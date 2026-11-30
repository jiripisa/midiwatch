import AppKit
import MidiWatchCore
import Observation

/// The log of a panel while it is open. It follows the panel by itself and tells the table what has
/// changed; the views observe only whether it follows its end and whether it is empty.
@MainActor
@Observable
final class LogModel {

    /// Seconds between two queries while messages keep coming.
    static let interval = 0.1

    private(set) var isFollowing = true
    private(set) var isEmpty = true
    @ObservationIgnored private(set) var pager = LogPager()
    /// The composed lines that show their raw messages, which do not change any more.
    @ObservationIgnored private(set) var expanded: [Int: [LogEntry]] = [:]
    /// Called after the rows have changed.
    @ObservationIgnored var onChange: (LogChange) -> Void = { _ in }
    /// Called when it is to show its end, after the changes.
    @ObservationIgnored var onEnd: () -> Void = {}
    /// Called after a row has another content.
    @ObservationIgnored var onRowChange: (_ id: Int) -> Void = { _ in }
    /// Takes a copied text.
    @ObservationIgnored var copyText: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// How often it asked for entries; for tests.
    @ObservationIgnored private(set) var queries = 0

    @ObservationIgnored private let panel: PanelModel
    @ObservationIgnored private weak var model: MonitorModel?
    @ObservationIgnored private var lastUpdate: ContinuousClock.Instant?
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var wait: Task<Void, Never>?

    init(_ panel: PanelModel, _ model: MonitorModel) {
        self.panel = panel
        self.model = model
        update()
        watch()
    }

    isolated deinit {
        wait?.cancel()
    }

    // MARK: Keeping up

    /// Asks for what is new with the next change of the version, at once or a little later, and so on.
    private func watch() {
        withObservationTracking {
            _ = panel.logVersion
        } onChange: { [weak self] in
            // Called before the change.
            Task { @MainActor in self?.versionChanged() }
        }
    }

    private func versionChanged() {
        wait = Task { [weak self] in
            if let last = self?.lastUpdate {
                try? await Task.sleep(until: last + .seconds(Self.interval))
            }
            guard !Task.isCancelled, let self else { return }
            self.update()
            self.watch()
        }
    }

    private func update() {
        guard !isHeld else { return }
        lastUpdate = .now
        changed(pager.update(panel.logVersion, fetch))
    }

    /// While a mouse button is down on a row, the rows stay under it.
    func hold() {
        isHeld = true
    }

    func release() {
        isHeld = false
        update()
    }

    private func changed(_ change: LogChange?) {
        isFollowing = pager.isFollowing
        isEmpty = pager.rows.isEmpty
        if change == .reload { expanded.removeAll() }
        if let change { onChange(change) }
    }

    private func fetch(_ limit: Int, _ before: Int?, _ after: Int?) -> [LogEntry] {
        queries += 1
        return model?.log(panel.id, limit: limit, before: before, after: after) ?? []
    }

    // MARK: What the user does

    /// The user scrolled.
    func scrolled(to scroll: LogScroll) {
        if scroll.isAtEnd {
            if !pager.isFollowing { follow() }
            return
        }
        if pager.isFollowing {
            pager.stopFollowing()
            changed(nil)
        }
        if scroll.isNearTop, pager.hasOlder { changed(pager.loadOlder(fetch)) }
    }

    /// Shows the newest again.
    func follow() {
        changed(pager.follow(panel.logVersion, fetch))
        onEnd()
    }

    /// Shows or hides the raw messages of a composed line.
    func toggle(_ id: Int) {
        if expanded.removeValue(forKey: id) == nil {
            guard let entry = row(id), !entry.rawIDs.isEmpty else { return }
            expanded[id] = model?.logEntries(panel.id, ids: entry.rawIDs) ?? []
        }
        onRowChange(id)
    }

    /// Copies all of a SysEx message. If the history has dropped its content meanwhile, the row says so.
    func copySysEx(_ id: Int) {
        guard let row = row(id), let extent = row.sysEx else { return }
        // The row has the content of a short message itself.
        for entry in [row, model?.logEntries(panel.id, ids: [id]).first].compactMap(\.self) {
            if case .sysEx(let content) = entry.message, content.count == extent.length {
                return copyText(Formatting.sysEx(content, extent))
            }
        }
        if let entry = model?.logEntries(panel.id, ids: [id]).first {
            pager.replace(entry)
            onRowChange(id)
        }
    }

    private func row(_ id: Int) -> LogEntry? {
        let place = pager.place(of: id)
        return pager.rows.indices.contains(place) && pager.rows[place].id == id ? pager.rows[place] : nil
    }

    func date(of time: Double) -> Date? { model?.date(of: time) }
}
