import CoreGraphics
import MidiWatchCore

/// One channel's share of a key that sounds on several channels.
public struct KeyStripe: Equatable, Sendable {
    public let channel: ChannelKey
    public let rect: CGRect

    public init(channel: ChannelKey, rect: CGRect) {
        self.channel = channel
        self.rect = rect
    }
}

/// A standard piano keyboard laid out in points, origin top left, y down.
///
/// Horizontal (`.rising`): the keys run along the width, low notes on the left, black keys at the top
/// (the side facing the roll). Vertical (`.leftToRight`): the same geometry turned onto the height, low
/// notes at the bottom and black keys at the left (outer) edge.
public struct KeyboardLayout: Equatable, Sendable {
    public static let full88: ClosedRange<UInt8> = 21...108
    public static let full128: ClosedRange<UInt8> = 0...127
    /// What an empty keyboard shows: C3 to B4.
    public static let defaultAutoRange: ClosedRange<UInt8> = 48...71

    static let blackWidth: CGFloat = 0.6
    static let blackLength: CGFloat = 0.62

    /// White keys before each pitch class within an octave.
    private static let whitesBefore: [Int] = [0, 1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6]

    /// The notes shown, always starting and ending on a white key.
    public let noteRange: ClosedRange<UInt8>
    public let size: CGSize
    public let orientation: RollOrientation

    private let firstWhite: Int
    private let whiteSize: CGFloat

    /// A black bound expands outward to the white key next to it.
    public init(range: ClosedRange<UInt8>, size: CGSize, orientation: RollOrientation) {
        var low = range.lowerBound
        var high = range.upperBound
        if Self.isBlack(low) { low -= 1 }
        if Self.isBlack(high) { high += 1 }
        noteRange = low...high
        self.size = size
        self.orientation = orientation
        firstWhite = Self.whiteCount(below: low)
        let whites = Self.whiteCount(below: high) - firstWhite + 1
        let length = orientation == .rising ? size.width : size.height
        whiteSize = length / CGFloat(whites)
    }

    public static func isBlack(_ note: UInt8) -> Bool {
        switch note % 12 {
        case 1, 3, 6, 8, 10: true
        default: false
        }
    }

    public func isBlack(_ note: UInt8) -> Bool { Self.isBlack(note) }

    public func contains(_ note: UInt8) -> Bool { noteRange.contains(note) }

    private static func whiteCount(below note: UInt8) -> Int {
        Int(note / 12) * 7 + whitesBefore[Int(note % 12)]
    }

    /// The key's rectangle, or `.zero` for a note outside `noteRange`.
    public func rect(for note: UInt8) -> CGRect {
        guard noteRange.contains(note) else { return .zero }
        let index = CGFloat(Self.whiteCount(below: note) - firstWhite)
        let black = Self.isBlack(note)
        // A black key is centred on the boundary after the white key below it, which is where `index` falls.
        let length = black ? whiteSize * Self.blackWidth : whiteSize
        let along = black ? index * whiteSize - length / 2 : index * whiteSize
        switch orientation {
        case .rising:
            return CGRect(x: along, y: 0, width: length, height: black ? size.height * Self.blackLength : size.height)
        case .leftToRight:
            let across = black ? size.width * Self.blackLength : size.width
            return CGRect(x: 0, y: size.height - along - length, width: across, height: length)
        }
    }

    /// Equal sub-rects of the key's lane, one per distinct channel, ordered by `ChannelKey`
    /// (left to right, or bottom to top on a vertical keyboard).
    public func stripes(for note: UInt8, channels: [ChannelKey]) -> [KeyStripe] {
        stripes(of: rect(for: note), channels: channels)
    }

    /// The same for a part of a key.
    public func stripes(of key: CGRect, channels: [ChannelKey]) -> [KeyStripe] {
        let sorted = Set(channels).sorted()
        guard !sorted.isEmpty else { return [] }
        return sorted.enumerated().map { index, channel in
            KeyStripe(channel: channel, rect: Self.slice(key, index: index, of: sorted.count, orientation: orientation))
        }
    }

    /// The `index`-th of `count` equal parts of a key's lane.
    static func slice(_ key: CGRect, index: Int, of count: Int, orientation: RollOrientation) -> CGRect {
        guard count > 1 else { return key }
        let n = CGFloat(count)
        let i = CGFloat(index)
        switch orientation {
        case .rising:
            return CGRect(x: key.minX + key.width * i / n, y: key.minY, width: key.width / n, height: key.height)
        case .leftToRight:
            // Low channels at the bottom, like low notes.
            return CGRect(x: key.minX, y: key.maxY - key.height * (i + 1) / n, width: key.width, height: key.height / n)
        }
    }

    /// Whole octaves, C to B, with at least two, containing all played notes (`nil` when none were played).
    public static func autoRange(played: ClosedRange<UInt8>?) -> ClosedRange<UInt8> {
        guard let played else { return defaultAutoRange }
        var low = Int(played.lowerBound) / 12
        var high = Int(played.upperBound) / 12
        if high - low < 1 {
            if high < 10 { high += 1 } else { low -= 1 }
        }
        return UInt8(low * 12)...UInt8(min(high * 12 + 11, 127))
    }
}

extension KeyRange {
    /// The notes this setting shows; `played` (nil when nothing was played) matters only for `.automatic`.
    public func notes(played: ClosedRange<UInt8>?) -> ClosedRange<UInt8> {
        switch self {
        case .automatic: KeyboardLayout.autoRange(played: played)
        case .full88: KeyboardLayout.full88
        case .full128: KeyboardLayout.full128
        }
    }
}
