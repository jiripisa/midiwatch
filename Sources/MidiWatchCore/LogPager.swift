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

/// The part of a port's log that is loaded: the newest page, what came after it, and the older pages
/// the user scrolled to.
///
/// It asks the history only for what it does not have. Following the end it stays small. While the
/// user has scrolled up, it grows, so that nothing moves; only so far, as the user may be away: then
/// there is a hole between the rows and the newest, until it follows again.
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

    /// Takes in what is new. Asks for nothing when the version is the same.
    public mutating func update(_ new: LogVersion, _ fetch: Fetch) {
        guard new != version else { return }
        let old = version
        version = new
        guard let old, old.kinds == new.kinds, let oldNewest = old.newest, let newest = new.newest, newest >= oldNewest else {
            return reload(fetch)
        }
        if !hasNewer { append(above: max(oldNewest, rows.last?.id ?? oldNewest), fetch) }
    }

    /// Adds a page above the rows.
    public mutating func loadOlder(_ fetch: Fetch) {
        guard hasOlder, let first = rows.first else { return }
        // A part of a composed line is no entry of its own, so none of these can be one.
        let page = fetch(Self.pageSize, first.id, nil)
        rows.insert(contentsOf: page.reversed(), at: 0)
        hasOlder = page.count == Self.pageSize
    }

    /// The user scrolled up.
    public mutating func stopFollowing() {
        guard isFollowing else { return }
        isFollowing = false
        newCount = 0
    }

    /// The user is back at the end.
    public mutating func follow(_ new: LogVersion, _ fetch: Fetch) {
        isFollowing = true
        if hasNewer {
            version = new
            reload(fetch)
        } else {
            update(new, fetch)
        }
    }

    private mutating func reload(_ fetch: Fetch) {
        let page = fetch(Self.pageSize, nil, nil)
        rows = page.reversed()
        hasOlder = page.count == Self.pageSize
        hasNewer = false
        isFollowing = true
    }

    private mutating func append(above known: Int, _ fetch: Fetch) {
        let limit = isFollowing ? Self.pageSize : Self.maximumNew - newCount
        // One more than there is room for shows that there are more.
        let new = fetch(limit + 1, nil, known)
        guard new.count <= limit else {
            if isFollowing { reload(fetch) } else { hasNewer = true }
            return
        }
        let claimed = Set(new.flatMap(\.rawIDs)).subtracting(new.map(\.id))
        if !claimed.isEmpty { rows.removeAll { claimed.contains($0.id) } }
        rows += new.reversed()
        newCount += new.count
        if isFollowing, rows.count > Self.maximumFollowing {
            rows.removeFirst(rows.count - Self.pageSize)
            hasOlder = true
        }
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
