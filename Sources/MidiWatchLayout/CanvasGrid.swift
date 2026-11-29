import CoreGraphics

/// Places panels of different heights in columns. An item's column depends only on its place in the
/// order, so an item that grows or a new one at the end never moves another one to a different column.
public struct CanvasGrid: Equatable, Sendable {
    public let minimumWidth: Double
    public let spacing: Double

    public init(minimumWidth: Double, spacing: Double) {
        self.minimumWidth = minimumWidth
        self.spacing = spacing
    }

    /// At least 1, and no more than there are items.
    public func columns(width: Double, count: Int) -> Int {
        guard width.isFinite else { return 1 }
        let fitting = Int(((width + spacing) / (minimumWidth + spacing)).rounded(.down))
        return max(1, min(fitting, count))
    }

    public func columnWidth(width: Double, count: Int) -> Double {
        guard width.isFinite else { return minimumWidth }
        let columns = Double(columns(width: width, count: count))
        return max(0, (width - spacing * (columns - 1)) / columns)
    }

    /// The items go to the columns in turn.
    public func frames(heights: [Double], width: Double) -> [CGRect] {
        let columnWidth = columnWidth(width: width, count: heights.count)
        var ends = Array(repeating: 0.0, count: columns(width: width, count: heights.count))
        return heights.enumerated().map { index, height in
            let column = index % ends.count
            defer { ends[column] += height + spacing }
            return CGRect(x: Double(column) * (columnWidth + spacing), y: ends[column], width: columnWidth, height: height)
        }
    }

    public func height(of frames: [CGRect]) -> Double {
        Double(frames.map(\.maxY).max() ?? 0)
    }
}
