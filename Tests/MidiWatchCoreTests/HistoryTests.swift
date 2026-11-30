import Testing
@testable import MidiWatchCore

@Suite("History")
struct HistoryTests {

    private let ch = ChannelKey(group: 0, channel: 0)

    private func note(_ n: UInt8) -> MIDIMessage {
        .noteOn(ch, note: n, velocity: ControlValue(raw: 100, bits: 7))
    }

    private func cc(_ n: UInt8, _ v: UInt32 = 1) -> MIDIMessage {
        .controller(ch, number: n, ControlValue(raw: v, bits: 7))
    }

    private func param(_ n: UInt16) -> MIDIMessage {
        .parameter(ch, .nrpn(n), ControlValue(raw: 5, bits: 14))
    }

    private let all = Set(MessageKind.allCases)

    @Test("append returns increasing ids and stores the message")
    func appendStores() {
        var h = History()
        let a = h.append(note(1), at: 1.0)
        let b = h.append(note(2), at: 2.0)
        #expect(a != nil && b != nil && b! > a!)
        #expect(h.count == 2)
        let e = h.entry(id: a!)
        #expect(e?.raw == note(1))
        #expect(e?.message == note(1))
        #expect(e?.time == 1.0)
        #expect(e?.rawIDs == [])
        #expect(e?.isGap == false)
        #expect(e?.sysExLength == nil)
        #expect(h.oldestTime == 1.0)
    }

    @Test("clock, active sensing and sysex fragments are never stored")
    func notStored() {
        var h = History()
        #expect(h.append(.clock, at: 0) == nil)
        #expect(h.append(.activeSensing, at: 0) == nil)
        #expect(h.append(.sysExFragment(group: 0, status: 0, bytes: [1]), at: 0) == nil)
        #expect(h.count == 0)
        #expect(h.oldestTime == nil)
        #expect(h.append(.start, at: 0) != nil)
        #expect(h.count == 1)
    }

    @Test("as of an entry, what later ones claimed is still there")
    func entriesAsOf() {
        var h = History()
        for n in 0..<6 { h.append(cc(UInt8(n)), at: 0) }
        h.compose(param(1), onto: 3, claiming: [1, 2])
        h.compose(param(1), onto: 5, claiming: [3, 0])
        func ids(_ asOf: Int?) -> [Int] {
            h.entries(matching: all, limit: 9, before: asOf.map { $0 + 1 }, asOf: asOf).map(\.id)
        }
        #expect(ids(nil) == [5, 4])
        #expect(ids(5) == [5, 4])
        #expect(ids(4) == [4, 3, 0])
        #expect(ids(3) == [3, 0])
        #expect(ids(2) == [2, 1, 0])
    }

    @Test("a page can end above an entry")
    func entriesAfter() {
        var h = History()
        for n in 0..<10 { h.append(note(UInt8(n)), at: 0) }
        #expect(h.entries(matching: all, limit: 100, before: nil, after: 6).map(\.id) == [9, 8, 7])
        #expect(h.entries(matching: all, limit: 2, before: nil, after: 6).map(\.id) == [9, 8])
        #expect(h.entries(matching: all, limit: 100, before: 8, after: 6).map(\.id) == [7])
        #expect(h.entries(matching: all, limit: 100, before: nil, after: 9).isEmpty)
        #expect(h.entries(matching: all, limit: 100, before: nil, after: -1).count == 10)
    }

    @Test("ids are not consumed by messages that are not stored")
    func idsContiguous() {
        var h = History()
        let a = h.append(note(1), at: 0)!
        _ = h.append(.clock, at: 0)
        let b = h.append(note(2), at: 0)!
        #expect(b == a + 1)
    }

    @Test("the message after the cap drops the oldest")
    func capDrops() {
        var h = History(maxMessages: 100_000)
        var first = 0
        for i in 0..<100_001 {
            let id = h.append(note(UInt8(i % 100)), at: Double(i))!
            if i == 0 { first = id }
        }
        #expect(h.count == 100_000)
        #expect(h.entry(id: first) == nil)
        #expect(h.entry(id: first + 1) != nil)
        #expect(h.oldestTime == 1.0)
    }

    @Test("ids are never reused after wraparound")
    func idsNeverReused() {
        var h = History(maxMessages: 3)
        var ids: [Int] = []
        for i in 0..<10 { ids.append(h.append(note(UInt8(i)), at: Double(i))!) }
        #expect(Set(ids).count == 10)
        #expect(ids == ids.sorted())
        #expect(h.entry(id: ids[6]) == nil)
        #expect(h.entry(id: ids[7])?.raw == note(7))
        #expect(h.entry(id: ids[9])?.raw == note(9))
        #expect(h.entry(id: ids[9] + 1) == nil)
        #expect(h.entry(id: -1) == nil)
    }

