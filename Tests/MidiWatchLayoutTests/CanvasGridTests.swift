import CoreGraphics
import Testing
@testable import MidiWatchLayout

@Suite("CanvasGrid")
struct CanvasGridTests {

    private let grid = CanvasGrid(minimumWidth: 420, spacing: 10)

    @Test("As many columns as fit at their minimum width, but at least one, and not more than items", arguments: [
        (0.0, 1), (300, 1), (420, 1), (849, 1), (850, 2), (1279, 2), (1280, 3),
    ])
    func columns(width: Double, expected: Int) {
        #expect(grid.columns(width: width, count: 9) == expected)
        #expect(grid.columns(width: width, count: 1) == 1)
        #expect(grid.columns(width: width, count: 0) == 1)
    }

    @Test("The columns share the width")
    func width() {
        #expect(grid.columnWidth(width: 850, count: 5) == 420)
        #expect(grid.columnWidth(width: 1000, count: 5) == 495)
        #expect(grid.columnWidth(width: 1000, count: 1) == 1000)
        #expect(grid.columnWidth(width: 100, count: 5) == 100)
    }

    @Test("The items go to the columns in turn, and stand below each other without gaps")
    func frames() {
        let frames = grid.frames(heights: [100, 50, 30, 200, 10], width: 850)
        #expect(frames == [
            CGRect(x: 0, y: 0, width: 420, height: 100), CGRect(x: 430, y: 0, width: 420, height: 50),
            CGRect(x: 0, y: 110, width: 420, height: 30), CGRect(x: 430, y: 60, width: 420, height: 200),
            CGRect(x: 0, y: 150, width: 420, height: 10),
        ])
        #expect(grid.height(of: frames) == 260)
        #expect(grid.frames(heights: [], width: 850).isEmpty && grid.height(of: []) == 0)
    }

    @Test("A height that changes moves only what is below it in its column")
    func stable() {
        let before = grid.frames(heights: [100, 50, 30, 200], width: 850)
        let after = grid.frames(heights: [400, 50, 30, 200], width: 850)
        #expect(after[1] == before[1] && after[3] == before[3])
        #expect(after[2] == before[2].offsetBy(dx: 0, dy: 300))
    }

    @Test("A new item at the end moves no other while the columns stay")
    func appended() {
        let before = grid.frames(heights: [100, 50, 30], width: 850)
        #expect(Array(grid.frames(heights: [100, 50, 30, 70], width: 850).prefix(3)) == before)
    }

    @Test("Widths that are not finite are one column of the minimum width")
    func infinite() {
        #expect(grid.columns(width: .infinity, count: 3) == 1)
        #expect(grid.columnWidth(width: .infinity, count: 3) == 420)
        #expect(grid.columnWidth(width: -5, count: 3) == 0)
    }
}
