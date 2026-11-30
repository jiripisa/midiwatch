import AppKit
import MidiWatchCore
import MidiWatchLayout

/// All rows of a log, of which it draws those in view, in one go. What can be pressed or read in a row
/// belongs to its entry and stays the same while the entry is in view, whatever comes.
final class LogDocument: NSView {

    private let log: LogModel
    private(set) var stack = RowStack()
    var showsGroup: Bool {
        didSet {
            guard showsGroup != oldValue else { return }
            texts.removeAll()
            showVisible(isChanged: true)
        }
    }
    private let drawing = LogDrawing()
    /// Of the rows in view, by entry.
    private var texts: [Int: LogRowText] = [:]
    private var chevrons: [Int: LogButton] = [:]
    private var copies: [Int: LogButton] = [:]
    private var elements: [Int: LogRowElement] = [:]
    private var shown: Range<Int> = 0..<0
    private var shownRect = CGRect.zero

    override var isFlipped: Bool { true }

    init(_ log: LogModel, showsGroup: Bool) {
        self.log = log
        self.showsGroup = showsGroup
        super.init(frame: .zero)
        addSubview(drawing)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    // MARK: Rows

    private func height(_ entry: LogEntry) -> Double {
        LogRowText.height(entry, rawCount: log.expanded[entry.id]?.count ?? 0)
    }

    func reload() {
        stack = RowStack(heights: log.pager.rows.lazy.map(height))
        forget()
        fitHeight()
    }

    /// To be called after the rows of the log have changed. Far above its end, the document need not get
    /// longer at once for rows that come there; see `fitIfNear`.
    func apply(_ rows: LogChange.Rows) {
        if !rows.removed.isEmpty { stack.remove(rows.removed) }
        if rows.prepended > 0 { stack.prepend(log.pager.rows.prefix(rows.prepended).map(height)) }
        stack.append(log.pager.rows.suffix(rows.appended).lazy.map(height))
        if rows.removed.isEmpty, rows.prepended == 0 { fitIfNear() } else { fitHeight() }
    }

    /// It has its whole height.
    var isFitted: Bool { frame.height == stack.height }

    /// Nearer than this to its end the document has its whole height.
    private static let nearEnd = 500.0

    func fitIfNear() {
        guard let clip = superview as? NSClipView, clip.bounds.maxY < frame.height - Self.nearEnd else { return fitHeight() }
    }

    /// To be called after a row has another content.
    func rowChanged(_ id: Int) {
        let row = log.pager.place(of: id)
        guard stack.count > row, log.pager.rows[row].id == id else { return }
        stack.setHeight(height(log.pager.rows[row]), of: row)
        texts[id] = nil
        fitHeight()
        showVisible(isChanged: true)
    }

    func fitHeight() {
        if frame.height != stack.height { setFrameSize(CGSize(width: frame.width, height: stack.height)) }
    }

    private func forget() {
        texts.removeAll()
        elements.removeAll()
        for button in Array(chevrons.values) + Array(copies.values) { button.removeFromSuperview() }
        chevrons.removeAll()
        copies.removeAll()
        shown = 0..<0
    }

    func frame(of row: Int) -> CGRect {
        CGRect(x: 0, y: stack.top(of: row), width: bounds.width, height: stack.height(of: row))
    }

    // MARK: What is in view

    /// Shows the rows in view. `isChanged` when others, or other contents, may be in the same place.
    func showVisible(isChanged: Bool = false) {
        guard let clip = superview as? NSClipView else { return }
        let rect = clip.bounds
        guard isChanged || rect != shownRect else { return }
        shownRect = rect
        shown = stack.rows(from: rect.minY, to: rect.maxY)
        let entries = log.pager.rows[shown]
        let ids = Set(entries.map(\.id))
        texts = texts.filter { ids.contains($0.key) }
        elements = elements.filter { ids.contains($0.key) }
        dropButtons(&chevrons, outside: ids)
        dropButtons(&copies, outside: ids)
        for (row, entry) in zip(shown, entries) {
            let text = texts[entry.id] ?? LogRowText(entry, raw: log.expanded[entry.id], showsGroup: showsGroup, date: log.date)
            texts[entry.id] = text
            showChevron(entry, row)
            showCopy(entry, row)
        }
        drawing.frame = rect
        drawing.rows = zip(shown, entries).compactMap { row, entry in
            texts[entry.id].map { (top: stack.top(of: row) - rect.minY, text: $0) }
        }
    }

    private func dropButtons(_ buttons: inout [Int: LogButton], outside ids: Set<Int>) {
        for (id, button) in buttons where !ids.contains(id) {
            // While it is pressed, its action is still to come.
            guard !button.isPressed else { continue }
            button.removeFromSuperview()
            buttons[id] = nil
        }
    }

    private func showChevron(_ entry: LogEntry, _ row: Int) {
        guard !entry.rawIDs.isEmpty else { return }
        let isOpen = log.expanded[entry.id] != nil
        let button = chevrons[entry.id] ?? makeButton { [log] in log.toggle(entry.id) }
        chevrons[entry.id] = button
        if button.image == nil || button.isOpen != isOpen {
            button.isOpen = isOpen
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.image = isOpen ? Self.openImage : Self.closedImage
            button.contentTintColor = .labelColor
            button.toolTip = isOpen ? "Hide the controllers it was sent with" : "Show the controllers it was sent with"
            button.setAccessibilityLabel("Raw messages of \(Formatting.log(entry).message)")
            button.setAccessibilityValue(isOpen ? "Shown" : "Hidden")
        }
        place(button, CGRect(
            x: LogColumns.padding - 2, y: stack.top(of: row), width: LogColumns.disclosure, height: LogColumns.rowHeight
        ))
    }

    private func showCopy(_ entry: LogEntry, _ row: Int) {
        guard let sysEx = entry.keptSysEx else {
            // Its content was dropped.
            copies.removeValue(forKey: entry.id)?.removeFromSuperview()
            return
        }
        let button = copies[entry.id] ?? makeButton { [log] in log.copySysEx(entry.id) }
        if copies[entry.id] == nil {
            copies[entry.id] = button
            button.title = "Copy"
            button.controlSize = .mini
            button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .mini))
            button.toolTip = "Copy all \(sysEx.extent.size) bytes as hexadecimal numbers"
            button.setAccessibilityLabel("Copy the SysEx message")
            button.sizeToFit()
        }
        place(button, CGRect(
            x: bounds.width - LogColumns.trailing - button.frame.width, y: stack.top(of: row) + LogColumns.rowHeight - 1,
            width: button.frame.width, height: button.frame.height
        ))
    }

    private func place(_ button: NSButton, _ frame: CGRect) {
        if button.frame != frame { button.frame = frame }
    }

    private func makeButton(_ onPress: @escaping () -> Void) -> LogButton {
        let button = LogButton(onPress)
        button.onHold = { [log] in $0 ? log.hold() : log.release() }
        addSubview(button)
        return button
    }

    private static let closedImage = symbol("chevron.right")
    private static let openImage = symbol("chevron.down")

    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
    }

    // MARK: Keyboard and accessibility

    // The scroll view takes the keys that scroll.
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard let scroll = enclosingScrollView else { return super.keyDown(with: event) }
        // The scroll view's own way goes, in steps, to where the end was.
        if event.specialKey == .end { scroll.scrollToEndOfDocument(nil) } else { scroll.keyDown(with: event) }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }

    /// The rows in view, each with its buttons.
    override func accessibilityChildren() -> [Any]? {
        shown.flatMap { row -> [Any] in
            guard log.pager.rows.indices.contains(row) else { return [] }
            let id = log.pager.rows[row].id
            let element = elements[id] ?? LogRowElement(id, self)
            elements[id] = element
            return [element] + [chevrons[id], copies[id]].compactMap(\.self)
        }
    }

    fileprivate func spoken(_ id: Int) -> String? { texts[id]?.spoken }

    fileprivate func screenFrame(_ id: Int) -> CGRect {
        let row = log.pager.place(of: id)
        guard row < stack.count else { return .zero }
        return NSAccessibility.screenRect(fromView: self, rect: frame(of: row))
    }
}