    @Test("a gap is a marker entry that counts against the cap")
    func gap() {
        var h = History(maxMessages: 3)
        let a = h.append(note(1), at: 1)!
        let g = h.appendGap(at: 2)
        let e = h.entry(id: g)!
        #expect(e.isGap)
        #expect(e.raw == .other([]))
        #expect(e.message == .other([]))
        #expect(e.time == 2)
        _ = h.append(note(2), at: 3)
        #expect(h.count == 3)
        _ = h.append(note(3), at: 4)
        #expect(h.count == 3)
        #expect(h.entry(id: a) == nil)
        #expect(h.entry(id: g) != nil)
    }

    @Test("a loss is a marker with its count, whatever the filter, and no interruption stands for it")
    func loss() {
        var h = History()
        let first = h.appendLoss(3, at: 1)
        #expect(h.entry(id: first)?.lost == 3 && h.entry(id: first)?.isGap == true && h.entry(id: first)?.time == 1)
        #expect(h.appendLoss(2, at: 2) != first)
        let gap = h.appendGap(at: 3)
        #expect(h.entry(id: gap)?.lost == 0)
        #expect(h.appendGap(at: 4) == gap)
        #expect(h.entries(matching: [], limit: 9, before: nil).map(\.lost) == [0, 2, 3])
    }

    @Test("two gaps never stand next to each other, the first one stays")
    func adjacentGaps() {
        var h = History(maxMessages: 3)
        _ = h.append(note(1), at: 1)
        let g = h.appendGap(at: 2)
        #expect(h.appendGap(at: 3) == g)
        #expect(h.count == 2)
        #expect(h.entry(id: g)?.time == 2)
        _ = h.append(note(2), at: 4)
        #expect(h.appendGap(at: 5) == g + 2)
        // The buffer is full now, the newest entry is no longer its last slot.
        _ = h.append(note(3), at: 6)
        #expect(h.appendGap(at: 7) == g + 4)
        #expect(h.appendGap(at: 8) == g + 4)
        #expect(h.count == 3)
    }

    @Test("gaps are always listed, whatever the filter")
    func gapAlwaysListed() {
        var h = History()
        _ = h.append(note(1), at: 1)
        let g = h.appendGap(at: 2)
        _ = h.append(cc(7), at: 3)
        let ids = h.entries(matching: [.notes], limit: 10, before: nil).map(\.id)
        #expect(ids.count == 2)
        #expect(ids.contains(g))
        let none = h.entries(matching: [], limit: 10, before: nil)
        #expect(none.map(\.id) == [g])
    }

    @Test("a sysex line keeps its length and the content is stored")
    func sysExStored() {
        var h = History()
        let id = h.append(.sysEx([1, 2, 3]), at: 0)!
        let e = h.entry(id: id)!
        #expect(e.sysExLength == 3)
        #expect(e.raw == .sysEx([1, 2, 3]))
        #expect(e.message == .sysEx([1, 2, 3]))
    }

    @Test("sysex over the content cap drops the oldest contents but keeps the lines")
    func sysExCap() {
        var h = History(maxMessages: 100, maxSysExBytes: 10)
        let a = h.append(.sysEx([UInt8](repeating: 1, count: 4)), at: 0)!
        let n = h.append(note(1), at: 1)!
        let b = h.append(.sysEx([UInt8](repeating: 2, count: 4)), at: 2)!
        #expect(h.entry(id: a)?.raw == .sysEx([UInt8](repeating: 1, count: 4)))
        let c = h.append(.sysEx([UInt8](repeating: 3, count: 4)), at: 3)!
        let ea = h.entry(id: a)!
        #expect(ea.raw == .sysEx([]))
        #expect(ea.message == .sysEx([]))
        #expect(ea.sysExLength == 4)
        #expect(h.entry(id: n)?.raw == note(1))
        #expect(h.entry(id: b)?.raw == .sysEx([UInt8](repeating: 2, count: 4)))
        #expect(h.entry(id: c)?.raw == .sysEx([UInt8](repeating: 3, count: 4)))
        #expect(h.count == 4)
        // the freed bytes are reusable: dropping a again must not double-subtract
        let d = h.append(.sysEx([UInt8](repeating: 4, count: 2)), at: 4)!
        #expect(h.entry(id: b)?.raw == .sysEx([UInt8](repeating: 2, count: 4)))
        #expect(h.entry(id: d)?.raw == .sysEx([4, 4]))
    }

    @Test("one payload over the cap is stored as a line without content")
    func sysExSingleOverCap() {
        var h = History(maxMessages: 100, maxSysExBytes: 10)
        let small = h.append(.sysEx([1, 2]), at: 0)!
        let big = h.append(.sysEx([UInt8](repeating: 9, count: 11)), at: 1)!
        let e = h.entry(id: big)!
        #expect(e.raw == .sysEx([]))
        #expect(e.sysExLength == 11)
        #expect(h.entry(id: small)?.raw == .sysEx([1, 2]))
    }

