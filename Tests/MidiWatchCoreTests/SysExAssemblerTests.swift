import Testing
@testable import MidiWatchCore

@Suite("SysExAssembler")
struct SysExAssemblerTests {

    private func frag(_ group: UInt8, _ status: UInt8, _ bytes: [UInt8]) -> MIDIMessage {
        .sysExFragment(group: group, status: status, bytes: bytes)
    }

    @Test("a complete fragment is returned at once")
    func complete() {
        var a = SysExAssembler()
        #expect(a.feed(frag(0, 0, [1, 2, 3])) == [1, 2, 3])
    }

    @Test("start, continue and end are joined")
    func joined() {
        var a = SysExAssembler()
        #expect(a.feed(frag(0, 1, [1, 2])) == nil)
        #expect(a.feed(frag(0, 2, [3, 4])) == nil)
        #expect(a.feed(frag(0, 3, [5])) == [1, 2, 3, 4, 5])
    }

    @Test("a new start drops an unfinished message")
    func newStartDrops() {
        var a = SysExAssembler()
        _ = a.feed(frag(0, 1, [1, 2]))
        _ = a.feed(frag(0, 1, [9]))
        #expect(a.feed(frag(0, 3, [8])) == [9, 8])
    }

    @Test("a complete message drops an unfinished one")
    func completeDrops() {
        var a = SysExAssembler()
        _ = a.feed(frag(0, 1, [1]))
        #expect(a.feed(frag(0, 0, [7])) == [7])
        #expect(a.feed(frag(0, 3, [2])) == nil)
    }

    @Test("continue or end without a start is ignored")
    func orphans() {
        var a = SysExAssembler()
        #expect(a.feed(frag(0, 2, [1])) == nil)
        #expect(a.feed(frag(0, 3, [1])) == nil)
        #expect(a.feed(frag(0, 1, [4])) == nil)
        #expect(a.feed(frag(0, 3, [5])) == [4, 5])
    }

    @Test("groups do not mix")
    func groups() {
        var a = SysExAssembler()
        _ = a.feed(frag(0, 1, [1]))
        _ = a.feed(frag(1, 1, [9]))
        #expect(a.feed(frag(1, 3, [8])) == [9, 8])
        #expect(a.feed(frag(0, 3, [2])) == [1, 2])
    }

    @Test("other messages are ignored")
    func ignored() {
        var a = SysExAssembler()
        #expect(a.feed(.clock) == nil)
    }

    @Test("a message over 16 MB is dropped")
    func cap() {
        var a = SysExAssembler()
        let chunk = [UInt8](repeating: 1, count: 1 << 20)
        _ = a.feed(frag(0, 1, chunk))
        for _ in 0..<15 { _ = a.feed(frag(0, 2, chunk)) }
        // exactly 16 MB so far; one more byte exceeds the cap
        #expect(a.feed(frag(0, 2, [1])) == nil)
        #expect(a.feed(frag(0, 3, [1])) == nil)
    }

    @Test("a message of exactly 16 MB is kept")
    func capBoundary() {
        var a = SysExAssembler()
        let chunk = [UInt8](repeating: 1, count: 1 << 20)
        _ = a.feed(frag(0, 1, chunk))
        for _ in 0..<14 { _ = a.feed(frag(0, 2, chunk)) }
        #expect(a.feed(frag(0, 3, chunk))?.count == 16 << 20)
    }
}
