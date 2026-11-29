import CoreGraphics
import MidiWatchCore

/// The keys a section shows. How many an automatic range has depends on the room.
public enum RollRange: Equatable, Sendable {
    case fixed(ClosedRange<UInt8>)
    case automatic(PlayedOctaves)

    /// The notes of a keyboard in a room of that many points along it.
    public func notes(along: CGFloat) -> ClosedRange<UInt8> {
        switch self {
        case .fixed(let notes): notes
        case .automatic(let played): played.notes(along: along)
        }
    }
}

/// The octaves in which notes were played, in the order they came. Because of that order a keyboard that
/// fits a room only ever grows with the notes.
public struct PlayedOctaves: Equatable, Sendable {

    /// All of 0...127; the last one has only eight notes.
    private static let all = 0...10
    /// Shown while nothing was played.
    private static let initial = 4...5
    private static let minimumCount = 2

    /// Each contains the one before it.
    private var steps: [ClosedRange<Int>] = []

    public init(_ played: ClosedRange<UInt8>? = nil) {
        add(played)
    }

    /// `played` is all that was played by now; nil for nothing. When it is less than before, it begins anew.
    public mutating func add(_ played: ClosedRange<UInt8>?) {
        guard let played else { return steps = [] }
        let octaves = Int(played.lowerBound) / 12 ... Int(played.upperBound) / 12
        guard let last = steps.last else { return steps = [octaves] }
        if octaves.contains(last.lowerBound), octaves.contains(last.upperBound) {
            if octaves != last { steps.append(octaves) }
        } else {
            steps = [octaves]
        }
    }

    /// Whole octaves with all that was played: those of the first notes, with as many around them as it takes
    /// to have at least two, and no key longer than `KeyboardLayout.maximumKeyLength`; then those that came later.
    func notes(along: CGFloat) -> ClosedRange<UInt8> {
        var shown = widened(steps.first ?? Self.initial, along: along)
        for step in steps.dropFirst() {
            shown = min(shown.lowerBound, step.lowerBound)...max(shown.upperBound, step.upperBound)
        }
        return Self.notes(shown)
    }

    private func widened(_ octaves: ClosedRange<Int>, along: CGFloat) -> ClosedRange<Int> {
        var octaves = octaves, isAbove = true
        while octaves != Self.all, octaves.count < Self.minimumCount || !fits(octaves, along: along) {
            let canRise = octaves.upperBound < Self.all.upperBound, canFall = octaves.lowerBound > Self.all.lowerBound
            if canRise, isAbove || !canFall {
                octaves = octaves.lowerBound...octaves.upperBound + 1
            } else {
                octaves = octaves.lowerBound - 1...octaves.upperBound
            }
            isAbove.toggle()
        }
        return octaves
    }

    private func fits(_ octaves: ClosedRange<Int>, along: CGFloat) -> Bool {
        let keys = CGFloat(KeyboardLayout.whiteKeys(in: Self.notes(octaves)))
        return along * KeyboardLayout.keyLength / keys <= KeyboardLayout.maximumKeyLength + 1e-6
    }

    private static func notes(_ octaves: ClosedRange<Int>) -> ClosedRange<UInt8> {
        UInt8(octaves.lowerBound * 12)...UInt8(min(octaves.upperBound * 12 + 11, 127))
    }
}

extension KeyRange {
    /// What this setting shows; `played` matters only for `.automatic`.
    public func shown(_ played: PlayedOctaves) -> RollRange {
        switch self {
        case .automatic: .automatic(played)
        case .full88: .fixed(KeyboardLayout.full88)
        case .full128: .fixed(KeyboardLayout.full128)
        }
    }
}