    @Test("evicting a sysex line frees its content budget")
    func sysExEvictionFrees() {
        var h = History(maxMessages: 2, maxSysExBytes: 10)
        let a = h.append(.sysEx([UInt8](repeating: 1, count: 8)), at: 0)!
        _ = h.append(note(1), at: 1)
        _ = h.append(note(2), at: 2)
        #expect(h.entry(id: a) == nil)
        let c = h.append(.sysEx([UInt8](repeating: 3, count: 8)), at: 3)!
        #expect(h.entry(id: c)?.raw == .sysEx([UInt8](repeating: 3, count: 8)))
        _ = h.append(.sysEx([UInt8](repeating: 4, count: 8)), at: 4)
        #expect(h.entry(id: c)?.raw == .sysEx([]))
        #expect(h.entry(id: c)?.sysExLength == 8)
    }

    @Test("a composed line references its raw controllers")
    func composed() {
        var h = History()
        let a = h.append(cc(99), at: 1)!
        let b = h.append(cc(98), at: 2)!
        let c = h.append(cc(6), at: 3)!
        h.compose(param(5), onto: c, claiming: [a, b])
        let e = h.entry(id: c)!
        #expect(e.message == param(5))
        #expect(e.raw == cc(6))
        #expect(e.rawIDs == [a, b, c])
        #expect(h.entry(id: a)?.message == cc(99))
        let listed = h.entries(matching: all, limit: 10, before: nil)
        #expect(listed.map(\.id) == [c])
        #expect(h.count == 3)
    }

    @Test("a later LSB takes over the rawIDs of the composed MSB line")
    func composedTwice() {
        var h = History()
        let sel1 = h.append(cc(99), at: 1)!
        let sel2 = h.append(cc(98), at: 2)!
        let msb = h.append(cc(6), at: 3)!
        h.compose(param(5), onto: msb, claiming: [sel1, sel2])
        let lsb = h.append(cc(38), at: 4)!
        h.compose(param(6), onto: lsb, claiming: [msb])
        let e = h.entry(id: lsb)!
        #expect(e.message == param(6))
        #expect(e.rawIDs == [sel1, sel2, msb, lsb])
        #expect(h.entries(matching: all, limit: 10, before: nil).map(\.id) == [lsb])
    }

    @Test("claimed ids that have left the history are ignored")
    func claimedGone() {
        var h = History(maxMessages: 3)
        let a = h.append(cc(99), at: 1)!
        let b = h.append(cc(98), at: 2)!
        let c = h.append(cc(6), at: 3)!
        let d = h.append(cc(38), at: 4)!
        #expect(h.entry(id: a) == nil)
        h.compose(param(5), onto: d, claiming: [a, b, c])
        #expect(h.entry(id: d)?.rawIDs == [b, c, d])
        #expect(h.entries(matching: all, limit: 10, before: nil).map(\.id) == [d])
        h.compose(param(9), onto: a, claiming: [])
        #expect(h.count == 3)
    }

    @Test("a select controller nobody claims stays top-level")
    func unclaimed() {
        var h = History()
        let a = h.append(cc(99), at: 1)!
        let b = h.append(cc(7), at: 2)!
        #expect(h.entries(matching: all, limit: 10, before: nil).map(\.id) == [b, a])
    }

    @Test("a composed line is filtered by the kind of its message")
    func composedKind() {
        var h = History()
        let a = h.append(cc(99), at: 1)!
        let b = h.append(cc(6), at: 2)!
        h.compose(param(5), onto: b, claiming: [a])
        #expect(h.entries(matching: [.controllers], limit: 10, before: nil).map(\.id) == [b])
        #expect(h.entries(matching: [.notes], limit: 10, before: nil).isEmpty)
    }

    @Test("composition works after the cap was reached and across the wrap")
    func composedAfterCap() {
        var h = History(maxMessages: 4)
        for i in 0..<6 { _ = h.append(note(UInt8(i)), at: Double(i)) }
        let a = h.append(cc(99), at: 10)!
        let b = h.append(cc(98), at: 11)!
        let c = h.append(cc(6), at: 12)!
        h.compose(param(5), onto: c, claiming: [a, b])
        #expect(h.entry(id: c)?.rawIDs == [a, b, c])
        let listed = h.entries(matching: all, limit: 10, before: nil)
        #expect(listed.map(\.id) == [c, c - 3])
        #expect(listed.last?.raw == note(5))
        // the part leaves the history; the line stays
        _ = h.append(note(50), at: 13)
        _ = h.append(note(51), at: 14)
        _ = h.append(note(52), at: 15)
        #expect(h.entry(id: a) == nil)
        #expect(h.entry(id: c)?.message == param(5))
        #expect(h.count == 4)
    }

