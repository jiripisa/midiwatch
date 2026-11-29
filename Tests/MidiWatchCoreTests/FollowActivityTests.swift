import Testing
@testable import MidiWatchCore

@Suite("FollowActivity")
struct FollowActivityTests {

    private let a = PortID(rawValue: 1), b = PortID(rawValue: 2)

    private func panels(_ a: Double, _ b: Double) -> [FollowActivity.Candidate] {
        [.init(id: self.a, lastActivity: a), .init(id: self.b, lastActivity: b)]
    }

    @Test("The panel with the most recent activity is followed")
    func mostRecent() {
        var follow = FollowActivity()
        #expect(follow.target(among: panels(10, 9.9), now: 10) == a)
        #expect(follow.target(among: panels(10, 11.5), now: 11.5) == b)
        #expect(follow.target(among: [], now: 20) == nil)
    }

    @Test("At most once per second, and what happened meanwhile is not missed")
    func throttled() {
        var follow = FollowActivity()
        #expect(follow.target(among: panels(10, 0), now: 10) == a)
        #expect(follow.target(among: panels(10, 10.1), now: 10.1) == nil)
        #expect(follow.target(among: panels(10, 10.1), now: 10.99) == nil)
        #expect(follow.target(among: panels(10, 10.1), now: 11) == b)
        #expect(follow.target(among: panels(11.9, 10.1), now: 11.9) == nil)
        #expect(follow.target(among: panels(11.9, 10.1), now: 12) == a)
    }

    @Test("Activity is followed once, and only while it is recent")
    func recent() {
        var follow = FollowActivity()
        #expect(follow.target(among: panels(0, 0), now: 5) == nil)
        #expect(follow.target(among: panels(10, 0), now: 11.1) == nil)
        #expect(follow.target(among: panels(12, 0), now: 12.5) == a)
        #expect(follow.target(among: panels(12, 0), now: 13.5) == nil)
    }

    @Test("Never while the user scrolls, nor within 2 s after")
    func userScrolls() {
        var follow = FollowActivity()
        follow.userScrolling(true, now: 10)
        #expect(follow.target(among: panels(10, 0), now: 10) == nil)
        #expect(follow.target(among: panels(100, 0), now: 100) == nil)
        follow.userScrolling(false, now: 100)
        #expect(follow.target(among: panels(101.9, 0), now: 101.9) == nil)
        #expect(follow.target(among: panels(101.9, 0), now: 102) == a)
    }

    @Test("When the canvas disappears, the user no longer scrolls, and 2 s later it goes on")
    func disappeared() {
        var follow = FollowActivity()
        follow.userScrolling(true, now: 10)
        follow.canvasDisappeared(now: 11)
        #expect(follow.target(among: panels(12.9, 0), now: 12.9) == nil)
        #expect(follow.target(among: panels(13, 0), now: 13) == a)
        follow.canvasDisappeared(now: 14)
        #expect(follow.target(among: panels(14.1, 0), now: 14.1) == a)
    }

    @Test("The end of a scroll that never began holds nothing back")
    func notScrolled() {
        var follow = FollowActivity()
        follow.userScrolling(false, now: 10)
        #expect(follow.target(among: panels(10, 0), now: 10) == a)
    }

    @Test("A move of the canvas without any phase, as by a mouse wheel, is the user's, but not that of the follow itself")
    func moved() {
        var follow = FollowActivity()
        follow.moved(now: 10)
        #expect(follow.target(among: panels(11.9, 0), now: 11.9) == nil)
        #expect(follow.target(among: panels(12, 0), now: 12) == a)
        follow.moved(now: 12.1)
        follow.moved(now: 12.5)
        #expect(follow.target(among: panels(13, 13.1), now: 13.1) == b)
        follow.moved(now: 13.1 + FollowActivity.animationTime + 0.3)
        #expect(follow.target(among: panels(14.5, 0), now: 14.5) == nil)
    }

    @Test("Activity during the user's scroll that is over when it ends is not followed later")
    func afterScroll() {
        var follow = FollowActivity()
        follow.userScrolling(true, now: 10)
        #expect(follow.target(among: panels(10, 0), now: 10) == nil)
        follow.userScrolling(false, now: 10)
        #expect(follow.target(among: panels(10, 0), now: 12) == nil)
    }
}