/// A row for VoiceOver, which asks on the main thread.
private final class LogRowElement: NSAccessibilityElement {

    private let id: Int
    private weak var document: LogDocument?

    init(_ id: Int, _ document: LogDocument) {
        self.id = id
        self.document = document
        super.init()
        setAccessibilityRole(.staticText)
        setAccessibilityParent(document)
    }

    override func accessibilityValue() -> Any? {
        let id = id
        let document = document
        return MainActor.assumeIsolated { document?.spoken(id) }
    }

    override func accessibilityFrame() -> NSRect {
        let id = id
        let document = document
        return MainActor.assumeIsolated { document?.screenFrame(id) ?? .zero }
    }
}

/// Keeps the rows under it while it is pressed; they would move away with the next messages.
final class LogButton: NSButton {

    var onHold: (Bool) -> Void = { _ in }
    var isOpen = false
    private(set) var isPressed = false
    private let onPress: () -> Void

    init(_ onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        title = ""
        target = self
        action = #selector(pressed)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    @objc private func pressed() {
        onPress()
    }

    /// Returns when the mouse button is up again.
    override func mouseDown(with event: NSEvent) {
        isPressed = true
        onHold(true)
        super.mouseDown(with: event)
        isPressed = false
        onHold(false)
    }
}

/// The texts of the rows in view.
private final class LogDrawing: NSView {

