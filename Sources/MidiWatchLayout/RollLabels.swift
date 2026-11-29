import CoreGraphics
import MidiWatchCore

/// Where the keys and the roll of a section lie within its view, in points, origin top left. The keyboard
/// has the proportions of a real one whatever the room; how many keys it has depends on the room.
public struct RollFrames: Equatable, Sendable {
    /// Below a horizontal keyboard, for the glow of its sounding keys.
    public static let glowMargin: CGFloat = 8
    /// The same below a keyboard alone when the names of its octaves do not fit on the keys.
    static let nameMargin: CGFloat = 14
    private static let rollHeight: CGFloat = 220
    private static let sidewaysHeight: CGFloat = 260

    /// Of the view.
    public let size: CGSize
    public let keyboard: KeyboardLayout
    /// Where the keyboard lies.
    public let keys: CGRect
    /// Nil when the roll is closed.
    public let roll: CGRect?

    /// A keyboard without a roll is horizontal, whatever `orientation` is.
    public init(size: CGSize, orientation: RollOrientation, isRollOpen: Bool, range: RollRange) {
        let size = CGSize(width: max(size.width, 0), height: max(size.height, 0))
        self.size = size
        if isRollOpen, orientation == .leftToRight {
            let notes = range.notes(along: size.height)
            let keyWidth = min(Self.keyWidth(of: notes, along: size.height), size.width / KeyboardLayout.keyLength)
            keyboard = KeyboardLayout(range: notes, keyWidth: keyWidth, orientation: .leftToRight)
            keys = CGRect(origin: CGPoint(x: 0, y: max((size.height - keyboard.size.height) / 2, 0)), size: keyboard.size)
            roll = CGRect(x: keys.maxX, y: keys.minY, width: max(size.width - keys.maxX, 0), height: keys.height)
        } else {
            let notes = range.notes(along: size.width), room = Self.keyWidth(of: notes, along: size.width)
            // Without all the room it asked for, as when a frame is rounded, the margin gives way before the keys.
            keyboard = KeyboardLayout(range: notes, keyWidth: min(room, size.height / KeyboardLayout.keyLength), orientation: .rising)
            let x = max((size.width - keyboard.size.width) / 2, 0)
            let y = size.height - Self.margin(keyWidth: room, isRollOpen: isRollOpen) - keyboard.size.height
            keys = CGRect(origin: CGPoint(x: x, y: isRollOpen ? max(y, 0) : 0), size: keyboard.size)
            roll = isRollOpen ? CGRect(x: x, y: 0, width: keys.width, height: keys.minY) : nil
        }
    }

    public var orientation: RollOrientation { keyboard.orientation }

    /// What a view of that width needs, in whole points.
    public static func height(width: CGFloat, orientation: RollOrientation, isRollOpen: Bool, range: RollRange) -> CGFloat {
        if isRollOpen, orientation == .leftToRight { return sidewaysHeight }
        let keyWidth = keyWidth(of: range.notes(along: width), along: width)
        let height = (isRollOpen ? rollHeight : 0) + keyWidth * KeyboardLayout.keyLength + margin(keyWidth: keyWidth, isRollOpen: isRollOpen)
        return (height - 1e-6).rounded(.up)
    }

    /// The size in whole points of a view with that much width: SwiftUI rounds what has none to pixels, and then
    /// the keys would have another size than the height was made for.
    public static func size(width: CGFloat, orientation: RollOrientation, isRollOpen: Bool, range: RollRange) -> CGSize {
        let width = width.rounded(.down)
        return CGSize(width: width, height: height(width: width, orientation: orientation, isRollOpen: isRollOpen, range: range))
    }

    private static func keyWidth(of notes: ClosedRange<UInt8>, along: CGFloat) -> CGFloat {
        min(max(along, 0) / CGFloat(KeyboardLayout.whiteKeys(in: notes)), KeyboardLayout.maximumKeyLength / KeyboardLayout.keyLength)
    }

    private static func margin(keyWidth: CGFloat, isRollOpen: Bool) -> CGFloat {
        isRollOpen || OctaveName.fits(60, keyWidth: keyWidth, .rising) ? glowMargin : nameMargin
    }
}

/// The name of an octave, for its C key.
public struct OctaveName: Equatable, Sendable {
    public let note: UInt8
    /// Where its characters are, no more.
    public let rect: CGRect
    /// On the key; else in the roll beside it, or below it.
    public let isOnKey: Bool

    /// Note 60 is C4.
    public var text: String { Self.text(note) }

    public static let fontSize: CGFloat = 10
    /// All that there are, in order.
    public static let texts = (0...10).map { text(UInt8($0 * 12)) }

    private static func text(_ note: UInt8) -> String { "C\(Int(note) / 12 - 1)" }

    /// Of the widest characters in the app's font.
    static func size(_ note: UInt8) -> CGSize { CGSize(width: note < 12 ? 15.6 : 13.1, height: 7.5) }

    /// Whether it fits on the part of its key that no black key covers.
    static func fits(_ note: UInt8, keyWidth: CGFloat, _ orientation: RollOrientation) -> Bool {
        let size = size(note), front = keyWidth * KeyboardLayout.keyLength * (1 - KeyboardLayout.blackLength)
        let width = keyWidth - KeyboardLayout.gap(keyWidth: keyWidth)
        return orientation == .rising
            ? size.width + 1 <= width && size.height + 2 * RollLabels.octaveInset <= front
            : size.height + 1 <= width && size.width + 2 * RollLabels.octaveInset <= front
    }
}

