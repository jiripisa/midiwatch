import Foundation
import MidiWatchCore
import Observation

/// The log of a panel while it is open.
@MainActor
@Observable
final class LogModel {

    /// Seconds between two queries while messages keep coming.
    static let interval = 0.1

    private(set) var pager = LogPager()
    /// The composed lines that show their raw messages, which do not change any more.
    private(set) var expanded: [Int: [LogEntry]] = [:]

    @ObservationIgnored private let panel: PanelModel
    @ObservationIgnored private weak var model: MonitorModel?
    @ObservationIgnored private var shown: LogVersion?
    @ObservationIgnored private var wait: Task<Void, Never>?

    init(_ panel: PanelModel, _ model: MonitorModel) {
        self.panel = panel
        self.model = model
    }

    isolated deinit {
        wait?.cancel()
    }

    /// To be called when `logVersion` of the panel has changed. Asks for what is new, at once or a
    /// little later, not for each frame.
    func versionChanged() {
        guard wait == nil, shown != panel.logVersion else { return }
        shown = panel.logVersion
        pager.update(panel.logVersion, fetch)
        wait = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.interval))
            guard !Task.isCancelled else { return }
            self?.wait = nil
            self?.versionChanged()
        }
    }

    /// The user scrolled.
    func scrolled(to scroll: LogScroll) {
        if scroll.isAtEnd {
            if !pager.isFollowing { follow() }
            return
        }
        if pager.isFollowing { pager.stopFollowing() }
        if scroll.isNearTop, pager.hasOlder { pager.loadOlder(fetch) }
    }

    /// Shows the newest again.
    func follow() {
        shown = panel.logVersion
        pager.follow(panel.logVersion, fetch)
    }

    /// Shows or hides the raw messages of a composed line.
    func toggle(_ entry: LogEntry) {
        if expanded.removeValue(forKey: entry.id) == nil {
            expanded[entry.id] = model?.logEntries(panel.id, ids: entry.rawIDs) ?? []
        }
    }

    private func fetch(_ limit: Int, _ before: Int?, _ after: Int?) -> [LogEntry] {
        model?.log(panel.id, limit: limit, before: before, after: after) ?? []
    }
}
