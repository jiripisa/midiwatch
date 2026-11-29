import Testing
@testable import MidiWatchCore

@Suite("LogPager")
struct LogPagerTests {

    /// A history, and the queries made of it.
    private final class Source {
        var history = History()
        var kinds = Set(MessageKind.allCases)
        var queries: [(limit: Int, before: Int?, after: Int?)] = []
        private let channel = ChannelKey(group: 0, channel: 0)

        func add(_ count: Int, _ number: UInt8 = 1) {
            for _ in 0..<count { history.append(.controller(channel, number: number, ControlValue(raw: 1, bits: 7)), at: 0) }
        }

        func addNote() { history.append(.noteOn(channel, note: 60, velocity: ControlValue(raw: 1, bits: 7)), at: 0) }

        func compose(onto id: Int, claiming ids: [Int]) {
            history.compose(.parameter(channel, .nrpn(1), ControlValue(raw: 1, bits: 14)), onto: id, claiming: ids)
        }

        var newest: Int? {
            history.entries(matching: Set(MessageKind.allCases), limit: 1, before: nil).first?.id
        }

        var version: LogVersion { LogVersion(newest: newest, kinds: kinds) }

        func fetch(_ limit: Int, _ before: Int?, _ after: Int?) -> [LogEntry] {
            queries.append((limit, before, after))
            return history.entries(matching: kinds, limit: limit, before: before, after: after)
        }
    }

    private let source = Source()
    private var pager = LogPager()
    private let page = LogPager.pageSize

    private mutating func update() { pager.update(source.version, source.fetch) }

    private var ids: [Int] { pager.rows.map(\.id) }

    @Test("The first page holds the newest, oldest first")
    mutating func firstPage() {
        source.add(page + 50)
        update()
        #expect(ids == Array(50..<page + 50))
        #expect(pager.hasOlder && pager.isFollowing)
    }

    @Test("An empty history has nothing, and nothing older")
    mutating func empty() {
        update()
        #expect(pager.rows.isEmpty && !pager.hasOlder)
        source.add(3)
        update()
        #expect(ids == [0, 1, 2] && !pager.hasOlder)
    }

    @Test("The same version is not asked for again")
    mutating func sameVersion() {
        source.add(5)
        update()
        update()
        #expect(source.queries.count == 1)
    }

    @Test("New entries are asked for only above the known ones")
    mutating func incremental() {
        source.add(5)
        update()
        source.add(2)
        update()
        #expect(ids == Array(0..<7))
        #expect(source.queries.last?.after == 4)
    }

    @Test("New entries the filter hides are not asked for twice")
    mutating func hiddenEntries() {
        source.kinds = [.notes]
        source.addNote()
        update()
        source.add(10)
        update()
        source.add(10)
        update()
        #expect(ids == [0])
        #expect(source.queries.last?.after == 10)
    }

    @Test("Following, many new entries replace the rows by the newest page")
    mutating func flood() {
        source.add(5)
        update()
        source.add(5 * page)
        update()
        #expect(ids == Array(5 * page + 5 - page ..< 5 * page + 5) && pager.hasOlder)
    }

    @Test("Following, the rows stay bounded, and older ones can be loaded again")
    mutating func bounded() {
        for _ in 0..<40 {
            source.add(page / 2)
            update()
            #expect(pager.rows.count <= LogPager.maximumFollowing)
        }
        #expect(ids.last == 20 * page - 1 && pager.hasOlder)
        #expect(ids == Array(ids[0]...ids[ids.count - 1]))
    }

    @Test("A claimed row goes when its composed line comes, also one that was composed itself")
    mutating func composed() {
        source.add(4)
        update()
        source.add(1)
        source.compose(onto: 4, claiming: [1, 2])
        update()
        #expect(ids == [0, 3, 4] && pager.rows.last?.rawIDs == [1, 2, 4])
        source.add(1)
        source.compose(onto: 5, claiming: [4])
        update()
        #expect(ids == [0, 3, 5] && pager.rows.last?.rawIDs == [1, 2, 4, 5])
    }

    @Test("Older pages come above, until there are none")
    mutating func older() {
        source.add(2 * page + 10)
        update()
        pager.stopFollowing()
        pager.loadOlder(source.fetch)
        #expect(ids == Array(10..<2 * page + 10) && pager.hasOlder)
        pager.loadOlder(source.fetch)
        #expect(ids == Array(0..<2 * page + 10) && !pager.hasOlder)
        let queries = source.queries.count
        pager.loadOlder(source.fetch)
        #expect(source.queries.count == queries)
    }

    @Test("Scrolled up, new entries are added below, up to a limit, and nothing above goes")
    mutating func scrolledUp() {
        source.add(page)
        update()
        pager.stopFollowing()
        source.add(10)
        update()
        #expect(ids == Array(0..<page + 10) && !pager.hasNewer)
        source.add(LogPager.maximumNew)
        update()
        #expect(ids == Array(0..<page + 10) && pager.hasNewer)
        source.add(1)
        let queries = source.queries.count
        update()
        #expect(source.queries.count == queries, "nothing is asked for while there is a hole")
    }

    @Test("Back at the end, it follows again with the newest page")
    mutating func followAgain() {
        source.add(page)
        update()
        pager.stopFollowing()
        source.add(2 * LogPager.maximumNew)
        update()
        pager.follow(source.version, source.fetch)
        #expect(pager.isFollowing && !pager.hasNewer && pager.hasOlder)
        #expect(ids == Array(source.newest! + 1 - page ... source.newest!))
    }

    @Test("Back at the end without a hole, the rows stay")
    mutating func followWithoutHole() {
        source.add(page)
        update()
        pager.stopFollowing()
        source.add(10)
        update()
        pager.follow(source.version, source.fetch)
        #expect(ids == Array(0..<page + 10) && pager.isFollowing)
    }

    @Test("A new filter starts again at the end")
    mutating func filter() {
        source.add(10)
        source.addNote()
        update()
        pager.stopFollowing()
        source.kinds = [.notes]
        update()
        #expect(ids == [10] && pager.isFollowing)
    }

    @Test("After a reset it starts again")
    mutating func reset() {
        source.add(10)
        update()
        source.history = History()
        update()
        #expect(pager.rows.isEmpty)
        source.add(2)
        update()
        #expect(ids == [0, 1])
    }

    @Test("Entries newer than the version, seen while asking, do not come twice")
    mutating func newerThanVersion() {
        source.add(5)
        let old = source.version
        source.add(5)
        pager.update(old, source.fetch)
        #expect(ids == Array(0..<10))
        update()
        #expect(ids == Array(0..<10))
        source.add(1)
        update()
        #expect(ids == Array(0..<11))
    }

    // MARK: Where it is scrolled to

    @Test("The end is where the last row is in view, or nearly; also when all rows are", arguments: [
        (820.0, 1000.0, true), (817, 1000, true), (800, 1000, false), (0, 100, true), (0, 1000, false), (840, 1000, true),
    ])
    func end(offset: Double, contentHeight: Double, expected: Bool) {
        #expect(LogScroll(offset: offset, contentHeight: contentHeight, height: 180).isAtEnd == expected)
    }

    @Test("Older pages are loaded near the top", arguments: [(0.0, true), (99, true), (100, false), (-20, true)])
    func top(offset: Double, expected: Bool) {
        #expect(LogScroll(offset: offset, contentHeight: 1000, height: 180).isNearTop == expected)
    }
}
