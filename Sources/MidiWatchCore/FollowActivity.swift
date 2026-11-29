/// Decides when "Follow activity" scrolls the canvas, and to which panel. Times are in seconds.
public struct FollowActivity: Sendable {

    /// A panel that may be followed.
    public struct Candidate: Sendable {
        let id: PortID
        let lastActivity: Double

        public init(id: PortID, lastActivity: Double) {
            self.id = id
            self.lastActivity = lastActivity
        }
    }

    /// It scrolls at most once in this time, and only to what happened within it.
    static let interval = 1.0
    /// How long it leaves the canvas alone after the user scrolled.
    static let userPause = 2.0
    /// How long its scrolling takes.
    public static let animationTime = 0.25
    /// After its scrolling, moves of the canvas may still belong to that for this long.
    private static let settling = 0.25

    private var lastScroll = -Double.infinity
    private var lastUserScroll = -Double.infinity
    private var isUserScrolling = false

    public init() {}

    /// The panel to scroll to now, nil to stay. Meant to be asked often; what it returns counts as done.
    public mutating func target(among panels: some Sequence<Candidate>, now: Double) -> PortID? {
        guard !isUserScrolling, now - lastUserScroll >= Self.userPause, now - lastScroll >= Self.interval,
              let newest = panels.max(by: { $0.lastActivity < $1.lastActivity }),
              now - newest.lastActivity <= Self.interval
        else { return nil }
        lastScroll = now
        return newest.id
    }

    /// The user began or ended to scroll.
    public mutating func userScrolling(_ isScrolling: Bool, now: Double) {
        if isScrolling || isUserScrolling { lastUserScroll = now }
        isUserScrolling = isScrolling
    }

    /// The canvas is gone, and with it the end of a scroll that the user may be in.
    public mutating func canvasDisappeared(now: Double) {
        userScrolling(false, now: now)
    }

    /// The canvas moved, without it being known why. Some scrolling, as with a mouse wheel, has no
    /// beginning and end.
    public mutating func moved(now: Double) {
        if now - lastScroll > Self.animationTime + Self.settling { lastUserScroll = now }
    }
}