    @Test("paging with before walks newest to oldest")
    func paging() {
        var h = History()
        var ids: [Int] = []
        for i in 0..<10 { ids.append(h.append(note(UInt8(i)), at: Double(i))!) }
        let p1 = h.entries(matching: all, limit: 4, before: nil)
        #expect(p1.map(\.id) == Array(ids[6...9].reversed()))
        let p2 = h.entries(matching: all, limit: 4, before: p1.last!.id)
        #expect(p2.map(\.id) == Array(ids[2...5].reversed()))
        let p3 = h.entries(matching: all, limit: 4, before: p2.last!.id)
        #expect(p3.map(\.id) == [ids[1], ids[0]])
        #expect(h.entries(matching: all, limit: 4, before: p3.last!.id).isEmpty)
        #expect(h.entries(matching: all, limit: 0, before: nil).isEmpty)
    }

    @Test("paging across the wrap of the circular buffer")
    func pagingWrapped() {
        var h = History(maxMessages: 5)
        var ids: [Int] = []
        for i in 0..<13 { ids.append(h.append(note(UInt8(i)), at: Double(i))!) }
        let p1 = h.entries(matching: all, limit: 3, before: nil)
        #expect(p1.map(\.id) == [ids[12], ids[11], ids[10]])
        let p2 = h.entries(matching: all, limit: 3, before: p1.last!.id)
        #expect(p2.map(\.id) == [ids[9], ids[8]])
        #expect(h.entries(matching: all, limit: 3, before: p2.last!.id).isEmpty)
        // before an id that has already left the history
        #expect(h.entries(matching: all, limit: 3, before: ids[2]).isEmpty)
        // before an id past the newest returns the newest
        #expect(h.entries(matching: all, limit: 1, before: ids[12] + 5).map(\.id) == [ids[12]])
        #expect(h.oldestTime == 8.0)
    }

    @Test("a filter returns history again after a kind is re-enabled")
    func filterReenabled() {
        var h = History()
        _ = h.append(note(1), at: 1)
        _ = h.append(cc(7), at: 2)
        _ = h.append(note(2), at: 3)
        _ = h.append(.start, at: 4)
        let notesOnly = h.entries(matching: [.notes], limit: 10, before: nil)
        #expect(notesOnly.count == 2)
        #expect(notesOnly.allSatisfy { $0.message.kind == .notes })
        let withCC = h.entries(matching: [.notes, .controllers], limit: 10, before: nil)
        #expect(withCC.count == 3)
        #expect(h.entries(matching: all, limit: 10, before: nil).count == 4)
    }

    @Test("a filtered page skips non-matching entries and still honours the limit")
    func filteredPaging() {
        var h = History(maxMessages: 6)
        var notes: [Int] = []
        for i in 0..<20 {
            if i % 3 == 0 { notes.append(h.append(note(UInt8(i)), at: 0)!) } else { _ = h.append(cc(1), at: 0) }
        }
        let p = h.entries(matching: [.notes], limit: 5, before: nil)
        #expect(p.map(\.id) == [notes[6], notes[5]])
    }

    private func storedContentSum(_ h: History) -> Int {
        h.entries(matching: all, limit: Int.max, before: nil).reduce(0) {
            if case .sysEx(let bytes) = $1.raw { $0 + bytes.count } else { $0 }
        }
    }

    @Test("the sysex content queue stays bounded while the byte cap is never reached")
    func contentQueueBounded() {
        var h = History(maxMessages: 10, maxSysExBytes: 1 << 20)
        for i in 0..<5_000 {
            h.append(.sysEx([1, 2, 3]), at: Double(i))
            if i % 3 == 0 { h.append(note(1), at: Double(i)) }
        }
        #expect(h.contentQueueCount <= 2 * 10 + 1024 + 1)
        #expect(h.sysExContentBytes == storedContentSum(h))
    }

    @Test("the sysex content queue stays bounded and the byte count exact after the byte cap was hit")
    func contentQueueBoundedAfterByteCap() {
        var h = History(maxMessages: 10, maxSysExBytes: 20)
        for i in 0..<5_000 {
            h.append(.sysEx([UInt8](repeating: 7, count: 1 + i % 7)), at: Double(i))
            if i % 4 == 0 { h.append(h.appendGap(at: 0) >= 0 ? note(2) : note(3), at: 0) }
        }
        #expect(h.contentQueueCount <= 2 * 10 + 1024 + 1)
        #expect(h.sysExContentBytes == storedContentSum(h))
        #expect(h.sysExContentBytes <= 20)
    }
}