/// A text of the overlay; `position` is its centre.
public struct RollLabel: Equatable, Sendable {
    public let text: String
    public let position: CGPoint
}

/// The texts on the keys and the roll. None is cut by the edge of its frame.
public enum RollLabels {
    /// Half the size of a beat number.
    static let halfHeight: CGFloat = 6
    static let halfWidth: CGFloat = 4
    /// Between beat numbers along the time.
    static let minimumSpacing: CGFloat = 16
    /// Between an octave's name and the front end of its key, or the keys beside it.
    static let octaveInset: CGFloat = 4
    /// Between two names.
    static let octaveGap: CGFloat = 5
    /// Of a beat number's middle from the edge of the roll.
    static let beatInset: CGFloat = 10
    static let beatInsetSideways: CGFloat = 8
    /// Between a grid line and the middle of its number, so that the line does not strike it through.
    static let beatGap: CGFloat = 7
    /// The same when rising, where the number lies above the line.
    static let beatGapRising: CGFloat = 9

    /// The names of the octaves, each on its C key, where that is free of black keys. Those that do not fit
    /// there are in the roll, right above or beside the key, or below it without a roll. Crowded ones are
    /// thinned evenly.
    public static func octaves(_ frames: RollFrames) -> [OctaveName] {
        let keyboard = frames.keyboard, isRising = frames.orientation == .rising
        guard keyboard.keyWidth > 0 else { return [] }
        let needed = octaveGap + (isRising ? OctaveName.size(60).width : OctaveName.size(60).height)
        let step = max(1, Int((needed / (7 * keyboard.keyWidth)).rounded(.up)))
        return keyboard.noteRange.filter { $0 % 12 == 0 && (Int($0) / 12 - 5) % step == 0 }.compactMap { note in
            let key = keyboard.rect(for: note).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY)
            let size = OctaveName.size(note)
            if OctaveName.fits(note, keyWidth: keyboard.keyWidth, frames.orientation) {
                let middle = isRising
                    ? CGPoint(x: key.midX, y: key.maxY - octaveInset - size.height / 2)
                    : CGPoint(x: key.maxX - octaveInset - size.width / 2, y: key.midY)
                return OctaveName(note: note, rect: rect(middle, size), isOnKey: true)
            }
            return outside(key, size, frames).map { OctaveName(note: note, rect: $0, isOnKey: false) }
        }
    }

    /// The place for a name beside its key, nil when there is none.
    private static func outside(_ key: CGRect, _ size: CGSize, _ frames: RollFrames) -> CGRect? {
        let room: CGRect
        var place: CGRect
        switch (frames.roll, frames.orientation) {
        case (let roll?, .rising):
            room = roll
            place = rect(CGPoint(x: key.midX, y: roll.maxY - octaveInset - size.height / 2), size)
        case (let roll?, .leftToRight):
            // The beat numbers are at the top.
            let top = min(beatInsetSideways + halfHeight, roll.height)
            room = CGRect(x: roll.minX, y: roll.minY + top, width: roll.width, height: roll.height - top)
            place = rect(CGPoint(x: roll.minX + octaveInset + size.width / 2, y: key.midY), size)
        case (nil, _):
            room = CGRect(x: frames.keys.minX, y: frames.keys.maxY, width: frames.keys.width, height: frames.size.height - frames.keys.maxY)
            place = rect(CGPoint(x: key.midX, y: room.midY), size)
        }
        // At an end of the keyboard it may move, as long as its middle stays beside its key.
        if frames.orientation == .rising {
            place.origin.x = min(max(place.minX, room.minX), room.maxX - size.width)
            guard key.minX <= place.midX, place.midX <= key.maxX else { return nil }
        } else {
            place.origin.y = min(place.minY, room.maxY - size.height)
            guard key.minY <= place.midY else { return nil }
        }
        return room.contains(place) ? place : nil
    }

    private static func rect(_ middle: CGPoint, _ size: CGSize) -> CGRect {
        CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height)
    }

    /// The beat numbers of grid lines, beside them; `frame` is where the roll lies. Crowded ones are thinned
    /// by their number, so that at a steady tempo one stays as long as its line is in view. Lines in seconds
    /// have no number. Rising, a number comes when it is over the `names` in its way. `lines` are those of
    /// all the window, also where the roll does not reach them yet, so that the thinning does not depend on it.
    public static func beats(
        _ lines: [GridLine], _ layout: RollLayout, now: Double, in frame: CGRect, names: [OctaveName] = []
    ) -> [RollLabel] {
        let isRising = layout.orientation == .rising
        let column = CGRect(x: frame.minX + beatInset - halfWidth, y: frame.minY, width: 2 * halfWidth, height: frame.height)
        let lowest = (names.map(\.rect).filter(column.intersects).map(\.minY).min() ?? .infinity) - frame.minY - halfHeight
        let step = beatStep(lines, pointsPerSecond: (isRising ? layout.size.height : layout.size.width) / layout.window)
        let beats = lines.compactMap { line in
            line.beat.flatMap { number in
                isShown(number, line.index, step: step) && line.time >= layout.start(now: now)
                    ? (number: number, offset: layout.offset(of: line.time, now: now) + (isRising ? -beatGapRising : beatGap)) : nil
            }
        }
        .filter { isRising ? $0.offset >= halfHeight && $0.offset <= lowest : $0.offset <= layout.offset(of: now, now: now) - halfWidth }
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
