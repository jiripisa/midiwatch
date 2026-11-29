import AppKit
import Darwin
import Metal
import MidiWatchCore
import os
import Synchronization

/// Measures how smoothly the app draws. There is one only when the environment variable
/// `MIDIWATCH_FRAME_LOG` names a directory; when the app quits, it is filled with:
///
/// - `summary.txt`: frames, and the main thread's busy time, over the last 60 s in which messages
///   arrived; and how many messages each port received and lost
/// - `frames.csv`: the time of each frame that the display showed, for each roll
/// - `main.csv`: from when to when the main thread was busy
/// - `messages.csv`: the raw messages that the logs keep
@MainActor
final class FrameLog {

    static let shared: FrameLog? = {
        guard let path = ProcessInfo.processInfo.environment["MIDIWATCH_FRAME_LOG"], !path.isEmpty else { return nil }
        return FrameLog(URL(filePath: path, directoryHint: .isDirectory))
    }()

    private static let seconds = 60.0
    private static let target = 0.0167
    private static let logger = Logger(subsystem: "MidiWatch", category: "FrameLog")

    private let directory: URL
    private var rolls: [ShownFrames] = []
    private var busy: [ClosedRange<Double>] = []
    private var wokeUp: Double?

    private init(_ directory: URL) {
        self.directory = directory
        busy.reserveCapacity(1 << 17)
        observeMainThread()
    }

    /// To be called with each drawable of a roll before it is presented, on any thread.
    func roll() -> @Sendable (any MTLDrawable) -> Void {
        let frames = ShownFrames()
        rolls.append(frames)
        return { drawable in drawable.addPresentedHandler { frames.add($0.presentedTime) } }
    }

    /// From when the main thread wakes up until it waits again, so including the layout, and what
    /// Core Animation commits just before it waits.
    private func observeMainThread() {
        observe(.afterWaiting, order: .min) { [weak self] in self?.wokeUp = CACurrentMediaTime() }
        observe(.beforeWaiting, order: .max) { [weak self] in
            guard let self, let start = wokeUp else { return }
            wokeUp = nil
            busy.append(start...max(start, CACurrentMediaTime()))
        }
    }

    private func observe(_ activity: CFRunLoopActivity, order: CFIndex, _ action: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { _, _ in
            MainActor.assumeIsolated(action)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    // MARK: Writing

    /// Called when the app quits.
    func write(_ model: MonitorModel) {
        let end = model.panels.map(\.lastActivity).max() ?? 0
        let range = (end - Self.seconds)...max(end, end - Self.seconds)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try save(summary(model, range), "summary.txt")
            let frames = rolls.enumerated().flatMap { number, roll in roll.times.map { "\(number),\($0)" } }
            try save(["roll,shown"] + frames, "frames.csv")
            try save(["from,to"] + busy.map { "\($0.lowerBound),\($0.upperBound)" }, "main.csv")
            let messages = model.panels.flatMap { panel in
                model.rawEntries(panel).map { "\(panel.id.rawValue),\($0.id),\($0.time),\($0.isGap ? "gap" : "\($0.raw)")" }
            }
            try save(["port,id,time,message"] + messages, "messages.csv")
        } catch {
            Self.logger.error("the frame log was not written: \(error)")
        }
    }

    private func save(_ lines: [String], _ name: String) throws {
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: directory.appending(path: name))
    }

    private func summary(_ model: MonitorModel, _ range: ClosedRange<Double>) -> [String] {
        let window = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.max { $0.frame.width < $1.frame.width }
        let size = window?.frame.size ?? .zero, scale = window?.backingScaleFactor ?? 1
        let rate = Double(window?.screen?.maximumFramesPerSecond ?? 60)
        var lines = [
            "window \(Int(size.width * scale)) x \(Int(size.height * scale)) pixels, display \(Int(rate)) Hz",
            "over the last \(Int(Self.seconds)) s with messages (host time \(range.lowerBound) to \(range.upperBound))",
        ]
        for (number, roll) in rolls.enumerated() {
            guard let frames = FrameStatistics(times: roll.times, in: range) else { continue }
            lines.append(
                "roll \(number): \(text(frames.average, 2)) fps, 1 % low \(text(frames.onePercentLow, 2)) fps, "
                    + "\(frames.over(Self.target)) of \(frames.count) frames over 16.7 ms, "
                    + "\(frames.over(1.5 / rate)) over 1.5 refreshes, worst \(ms(frames.worst)); \(roll.dropped) not shown"
            )
        }
        let refreshes = FrameStatistics.busyTimes(busy, in: range, period: 1 / rate).sorted()
        if let worst = refreshes.last {
            lines.append(
                "main thread per refresh: average \(ms(refreshes.reduce(0, +) / Double(refreshes.count))), "
                    + "99 % under \(ms(refreshes[refreshes.count * 99 / 100])), worst \(ms(worst)), "
                    + "all of it in \(refreshes.count { $0 >= 0.999 / rate }) of \(refreshes.count)"
            )
        }
        for panel in model.panels {
            let entries = model.rawEntries(panel)
            lines.append(
                "\(panel.name) (\(panel.id.rawValue)): \(entries.count { !$0.isGap }) in the log, "
                    + "\(entries.first?.id ?? 0) left it, \(panel.lost) lost"
            )
        }
        return lines
    }

    private func ms(_ seconds: Double) -> String { text(seconds * 1_000, 2) + " ms" }

    private func text(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}

/// When the frames of one roll were shown.
private final class ShownFrames: Sendable {

    private let state = Mutex<(times: [Double], dropped: Int)>(([], 0))

    init() {
        state.withLock { $0.times.reserveCapacity(1 << 14) }
    }

    /// `time` is 0 when the display did not get the frame.
    func add(_ time: Double) {
        state.withLock {
            if time > 0 { $0.times.append(time) } else { $0.dropped += 1 }
        }
    }

    var times: [Double] { state.withLock { $0.times } }
    var dropped: Int { state.withLock { $0.dropped } }
}

private extension MonitorModel {
    /// All that the log of a port keeps, oldest first, with the parts of composed lines.
    func rawEntries(_ panel: PanelModel) -> [LogEntry] {
        guard let newest = panel.live.newestEntry, newest >= 0 else { return [] }
        return logEntries(panel.id, ids: Array(0...newest))
    }
}
