import PDFKit
import XCTest

@testable import F102

final class Preproduction: XCTestCase {
    @MainActor func testBlankCall() throws {
        let studio = Studio(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        studio.add(.call)
        studio.book.drafts[0].meeting = "上午八点整"
        XCTAssertTrue(studio.save())
        let other = Studio(root: studio.root)
        XCTAssertEqual(other.book.current, 0)
        XCTAssertEqual(other.book.drafts.count, 1)
        let draft = try XCTUnwrap(other.book.drafts.first)
        XCTAssertEqual(draft.meeting, "上午八点整")
        let pdf = try Paper(draft, other, .call).data()
        XCTAssertTrue(PDFDocument(data: pdf)?.string?.contains("上午八点整") == true)
    }
}
