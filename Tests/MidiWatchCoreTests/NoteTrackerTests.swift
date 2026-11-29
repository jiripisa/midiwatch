import Testing
@testable import MidiWatchCore

@Suite("NoteTracker")
struct NoteTrackerTests {

    private let ch0 = ChannelKey(group: 0, channel: 0)
    private let ch1 = ChannelKey(group: 0, channel: 1)

    @Test("a note on followed by a note off gives one span with its gate length")
    func gateLength() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 1.0)
        #expect(t.sounding().count == 1)
        t.noteOff(ch0, 60, at: 1.75)
        #expect(t.sounding().isEmpty)
        let spans = t.spans(in: 0...10)
        #expect(spans == [NoteSpan(note: 60, channel: ch0, velocity: 0.5, start: 1.0, end: 1.75)])
    }

    @Test("a repeated note on closes the earlier span at the new time")
    func repeatedNoteOn() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.4, at: 1.0)
        t.noteOn(ch0, 60, velocity: 0.8, at: 2.0)
        let spans = t.spans(in: 0...10)
        #expect(spans.count == 2)
        #expect(spans[0].end == 2.0)
        #expect(spans[1].start == 2.0)
        #expect(spans[1].end == nil)
        #expect(t.sounding().count == 1)
    }

    @Test("a note off without a note on is ignored")
    func orphanNoteOff() {
        var t = NoteTracker()
        t.noteOff(ch0, 60, at: 1.0)
        #expect(t.spans(in: 0...10).isEmpty)
        #expect(t.sounding().isEmpty)
    }

    @Test("endAll closes every sounding note at the given time")
    func endAllEverything() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 1.0)
        t.noteOn(ch1, 64, velocity: 0.5, at: 1.5)
        t.endAll(at: 3.0)
        #expect(t.sounding().isEmpty)
        #expect(t.spans(in: 0...10).map(\.end) == [3.0, 3.0])
    }

    @Test("endAll for one channel leaves the others sounding")
    func endAllOneChannel() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 1.0)
        t.noteOn(ch1, 64, velocity: 0.5, at: 1.0)
        t.endAll(ch0, at: 2.0)
        #expect(t.sounding().map(\.channel) == [ch1])
        #expect(t.sounding(ch0).isEmpty)
    }

    @Test("the same note on two channels is independent")
    func independentChannels() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 1.0)
        t.noteOn(ch1, 60, velocity: 0.6, at: 1.1)
        t.noteOff(ch0, 60, at: 2.0)
        #expect(t.sounding().map(\.channel) == [ch1])
        #expect(t.spans(in: 0...10, channel: ch0).count == 1)
        #expect(t.spans(in: 0...10, channel: ch0)[0].end == 2.0)
        #expect(t.spans(in: 0...10, channel: ch1)[0].end == nil)
    }

    @Test("a note off earlier than its note on never gives a negative length")
    func clampedEnd() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 2.0)
        t.noteOff(ch0, 60, at: 1.9)
        #expect(t.spans(in: 0...10)[0].end == 2.0)
    }

    @Test("a long held note that began before the window is returned")
    func longNoteBeforeWindow() {
        var t = NoteTracker()
        t.noteOn(ch0, 36, velocity: 0.5, at: 0.0)
        for i in 0..<2_000 {
            let s = 1.0 + Double(i) * 0.01
            t.noteOn(ch1, 70, velocity: 0.5, at: s)
            t.noteOff(ch1, 70, at: s + 0.005)
        }
        t.noteOff(ch0, 36, at: 100.0)
        let hits = t.spans(in: 10...11)
        #expect(hits.contains { $0.note == 36 })
        #expect(hits.filter { $0.note == 70 }.count > 90)
    }

    @Test("a sounding note is returned when it began at or before the window end")
    func soundingInWindow() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 5.0)
        #expect(t.spans(in: 0...4.9).isEmpty)
        #expect(t.spans(in: 0...5.0).count == 1)
        #expect(t.spans(in: 6...7).count == 1)
    }

    @Test("results are ordered by start")
    func ordered() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 1.0)
        t.noteOn(ch0, 62, velocity: 0.5, at: 2.0)
        t.noteOff(ch0, 62, at: 3.0)
        t.noteOff(ch0, 60, at: 4.0)
        t.noteOn(ch0, 64, velocity: 0.5, at: 5.0)
        #expect(t.spans(in: 0...10).map(\.start) == [1.0, 2.0, 5.0])
    }

    @Test("prune drops finished spans that ended before the time and keeps open ones")
    func prune() {
        var t = NoteTracker()
        t.noteOn(ch0, 60, velocity: 0.5, at: 0.0)       // stays open
        t.noteOn(ch1, 61, velocity: 0.5, at: 1.0)
        t.noteOff(ch1, 61, at: 2.0)                      // ended before 5
        t.noteOn(ch1, 62, velocity: 0.5, at: 4.0)
        t.noteOff(ch1, 62, at: 6.0)                      // ends after 5
        t.prune(before: 5.0)
        #expect(t.sounding().count == 1)
        #expect(t.spans(in: 0...10).map(\.note) == [60, 62])
    }

    @Test("a copy is independent of later changes")
    func valueSemantics() {
        var a = NoteTracker()
        a.noteOn(ch0, 60, velocity: 0.5, at: 1.0)
        a.noteOff(ch0, 60, at: 2.0)
        let b = a
        a.noteOn(ch0, 61, velocity: 0.5, at: 3.0)
        a.noteOff(ch0, 61, at: 4.0)
        #expect(a.spans(in: 0...10).count == 2)
        #expect(b.spans(in: 0...10).count == 1)
    }

    @Test("a window over 50,000 spans returns only the window and examines a small part")
    func windowOverLargeHistory() {
        var t = NoteTracker()
        for i in 0..<50_000 {
            let s = Double(i) * 0.01
            t.noteOn(ch0, UInt8(i % 128), velocity: 0.5, at: s)
            t.noteOff(ch0, UInt8(i % 128), at: s + 0.005)
        }
        // 50,000 spans over 500 s; the window 100...104 holds 401 of them (both ends are inclusive).
        let (hits, examined) = t.query(in: 100...104, channel: nil)
        #expect(hits.count == 401)
        #expect(hits.allSatisfy { $0.start >= 100 && $0.start <= 104 })
        #expect(examined < 50_000 / 10)
        #expect(t.spans(in: 100...104) == hits)
    }

    @Test("pruning across many chunks agrees with a brute-force filter, including later appends")
    func pruneAcrossChunks() {
        struct Ref { let note: UInt8; let channel: ChannelKey; let start: Double; let end: Double }
        var t = NoteTracker()
        var ref: [Ref] = []
        var seed: UInt64 = 12345
        func random() -> Double {   // deterministic, 0..<1
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        func add(_ range: Range<Int>) {
            for i in range {
                let s = Double(i) * 0.01
                let c = i % 2 == 0 ? ch0 : ch1
                let n = UInt8(i % 128)
                // Mostly short; some long ones, so ends are out of order and early chunks reach far.
                let d = i % 97 == 0 ? 5 + random() * 10 : 0.005 + random() * 0.5
                t.noteOn(c, n, velocity: 0.5, at: s)
                t.noteOff(c, n, at: s + d)
                ref.append(Ref(note: n, channel: c, start: s, end: s + d))
            }
        }
        func check(_ label: String) {
            for _ in 0..<300 {
                let lo = random() * 45 - 2
                let hi = lo + random() * (random() < 0.5 ? 0.5 : 20)
                for channel in [nil, ch1] as [ChannelKey?] {
                    let expected = ref
                        .filter { $0.end >= lo && $0.start <= hi && (channel == nil || $0.channel == channel) }
                        .sorted { ($0.start, $0.channel, $0.note) < ($1.start, $1.channel, $1.note) }
                    let got = t.spans(in: lo...hi, channel: channel)
                    #expect(got.map(\.start) == expected.map(\.start), "\(label) window \(lo)...\(hi)")
                    #expect(got.map(\.end) == expected.map { Optional($0.end) }, "\(label) window \(lo)...\(hi)")
                }
            }
        }

        add(0..<2_000)                      // about 4 chunks, 20 s
        check("before prune")
        t.prune(before: 8.0)                // drops whole early chunks, rebuilds one, keeps later ones
        ref.removeAll { $0.end < 8.0 }
        check("after prune")
        add(2_000..<2_700)                  // appends after a prune that left a partial last chunk
        check("after append")
        t.prune(before: 19.0)
        ref.removeAll { $0.end < 19.0 }
        check("after second prune")
        add(2_700..<3_000)
        check("after second append")
    }
}
