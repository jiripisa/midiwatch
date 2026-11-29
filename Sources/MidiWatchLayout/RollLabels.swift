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

/// The texts over the keys and the roll.
public enum RollLabels {
    /// Less room than this along the keys or the time, and a text is left out.
    static let minimumSpacing: CGFloat = 16
    /// From the front end of a key, and of a beat number from the edge of the roll.
    static let octaveInset: CGFloat = 10
    static let octaveInsetSideways: CGFloat = 12
    static let beatInset: CGFloat = 10
    static let beatInsetSideways: CGFloat = 8

    /// The names of the C keys; note 60 is C4. `frame` is where the keyboard lies.
    public static func octaves(_ keyboard: KeyboardLayout, in frame: CGRect) -> [RollLabel] {
        let white = keyboard.rect(for: keyboard.noteRange.lowerBound)
        let octave = 7 * (keyboard.orientation == .rising ? white.width : white.height)
        guard octave >= minimumSpacing else { return [] }
        return keyboard.noteRange.filter { $0 % 12 == 0 }.map { note in
            let key = keyboard.rect(for: note).offsetBy(dx: frame.minX, dy: frame.minY)
            let position = switch keyboard.orientation {
            case .rising: CGPoint(x: key.midX, y: key.maxY - octaveInset)
            case .leftToRight: CGPoint(x: key.maxX - octaveInsetSideways, y: key.midY)
            }
            return RollLabel(text: "C\(Int(note) / 12 - 1)", position: position)
        }
    }

    /// The beat numbers of grid lines, `frame` being where the roll lies. Of two that are too close one
    /// is left out: the beat of a bar and a beat, the earlier of two bars or two beats. Lines in seconds
    /// have no number.
    public static func beats(_ lines: [GridLine], _ layout: RollLayout, now: Double, in frame: CGRect) -> [RollLabel] {
        let beats = lines.compactMap { line in line.beat.map { (number: $0, offset: layout.offset(of: line.time, now: now)) } }
        var shown: [(number: Int, offset: CGFloat)] = []
        for beat in beats.reversed().filter({ $0.number == 1 }) + beats.reversed().filter({ $0.number != 1 })
        where shown.allSatisfy({ abs($0.offset - beat.offset) >= minimumSpacing }) {
            shown.append(beat)
        }
        return shown.sorted { $0.offset < $1.offset }.map { beat in
            let position = switch layout.orientation {
            case .rising: CGPoint(x: frame.minX + beatInset, y: frame.minY + beat.offset)
            case .leftToRight: CGPoint(x: frame.minX + beat.offset, y: frame.minY + beatInsetSideways)
            }
            return RollLabel(text: "\(beat.number)", position: position)
        }
    }
}
