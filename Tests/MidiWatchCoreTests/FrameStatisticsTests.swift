import Testing
@testable import MidiWatchCore

@Suite("FrameStatistics")
struct FrameStatisticsTests {

    private func times(_ intervals: [Double], from start: Double = 100) -> [Double] {
        intervals.reduce(into: [start]) { $0.append($0.last! + $1) }
    }

    private func isClose(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    @Test("An even stream")
    func even() throws {
        let frames = try #require(FrameStatistics(times: times(Array(repeating: 0.02, count: 50))))
        #expect(frames.count == 50)
        #expect(isClose(frames.average, 50))
        #expect(isClose(frames.onePercentLow, 50))
        #expect(isClose(frames.worst, 0.02))
        #expect(frames.over(0.021) == 0)
        #expect(frames.over(0.019) == 50)
    }

    @Test("One long interval in 200: the average by the time, the 1 % low by the two longest")
    func hitch() throws {
        var intervals = Array(repeating: 0.01, count: 200)
        intervals[70] = 0.05
        let frames = try #require(FrameStatistics(times: times(intervals)))
        #expect(isClose(frames.average, 200 / 2.04))
        #expect(isClose(frames.onePercentLow, 1 / 0.03))
        #expect(isClose(frames.worst, 0.05))
        #expect(frames.over(0.0167) == 1)
    }

    @Test("The 1 % is at least one interval, and is rounded up")
    func fewIntervals() throws {
        let few = try #require(FrameStatistics(times: times([0.01, 0.01, 0.04])))
        #expect(isClose(few.onePercentLow, 25))
        let intervals = Array(repeating: 0.01, count: 99) + [0.02, 0.04]
        let more = try #require(FrameStatistics(times: times(intervals)))
        #expect(isClose(more.onePercentLow, 1 / 0.03))
    }

    @Test("Frames come in any order, and only those in the range count")
    func range() throws {
        let frames = try #require(FrameStatistics(times: [103, 101, 102, 90, 104, 110], in: 101...104))
        #expect(frames.count == 3)
        #expect(isClose(frames.average, 1))
        #expect(isClose(frames.worst, 1))
    }

    @Test("Without an interval there is nothing to say", arguments: [[], [1.0], [1.0, 1.0]])
    func nothing(_ times: [Double]) {
        #expect(FrameStatistics(times: times) == nil)
    }

    @Test("Busy time is counted in the refresh it falls into, also over several")
    func busy() {
        let busy = FrameStatistics.busyTimes([0.5...0.75, 1.0...3.5, 9...10], in: 0...4, period: 1)
        #expect(busy == [0.25, 1, 1, 0.5])
    }

    @Test("Busy time that reaches out of the range counts only inside it")
    func busyEdges() {
        let busy = FrameStatistics.busyTimes([-1...0.25, 1.5...5], in: 0...2, period: 1)
        #expect(busy == [0.25, 0.5])
    }
}
