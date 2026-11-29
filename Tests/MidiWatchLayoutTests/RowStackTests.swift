import Foundation
import Testing
@testable import MidiWatchLayout

@Suite("RowStack")
struct RowStackTests {

    private let stack = RowStack(heights: [10, 20, 5])

    @Test("rows lie one below the other")
    func tops() {
        #expect(stack.count == 3 && stack.height == 35)
        #expect((0..<3).map(stack.top) == [0, 10, 30] && (0..<3).map { stack.height(of: $0) } == [10, 20, 5])
        #expect(RowStack().count == 0 && RowStack().height == 0)
    }

    @Test("the row at a height", arguments: [(-5.0, 0), (0, 0), (9.9, 0), (10, 1), (29, 1), (30, 2), (34, 2), (35, 2), (99, 2)])
    func row(y: Double, expected: Int) {
        #expect(stack.row(at: y) == expected)
        #expect(RowStack().row(at: y) == nil)
    }

    @Test("the rows that show, also in part")
    func visible() {
        #expect(stack.rows(from: 0, to: 35) == 0..<3)
        #expect(stack.rows(from: 0, to: 10) == 0..<1)
        #expect(stack.rows(from: 5, to: 10.5) == 0..<2)
        #expect(stack.rows(from: 10, to: 30) == 1..<2)
        #expect(stack.rows(from: 31, to: 500) == 2..<3)
        #expect(stack.rows(from: 40, to: 50).isEmpty && stack.rows(from: -20, to: -1).isEmpty)
        #expect(RowStack().rows(from: 0, to: 10).isEmpty)
    }

    @Test("rows come and go")
    func changes() {
        var stack = stack
        stack.append([1, 2])
        #expect(stack == RowStack(heights: [10, 20, 5, 1, 2]))
        stack.prepend([7, 8])
        #expect(stack == RowStack(heights: [7, 8, 10, 20, 5, 1, 2]))
        stack.remove([0, 3, 6])
        #expect(stack == RowStack(heights: [8, 10, 5, 1]))
        stack.remove([])
        stack.setHeight(50, of: 1)
        #expect(stack == RowStack(heights: [8, 50, 5, 1]))
        stack.setHeight(2, of: 3)
        #expect(stack == RowStack(heights: [8, 50, 5, 2]))
        stack.remove(IndexSet(0..<4))
        #expect(stack == RowStack())
        stack.prepend([])
        #expect(stack == RowStack())
    }
}
