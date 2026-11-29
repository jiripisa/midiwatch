import Foundation

/// Rows of different heights one below the other, up to 100,000 of them. A row added below, or a search,
/// does not look at the others.
public struct RowStack: Equatable, Sendable {

    /// Of each row, and the end of the last one.
    private var tops: [Double] = [0]

    public init() {}

    public init(heights: some Sequence<Double>) {
        append(heights)
    }

    public var count: Int { tops.count - 1 }
    public var height: Double { tops[count] }

    public func top(of row: Int) -> Double { tops[row] }
    public func height(of row: Int) -> Double { tops[row + 1] - tops[row] }

    /// The row at `y`; the first or last one beyond the ends. Nil when there is none.
    public func row(at y: Double) -> Int? {
        guard count > 0 else { return nil }
        // The first row that ends below y.
        var low = 0, high = count - 1
        while low < high {
            let middle = (low + high) / 2
            if tops[middle + 1] > y { high = middle } else { low = middle + 1 }
        }
        return low
    }

    /// The rows that show within a range, also in part.
    public func rows(from start: Double, to end: Double) -> Range<Int> {
        guard let first = row(at: start), let last = row(at: end), end > 0, start < height else { return 0..<0 }
        return first..<(tops[last] < end ? last + 1 : last)
    }

    public mutating func append(_ heights: some Sequence<Double>) {
        var end = height
        for height in heights {
            end += height
            tops.append(end)
        }
    }

    public mutating func prepend(_ heights: [Double]) {
        var new = RowStack(heights: heights).tops
        let added = new.removeLast()
        tops = new + tops.map { $0 + added }
    }

    public mutating func remove(_ rows: IndexSet) {
        guard let first = rows.first else { return }
        let kept = (first..<count).filter { !rows.contains($0) }.map { height(of: $0) }
        tops.removeSubrange((first + 1)...)
        append(kept)
    }

    public mutating func setHeight(_ height: Double, of row: Int) {
        let change = height - self.height(of: row)
        for index in (row + 1)...count { tops[index] += change }
    }
}
