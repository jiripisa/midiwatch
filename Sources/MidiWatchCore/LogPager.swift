import Foundation

/// Changes whenever the log has something new to show.
public struct LogVersion: Equatable, Sendable {
    /// The newest entry of the history to show.
    public let newest: Int?
    /// What the filter lets through.
    public let kinds: Set<MessageKind>

    public init(newest: Int?, kinds: Set<MessageKind>) {
        self.newest = newest
        self.kinds = kinds
    }
}

/// How the rows of a log have changed.
public enum LogChange: Equatable, Sendable {
    /// They are all others.
    case reload
    case rows(Rows)

    public struct Rows: Equatable, Sendable {
        /// The places of rows that went, as they were before.
        public var removed = IndexSet()
        /// The number of rows that came above, after that, and below.
        public var prepended = 0
        public var appended = 0

        public init(removed: IndexSet = IndexSet(), prepended: Int = 0, appended: Int = 0) {
            self.removed = removed
            self.prepended = prepended
            self.appended = appended
        }

        var isEmpty: Bool { removed.isEmpty && prepended == 0 && appended == 0 }
    }
}

/// The part of a port's log that is loaded: the newest page, what came after it, and the older pages
/// the user scrolled to.
///
/// It asks the history only for what it does not have. Following the end it stays small. While the
/// user has scrolled up, it grows, so that nothing moves; only so far, as the user may be away: then
/// there is a hole between the rows and the newest, until it follows again. Of SysEx messages it keeps
/// only what is shown, so that it holds nothing the history has dropped.
public struct LogPager: Sendable {

    /// Entries newest first, at most `limit`, with IDs below `before` and above `after`.
    public typealias Fetch = (_ limit: Int, _ before: Int?, _ after: Int?) -> [LogEntry]

    public static let pageSize = 200
    /// Rows kept while following.
    static let maximumFollowing = 500
    /// Rows added while not following.
    static let maximumNew = 5_000

    /// Oldest first.
    public private(set) var rows: [LogEntry] = []
    /// There may be entries above the rows.
    public private(set) var hasOlder = false
    /// There are entries below the rows that are not loaded.
    public private(set) var hasNewer = false
    /// The end is in view.
    public private(set) var isFollowing = true

    private var version: LogVersion?
    /// Rows that came since it stopped following.
    private var newCount = 0

    public init() {}

    /// The place of a row, or of the first one after it.
    public func place(of id: Int) -> Int {
        var low = 0, high = rows.count
        while low < high {
            let middle = (low + high) / 2
            if rows[middle].id < id { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// Takes in what is new; nil when the rows stay. Asks for nothing when the version is the same.
    public mutating func update(_ new: LogVersion, _ fetch: Fetch) -> LogChange? {
        guard new != version else { return nil }
        let old = version
        version = new
        guard let old, old.kinds == new.kinds, let oldNewest = old.newest, let newest = new.newest, newest >= oldNewest else {
            return reload(fetch)
        }
        return hasNewer ? nil : append(above: max(oldNewest, rows.last?.id ?? oldNewest), fetch)
    }

    /// Adds a page above the rows.
    public mutating func loadOlder(_ fetch: Fetch) -> LogChange? {
        guard hasOlder, let first = rows.first else { return nil }
        let page = load(fetch, Self.pageSize, before: first.id)
        rows.insert(contentsOf: page.reversed(), at: 0)
        hasOlder = page.count == Self.pageSize
        return page.isEmpty ? nil : .rows(.init(prepended: page.count))
    }

    /// The user scrolled up.
    public mutating func stopFollowing() {
        guard isFollowing else { return }
        isFollowing = false
        newCount = 0
    }

    /// The user is back at the end.
    public mutating func follow(_ new: LogVersion, _ fetch: Fetch) -> LogChange? {
        isFollowing = true
        guard hasNewer else { return update(new, fetch) }
        version = new
        return reload(fetch)
    }

    /// In place of the row of the same ID.
    public mutating func replace(_ entry: LogEntry) {
        let place = place(of: entry.id)
        guard rows.indices.contains(place), rows[place].id == entry.id else { return }
        rows[place] = Self.short(entry)
    }

    private static func short(_ entry: LogEntry) -> LogEntry { entry.withContent(atMost: Formatting.sysExShown) }

    private func load(_ fetch: Fetch, _ limit: Int, before: Int? = nil, after: Int? = nil) -> [LogEntry] {
        fetch(limit, before, after).map(Self.short)
    }

    private mutating func reload(_ fetch: Fetch) -> LogChange {
        let page = load(fetch, Self.pageSize)
        rows = page.reversed()
        hasOlder = page.count == Self.pageSize
        hasNewer = false
        isFollowing = true
        return .reload
    }

    private mutating func append(above known: Int, _ fetch: Fetch) -> LogChange? {
        let limit = isFollowing ? Self.pageSize : Self.maximumNew - newCount
        // One more than there is room for shows that there are more.
        let new = load(fetch, limit + 1, after: known)
        guard new.count <= limit else {
            if isFollowing { return reload(fetch) }
            hasNewer = true
            return nil
        }
        var change = LogChange.Rows(appended: new.count)
        // What a new line claims. The rows have their IDs in order.
        for entry in new {
            for id in entry.rawIDs where id != entry.id {
                let place = place(of: id)
                if rows.indices.contains(place), rows[place].id == id { change.removed.insert(place) }
            }
        }
        if isFollowing, rows.count - change.removed.count + new.count > Self.maximumFollowing {
            // Down to a page, with the new ones.
            var kept = rows.count - change.removed.count + new.count
            // (What `IndexSet.insert` returns does not say whether it was there already.)
            for place in rows.indices where kept > Self.pageSize && !change.removed.contains(place) {
                change.removed.insert(place)
                kept -= 1
            }
            hasOlder = true
        }
        for range in change.removed.rangeView.reversed() { rows.removeSubrange(range) }
        rows += new.reversed()
        newCount += new.count
        return change.isEmpty ? nil : .rows(change)
    }
}

/// Where the rows of a log are scrolled to, in points.
public struct LogScroll: Equatable, Sendable {
    /// Less than this from the end is at the end.
    static let tolerance = 4.0
    static let loadDistance = 100.0

    public let offset: Double
    public let contentHeight: Double
    public let height: Double

    public init(offset: Double, contentHeight: Double, height: Double) {
        self.offset = offset
        self.contentHeight = contentHeight
        self.height = height
    }

    /// The newest is in view, so the log follows its end.
    public var isAtEnd: Bool { offset + height >= contentHeight - Self.tolerance }

    /// Near enough to the top to load an older page.
    public var isNearTop: Bool { offset < Self.loadDistance }
}
