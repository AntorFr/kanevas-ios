import XCTest
@testable import KanevasCore

final class ByteRangeTests: XCTestCase {
    private func read(_ header: String?, size: UInt64 = 100) -> RangeRequest { RangeRequest.read(header, size: size) }
    private func part(_ first: UInt64, _ last: UInt64) -> RangeRequest { .part(ByteRange(first: first, last: last)) }

    func testBoundedOpenAndSuffixRanges() {
        XCTAssertEqual(read("bytes=0-1"), part(0, 1))
        XCTAssertEqual(read("bytes=10-"), part(10, 99))
        XCTAssertEqual(read("bytes=-10"), part(90, 99))
        XCTAssertEqual(read(" bytes=99-99 "), part(99, 99))
        XCTAssertEqual(ByteRange(first: 10, last: 19).length, 10)
    }

    func testRangePastTheEndIsCutToTheFile() {
        XCTAssertEqual(read("bytes=90-500"), part(90, 99))
        XCTAssertEqual(read("bytes=-500"), part(0, 99))
        XCTAssertEqual(read("bytes=0-99999999999999999999999"), part(0, 99))
    }

    func testRangeOutsideTheFileCannotBeSatisfied() {
        XCTAssertEqual(read("bytes=100-"), .unsatisfiable)
        XCTAssertEqual(read("bytes=20-10"), .unsatisfiable)
        XCTAssertEqual(read("bytes=-0"), .unsatisfiable)
        XCTAssertEqual(read("bytes=0-", size: 0), .unsatisfiable)
        XCTAssertEqual(read("bytes=-5", size: 0), .unsatisfiable)
        XCTAssertEqual(read("bytes=99999999999999999999999-"), .unsatisfiable)
    }

    func testAnythingElseServesTheWholeFile() {
        for header in [nil, "", "bytes=", "bytes=-", "bytes=a-b", "bytes=0-1,5-6", "bytes=+1-2", "octets=0-1", "bytes=1"] {
            XCTAssertEqual(read(header), .whole, header ?? "nil")
        }
    }
}
