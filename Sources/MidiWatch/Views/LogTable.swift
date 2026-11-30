import AppKit
import MidiWatchCore
import SwiftUI

/// The rows of a log. Of AppKit, because SwiftUI only estimates the height of rows it has not drawn, and
/// then neither the end nor the place the user scrolled to stays exact while rows come; and because rows
/// that are views, also those of `NSTableView`, take several milliseconds when all in view are new.
/// The log tells it what changed, past SwiftUI; only that is done.
struct LogTable: NSViewRepresentable {

    let log: LogModel
    let showsGroup: Bool

    func makeNSView(context: Context) -> LogScrollView { LogScrollView(log, showsGroup: showsGroup) }

    func updateNSView(_ view: LogScrollView, context: Context) {
        view.document.showsGroup = showsGroup
    }
}

final class LogScrollView: NSScrollView {

    let document: LogDocument
    let log: LogModel
    /// The rows move by themselves, not by the user.
    private var isAdjusting = false

    init(_ log: LogModel, showsGroup: Bool) {
        self.log = log
        document = LogDocument(log, showsGroup: showsGroup)
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        horizontalScrollElasticity = .none
        documentView = document
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(willScroll), name: NSScrollView.willStartLiveScrollNotification, object: self
        )
        log.onEnd = { [weak self] in
            self?.adjust {
                $0.scrollToEnd()
                $0.document.showVisible()
            }
        }
        log.onChange = { [weak self] in self?.apply($0) }
        log.onRowChange = { [weak self] id in
            self?.adjust { $0.document.rowChanged(id) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    // MARK: Changes

    /// The rows in view stay where they are, unless the log follows its end.
    private func apply(_ change: LogChange) {
        adjust { view in
            switch change {
            case .reload:
                view.document.reload()
            case .rows(let rows):
                // What comes below the rows in view moves nothing. What goes or comes above does.
                let top = view.contentView.bounds.minY
                let place = view.placeAfter(rows, of: top)
                view.document.apply(rows)
                if let place, !view.log.isFollowing { view.scroll(toY: place) }
            }
            if view.log.isFollowing { view.scrollToEnd() }
            view.document.showVisible(isChanged: view.changesVisible(change))
        }
        // The end may have come into view.
        if !log.isFollowing, contentView.bounds.maxY >= document.frame.height, document.isFitted { reportScroll() }
    }

    /// Where `top` will be after a change, nil when it stays. To be called before the change is applied.
    private func placeAfter(_ rows: LogChange.Rows, of top: Double) -> Double? {
        let stack = document.stack
        guard rows.prepended > 0 || !rows.removed.isEmpty, let first = stack.row(at: top) else { return nil }
        let above = rows.removed.reduce(0) { $1 < first ? $0 + stack.height(of: $1) : $0 }
        let added = log.pager.rows.prefix(rows.prepended).reduce(0) {
            $0 + LogRowText.height($1, rawCount: log.expanded[$1.id]?.count ?? 0)
        }
        // Of a first row that goes, the next one takes the place.
        let start = rows.removed.contains(first) ? stack.top(of: first) : top
        return start - above + added
    }

    /// Rows that come only below those in view change nothing there.
    private func changesVisible(_ change: LogChange) -> Bool {
        guard case .rows(let rows) = change, rows.prepended == 0, rows.removed.isEmpty else { return true }
        return document.stack.top(of: document.stack.count - rows.appended) < contentView.bounds.maxY
    }

    private func adjust(_ body: (LogScrollView) -> Void) {
        let wasAdjusting = isAdjusting
        isAdjusting = true
        body(self)
        isAdjusting = wasAdjusting
    }

    // MARK: Scrolling

    /// As far as it goes.
    private func scroll(toY y: Double) {
        let y = max(min(y, document.frame.height - contentView.bounds.height), 0)
        guard contentView.bounds.minY != y else { return }
        contentView.scroll(to: CGPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
    }

    private func scrollToEnd() {
        document.fitHeight()
        scroll(toY: document.frame.height - contentView.bounds.height)
    }

    override func scrollToEndOfDocument(_ sender: Any?) {
        log.follow()
    }

    /// Before the user scrolls, so that the end they see is the true one.
    @objc private func willScroll() {
        adjust { $0.document.fitHeight() }
    }

    @objc private func moved() {
        // To the end it had: what has come below it is to be shown, too.
        let isAtOldEnd = !isAdjusting && !document.isFitted && contentView.bounds.maxY >= document.frame.height
        adjust { view in
            if isAtOldEnd { view.scrollToEnd() } else { view.document.fitIfNear() }
        }
        document.showVisible()
        if !isAdjusting { reportScroll() }
    }

    private func reportScroll() {
        let clip = contentView.bounds
        guard !log.isEmpty, clip.height > 0 else { return }
        log.scrolled(to: LogScroll(offset: clip.minY, contentHeight: document.frame.height, height: clip.height))
    }

    /// Its size comes after the first rows.
    override func tile() {
        super.tile()
        adjust { view in
            if view.document.frame.width != view.contentView.bounds.width {
                view.document.setFrameSize(CGSize(width: view.contentView.bounds.width, height: view.document.frame.height))
            }
            if view.log.isFollowing { view.scrollToEnd() }
            view.document.showVisible()
        }
    }

    /// Leaves scrolling to the canvas when there is nothing to scroll here.
    override func scrollWheel(with event: NSEvent) {
        if document.frame.height > contentView.bounds.height {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}
