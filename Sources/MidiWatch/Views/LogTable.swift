import AppKit
import MidiWatchCore
import SwiftUI

/// The rows of a log. A table of AppKit, because SwiftUI only estimates the height of rows it has
/// not drawn, and then neither the end nor the place the user scrolled to stays exact while rows come.
struct LogTable: NSViewRepresentable {

    let rows: [LogEntry]
    let expanded: [Int: [LogEntry]]
    let isFollowing: Bool
    let showsGroup: Bool
    let log: LogModel
    let date: (Double) -> Date?

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scrollView }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.show(self)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {

        let scrollView = LogScrollView()
        private let table = NSTableView()
        private var shown: LogTable?
        /// The rows move by themselves, not by the user.
        private var isAdjusting = false

        override init() {
            super.init()
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            table.headerView = nil
            table.style = .plain
            table.intercellSpacing = .zero
            table.backgroundColor = .clear
            table.selectionHighlightStyle = .none
            table.focusRingType = .none
            table.dataSource = self
            table.delegate = self
            scrollView.documentView = table
            scrollView.drawsBackground = false
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.horizontalScrollElasticity = .none
            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scrollView.contentView
            )
        }

        /// The rows in view stay where they are, unless the log follows its end.
        func show(_ new: LogTable) {
            let place = new.isFollowing ? nil : firstVisible
            shown = new
            adjust {
                table.reloadData()
                table.tile()
                if let place, let row = new.rows.firstIndex(where: { $0.id >= place.id }) {
                    scroll(to: table.rect(ofRow: row).minY + place.offset)
                } else if new.isFollowing {
                    scroll(to: table.frame.height - scrollView.contentView.bounds.height)
                }
            }
        }

        /// The uppermost row in view, and how far it is scrolled out of it.
        private var firstVisible: (id: Int, offset: Double)? {
            let top = scrollView.contentView.bounds.minY
            let row = table.row(at: CGPoint(x: 1, y: max(top, 0)))
            guard let rows = shown?.rows, rows.indices.contains(row) else { return nil }
            return (rows[row].id, Double(top - table.rect(ofRow: row).minY))
        }

        private func scroll(to y: Double) {
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: max(y, 0)))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        private func adjust(_ body: () -> Void) {
            isAdjusting = true
            body()
            isAdjusting = false
        }

        @objc private func moved() {
            guard !isAdjusting, let shown, !shown.rows.isEmpty else { return }
            let clip = scrollView.contentView.bounds
            // Before it has its size, or while that changes, it is not the user either.
            guard clip.height > 0 else { return }
            shown.log.scrolled(to: LogScroll(offset: clip.minY, contentHeight: table.frame.height, height: clip.height))
        }

        // MARK: The table

        func numberOfRows(in tableView: NSTableView) -> Int { shown?.rows.count ?? 0 }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard let entry = shown?.rows[row] else { return LogColumns.rowHeight }
            return LogRow.height(entry, rawCount: shown?.expanded[entry.id]?.count ?? 0)
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let shown else { return nil }
            let entry = shown.rows[row]
            let content = LogRow(
                entry: entry, raw: shown.expanded[entry.id], showsGroup: shown.showsGroup, date: shown.date,
                toggle: { [log = shown.log] in log.toggle(entry) }
            )
            let identifier = NSUserInterfaceItemIdentifier("row")
            if let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSHostingView<LogRow> {
                view.rootView = content
                return view
            }
            let view = NSHostingView(rootView: content)
            view.identifier = identifier
            view.sizingOptions = []
            return view
        }
    }
}

/// Leaves scrolling to the canvas when there is nothing to scroll here.
final class LogScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if let documentView, documentView.frame.height > contentView.bounds.height {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}
