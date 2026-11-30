import Testing
@testable import MidiWatchCore

@Suite("SysExAssembler")
struct SysExAssemblerTests {

    private typealias Message = SysExAssembler.Message

    private func frag(_ group: UInt8, _ status: UInt8, _ bytes: [UInt8]) -> MIDIMessage {
        .sysExFragment(group: group, status: status, bytes: bytes)
    }

    private func whole(_ bytes: [UInt8]) -> Message { Message(content: bytes, extent: SysExExtent(length: bytes.count)) }

    private func part(_ bytes: [UInt8], start: Bool, end: Bool) -> Message {
        Message(content: bytes, extent: SysExExtent(length: bytes.count, hasStart: start, hasEnd: end))
    }

    @Test("a complete fragment is returned at once")
    func complete() {
        var a = SysExAssembler()
        #expect(a.feed(frag(0, 0, [1, 2, 3])) == [whole([1, 2, 3])])
        #expect(a.finish() == [])
    }

    @Test("start, continue and end are joined")
    func joined() {
        var a = SysExAssembler()
        #expect(a.feed(frag(0, 1, [1, 2])) == [])
        #expect(a.feed(frag(0, 2, [3, 4])) == [])
        #expect(a.feed(frag(0, 3, [5])) == [whole([1, 2, 3, 4, 5])])
        #expect(a.finish() == [])
    }

    @Test("a new start ends an unfinished message, which is reported")
    func newStart() {
        var a = SysExAssembler()
        _ = a.feed(frag(0, 1, [1, 2]))
        #expect(a.feed(frag(0, 1, [9])) == [part([1, 2], start: true, end: false)])
        #expect(a.feed(frag(0, 3, [8])) == [whole([9, 8])])
    }

    @Test("a complete message ends an unfinished one, which is reported before it")
    func completeAfterStart() {
        var a = SysExAssembler()
        _ = a.feed(frag(0, 1, [1]))
        #expect(a.feed(frag(0, 0, [7])) == [part([1], start: true, end: false), whole([7])])
    }

    @Test("fragments without their start are reported as one, when they end")
    func withoutStart() {
        var a = SysExAssembler()
        for _ in 0..<3 { #expect(a.feed(frag(0, 2, [1, 2])) == []) }
        #expect(a.feed(frag(0, 3, [3])) == [part([1, 2, 1, 2, 1, 2, 3], start: false, end: true)])
        #expect(a.feed(frag(0, 3, [4])) == [part([4], start: false, end: true)])
        // Or when something else begins.
        _ = a.feed(frag(0, 2, [5]))
        #expect(a.feed(frag(0, 1, [6])) == [part([5], start: false, end: false)])
        #expect(a.feed(frag(0, 3, [7])) == [whole([6, 7])])
    }

    @Test("groups do not mix")
    func groups() {
        var a = SysExAssembler()
        _ = a.feed(frag(0, 1, [1]))
        _ = a.feed(frag(1, 1, [9]))
        #expect(a.feed(frag(1, 3, [8])) == [whole([9, 8])])
        #expect(a.feed(frag(0, 3, [2])) == [whole([1, 2])])
    }

    @Test("finish reports what is unfinished, by group, once")
    func finish() {
        var a = SysExAssembler()
        _ = a.feed(frag(3, 2, [3]))
        _ = a.feed(frag(0, 1, [1]))
        #expect(a.finish() == [part([1], start: true, end: false), part([3], start: false, end: false)])
        #expect(a.finish() == [])
        #expect(a.feed(frag(0, 3, [2])) == [part([2], start: false, end: true)])
    }

    @Test("other messages are ignored")
    func ignored() {
        var a = SysExAssembler()
        #expect(a.feed(.clock) == [])
    }

    @Test("of a message over 16 MB only the length is reported")
    func cap() {
        var a = SysExAssembler()
        let chunk = [UInt8](repeating: 1, count: 1 << 20)
        _ = a.feed(frag(0, 1, chunk))
        for _ in 0..<15 { _ = a.feed(frag(0, 2, chunk)) }
        // Exactly 16 MB so far; one more byte exceeds the cap.
        #expect(a.feed(frag(0, 2, [1])) == [])
        _ = a.feed(frag(0, 2, chunk))
        let size = (17 << 20) + 2
        #expect(a.feed(frag(0, 3, [1])) == [Message(content: [], extent: SysExExtent(length: size))])
        // An unfinished one, too.
        _ = a.feed(frag(0, 1, chunk))
        for _ in 0..<16 { _ = a.feed(frag(0, 2, chunk)) }
        #expect(a.finish() == [Message(content: [], extent: SysExExtent(length: 17 << 20, hasStart: true, hasEnd: false))])
    }

    @Test("a message of exactly 16 MB is kept")
    func capBoundary() {
        var a = SysExAssembler()
        let chunk = [UInt8](repeating: 1, count: 1 << 20)
        _ = a.feed(frag(0, 1, chunk))
        for _ in 0..<14 { _ = a.feed(frag(0, 2, chunk)) }
        let message = a.feed(frag(0, 3, chunk)).first
        #expect(message?.content.count == 16 << 20 && message?.extent == SysExExtent(length: 16 << 20))
    }
}
