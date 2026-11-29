import CoreGraphics
import MidiWatchCore

/// Where the keys and the roll of a section lie within its view, in points, origin top left.
public struct RollFrames: Equatable, Sendable {
    /// Below a rising keyboard, for the glow of its sounding keys.
    public static let glowMargin: CGFloat = 8

    public let keys: CGRect
    /// Nil when the roll is closed.
    public let roll: CGRect?

    /// `keyLength` is how long the white keys are while the roll is open. Without a roll they fill the view.
    public init(size: CGSize, orientation: RollOrientation, isRollOpen: Bool, keyLength: CGFloat) {
        let size = CGSize(width: max(size.width, 0), height: max(size.height, 0))
        switch orientation {
        case .rising:
            let front = max(size.height - Self.glowMargin, 0)
            let length = isRollOpen ? min(max(keyLength, 0), front) : front
            keys = CGRect(x: 0, y: front - length, width: size.width, height: length)
            roll = isRollOpen ? CGRect(x: 0, y: 0, width: size.width, height: front - length) : nil
        case .leftToRight:
            let length = isRollOpen ? min(max(keyLength, 0), size.width) : size.width
            keys = CGRect(x: 0, y: 0, width: length, height: size.height)
            roll = isRollOpen ? CGRect(x: length, y: 0, width: size.width - length, height: size.height) : nil
        }
    }
}

/// A text of the overlay; `position` is its centre.
public struct RollLabel: Equatable, Sendable {
    public let text: String
    public let position: CGPoint
}

/// The texts over the keys and the roll. None is cut by the edge of its frame.
public enum RollLabels {
    /// Half the size of a beat number.
    static let halfHeight: CGFloat = 6
    static let halfWidth: CGFloat = 4
    /// Between beat numbers along the time.
    static let minimumSpacing: CGFloat = 16
    /// Octave names need more: along the keys when rising, and up them, where the names stand on several
    /// keys if those are thinner than a name.
    static let octaveSpacing: CGFloat = 22
    static let octaveSpacingThinKeys: CGFloat = 40
    static let thinKey: CGFloat = 8
    /// Half the size of an octave name, about: as much of it must be within the frame.
    static let octaveHalfSize: CGFloat = 4.5
    /// From the front end of a key, and of a beat number from the edge of the roll.
    static let octaveInset: CGFloat = 10
    static let octaveInsetSideways: CGFloat = 12
    static let beatInset: CGFloat = 10
    static let beatInsetSideways: CGFloat = 8
    /// Between a grid line and the middle of its number, so that the line does not strike it through.
    static let beatGap: CGFloat = 7
    /// The same when rising, where the number lies above the line.
    static let beatGapRising: CGFloat = 9

    /// The names of the C keys; note 60 is C4. Crowded ones are thinned evenly. `frame` is where the keyboard lies.
    public static func octaves(_ keyboard: KeyboardLayout, in frame: CGRect) -> [RollLabel] {
        let isRising = keyboard.orientation == .rising
        let white = keyboard.rect(for: keyboard.noteRange.lowerBound)
        let key = isRising ? white.width : white.height
        guard key > 0 else { return [] }
        let needed = isRising ? octaveSpacing : key < thinKey ? octaveSpacingThinKeys : minimumSpacing
        let step = max(1, Int((needed / (7 * key)).rounded(.up)))
        return keyboard.noteRange.filter { $0 % 12 == 0 && (Int($0) / 12 - 5) % step == 0 }.compactMap { note in
            let key = keyboard.rect(for: note).offsetBy(dx: frame.minX, dy: frame.minY)
            let isCut = isRising
                ? key.midX - octaveHalfSize < frame.minX || key.midX + octaveHalfSize > frame.maxX
                : key.midY - octaveHalfSize < frame.minY || key.midY + octaveHalfSize > frame.maxY
            guard !isCut else { return nil }
            let position = isRising
                ? CGPoint(x: key.midX, y: key.maxY - octaveInset) : CGPoint(x: key.maxX - octaveInsetSideways, y: key.midY)
            return RollLabel(text: "C\(Int(note) / 12 - 1)", position: position)
        }
    }

    /// The beat numbers of grid lines, beside them; `frame` is where the roll lies. Crowded ones are thinned
    /// by their number, so that at a steady tempo one stays as long as its line is in view. Lines in seconds
    /// have no number.
    public static func beats(_ lines: [GridLine], _ layout: RollLayout, now: Double, in frame: CGRect) -> [RollLabel] {
        let isRising = layout.orientation == .rising
        let step = beatStep(lines, pointsPerSecond: (isRising ? layout.size.height : layout.size.width) / layout.window)
        let beats = lines.compactMap { line in
            line.beat.flatMap { number in
                isShown(number, line.index, step: step)
                    ? (number: number, offset: layout.offset(of: line.time, now: now) + (isRising ? -beatGapRising : beatGap)) : nil
            }
        }
        .filter { isRising ? $0.offset >= halfHeight : $0.offset <= layout.size.width - halfWidth }
        // Where the tempo changes, or the beat before a Start, some may still collide: a bar stays, and the later one.
        var shown: [(number: Int, offset: CGFloat)] = []
        for beat in beats.reversed().filter({ $0.number == 1 }) + beats.reversed().filter({ $0.number != 1 })
        where shown.allSatisfy({ abs($0.offset - beat.offset) >= 2 * halfHeight }) {
            shown.append(beat)
        }
        return shown.sorted { $0.offset < $1.offset }.map { beat in
            let position = isRising
                ? CGPoint(x: frame.minX + beatInset, y: frame.minY + beat.offset)
                : CGPoint(x: frame.minX + beat.offset, y: frame.minY + beatInsetSideways)
            return RollLabel(text: "\(beat.number)", position: position)
        }
    }

    /// Of how many beats one has a number: 1, 2, 4 (a bar), 8, ...
    private static func beatStep(_ lines: [GridLine], pointsPerSecond: CGFloat) -> Int {
        let times = lines.filter { $0.beat != nil }.map(\.time)
        let intervals = zip(times.dropFirst(), times).map { $0 - $1 }.sorted()
        guard let median = intervals.dropFirst(intervals.count / 2).first, median > 0 else { return 1 }
        // Without the shorter beat before a Start.
        let regular = intervals.filter { abs($0 - median) < median / 4 }
        // To 0.1 BPM, so that the jitter of a clock changes nothing.
        let tempo = max((600 * Double(regular.count) / regular.reduce(0, +)).rounded() / 10, 0.1)
        var step = 1
        while pointsPerSecond * 60 / tempo * CGFloat(step) < minimumSpacing, step < 256 { step *= 2 }
        return step
    }

    private static func isShown(_ number: Int, _ index: Int, step: Int) -> Bool {
        step <= 4 ? (number - 1) % step == 0 : number == 1 && index / 4 % (step / 4) == 0
    }
}
