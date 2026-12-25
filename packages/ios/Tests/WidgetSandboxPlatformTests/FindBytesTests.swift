import XCTest
@testable import WidgetSandbox

final class FindBytesTests: XCTestCase {
    private func index(_ hay: [UInt8], _ needle: [UInt8], search: (UnsafeRawPointer, Int, UnsafeRawPointer, Int) -> UnsafeRawPointer?) -> Int? {
        hay.withUnsafeBytes { h in needle.withUnsafeBytes { n in
            search(h.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!, hay.count, n.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!, needle.count).map { $0 - h.baseAddress! }
        } }
    }

    private func brute(_ hay: [UInt8], _ needle: [UInt8]) -> Int? {
        guard needle.count > 0 else { return 0 }
        guard hay.count >= needle.count else { return nil }
        return (0 ... hay.count - needle.count).first { Array(hay[$0 ..< $0 + needle.count]) == needle }
    }

    func testTheSearchFindsTheFirstPlaceAndOnlyWhatIsThere() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 3000 {
            let hay = (0 ..< Int.random(in: 0 ... 40, using: &generator)).map { _ in UInt8.random(in: 0 ... 3, using: &generator) }
            let needle = (0 ..< Int.random(in: 0 ... 5, using: &generator)).map { _ in UInt8.random(in: 0 ... 3, using: &generator) }
            let expected = brute(hay, needle)
            XCTAssertEqual(index(hay, needle, search: scanBytes), expected, "\(hay) \(needle)")
            XCTAssertEqual(index(hay, needle, search: findBytes), expected, "\(hay) \(needle)")
        }
    }

    func testTheMarkersOfTheFastPathsAreFound() {
        let text = Array(#"[{"op":"add"},{"op":"style","id":7}]"#.utf8), marker = Array(#"{"op":"style","id":"#.utf8)
        XCTAssertEqual(index(text, marker, search: findBytes), 14)
        XCTAssertNil(index(Array(#"[{"op":"add"}]"#.utf8), marker, search: findBytes))
    }

    func testTheProcessorTimeOfAThreadGrowsOnlyWhileItWorks() {
        let before = QuickJSContext.threadCPUTime()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertLessThan(QuickJSContext.threadCPUTime() - before, 0.1, "sleeping is not work")
        var sum = 0.0
        let start = Date()
        while Date().timeIntervalSince(start) < 0.2 { sum += sin(sum) + 1 }
        XCTAssertGreaterThan(QuickJSContext.threadCPUTime() - before, 0.1)
        XCTAssertGreaterThan(sum, 0)
    }
}