    var rows: [(top: Double, text: LogRowText)] = [] {
        didSet {
            let isSame = rows.elementsEqual(oldValue) { $0.top == $1.top && $0.text == $1.text }
            if !isSame { needsDisplay = true }
        }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    private static let text = MonospacedText(size: 11)
    private static let hex = MonospacedText(size: 10)

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let primary = NSColor.labelColor.cgColor, secondary = NSColor.secondaryLabelColor.cgColor
        for row in rows {
            if let marker = row.text.marker {
                context.setFillColor(row.text.isLoss ? NSColor.systemOrange.cgColor : secondary)
                draw(marker: marker, row.top, context)
                continue
            }
            var y = row.top
            for (index, line) in row.text.lines.enumerated() {
                context.setFillColor(index == 0 ? primary : secondary)
                draw(line, y, context)
                y += LogColumns.rowHeight
                guard index == 0, !row.text.hex.isEmpty else { continue }
                // The bytes belong to the first line; a SysEx message has no other.
                context.setFillColor(secondary)
                for hex in row.text.hex {
                    Self.hex.draw(
                        hex, x: LogColumns.padding + LogColumns.disclosure, y: y, height: LogColumns.hexLineHeight,
                        width: bounds.width, in: context
                    )
                    y += LogColumns.hexLineHeight
                }
            }
        }
    }

    private func draw(_ line: LogRowText.Line, _ y: Double, _ context: CGContext) {
        func draw(_ text: String, _ x: Double, _ width: Double) {
            Self.text.draw(text, x: x, y: y, height: LogColumns.rowHeight, width: width, in: context)
        }
        var x = LogColumns.padding + LogColumns.disclosure
        draw(line.time, x, LogColumns.time)
        x += LogColumns.time + LogColumns.spacing
        draw(line.channel, x, LogColumns.channel)
        x += LogColumns.channel + LogColumns.spacing
        // The value is whole if it can be, and the message has the rest.
        let end = bounds.width - LogColumns.trailing
        let valueWidth = min(Self.text.width(line.value), max(end - x, 0))
        draw(line.value, end - valueWidth, valueWidth)
        draw(line.message, x, end - valueWidth - LogColumns.spacing - x)
    }

    private func draw(marker: String, _ top: Double, _ context: CGContext) {
        let width = Self.hex.width(marker)
        let start = ((bounds.width - width) / 2).rounded(), end = bounds.width - LogColumns.trailing
        Self.hex.draw(marker, x: start, y: top, height: LogColumns.rowHeight, width: width, in: context)
        context.setFillColor(NSColor(Theme.panelEdge.color).cgColor)
        let y = top + (LogColumns.rowHeight / 2).rounded()
        context.fill(CGRect(x: LogColumns.padding, y: y, width: max(start - 8 - LogColumns.padding, 0), height: 1))
        context.fill(CGRect(x: start + width + 8, y: y, width: max(end - start - width - 8, 0), height: 1))
    }
}
