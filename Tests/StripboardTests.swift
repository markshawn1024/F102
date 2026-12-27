import SwiftUI
import XCTest

@testable import F102

final class StripboardTests: XCTestCase {
    func testDropGeometryAdjacentFilteredMultiEmptyAndCancel() throws {
        let day = UUID()
        let empty = UUID()
        let a = UUID()
        let b = UUID()
        let hidden = UUID()
        let last = UUID()
        let orders: [UUID?: [UUID]] = [day: [a, b, hidden, last], empty: [], nil: []]
        let regions = [day, day, day, day, empty, nil].enumerated().map { index, section in
            StripRegion(
                day: section, row: [nil, a, b, last, nil, nil][index],
                rect: CGRect(x: 0, y: index * 50, width: 500, height: 50))
        }
        func hit(_ y: CGFloat, _ moving: Set<UUID>) -> StripDestination? {
            StripDestination(
                point: CGPoint(x: 310, y: y), size: CGSize(width: 500, height: 340), regions: regions,
                moving: moving, orders: orders)
        }
        XCTAssertEqual(hit(114, [a])?.before, hidden)
        XCTAssertEqual(hit(86, [b])?.before, a)
        XCTAssertEqual(hit(127, [a, last])?.before, hidden)
        XCTAssertEqual(hit(152, [a, b])?.before, last)
        XCTAssertEqual(hit(228, [a, b])?.day, empty)
        XCTAssertNil(try XCTUnwrap(hit(228, [a])).before)
        XCTAssertNil(try XCTUnwrap(hit(256, [last])).day)
        XCTAssertNil(try XCTUnwrap(hit(320, [a])).day)
        XCTAssertNil(hit(50, [a]))
        XCTAssertNil(hit(151, [a, last]))
        XCTAssertNil(hit(350, [a]))
        XCTAssertNil(hit(-5, [b]))
        XCTAssertNil(hit(12, []))
    }

    @MainActor func testCoverageFilteringAndSortAreIndependentOfExecution() throws {
        var book = Batch2Fixture.make()
        let owner = try XCTUnwrap(book.scopeID)
        let projection = StripProjection()
        let base = projection.display(book, owner: owner)
        XCTAssertEqual(base.total, 8)
        XCTAssertEqual(base.covered, 7)
        XCTAssertEqual(base.takes, 7)
        XCTAssertEqual(base.pending, 1)
        XCTAssertEqual(base.waiting, 1)
        XCTAssertEqual(base.absent, 0)
        XCTAssertEqual(base.sections.map { $0.timing.minutes }, [115, 180, 20])
        let info = base.summary(base.days[0].blocks[2])
        XCTAssertEqual(info.shots, "03-01、03-02")
        XCTAssertEqual(info.set, "运营工位")
        XCTAssertEqual(info.light, "内 · 日")
        XCTAssertEqual(info.duration, "40 分")
        XCTAssertEqual(info.warning, "")
        let unchanged = book.drafts
        var p = book.production(owner)
        for (query, count) in [
            ("场号：03", 2), ("状态：待拍", 8), ("拍摄地：南山 A 栋 8F", 5), ("人物：运营员小林", 3),
            ("内 夜", 2), ("03-03", 1), ("转场", 1),
        ] {
            p.query = query
            book.setProduction(p)
            let filtered = StripScreen(book: book, owner: owner)
            XCTAssertEqual(filtered.visible.count, count, query)
            XCTAssertEqual(projection.display(book, owner: owner).visible, filtered.visible)
            XCTAssertEqual(filtered.covered, 7)
            XCTAssertEqual(filtered.sections[0].timing.minutes, 115)
        }
        p.query = ""
        p.filters = ["strip.sort": "set", "strip.fold": "1"]
        book.setProduction(p)
        let sorted = StripScreen(book: book, owner: owner)
        XCTAssertTrue(sorted.bySet)
        XCTAssertEqual(projection.display(book, owner: owner).visible, sorted.visible)
        XCTAssertEqual(sorted.visible.count, 7)
        XCTAssertEqual(sorted.sections.map(\.all), base.sections.map(\.all))
        XCTAssertEqual(book.drafts, unchanged)
        let waiting = try XCTUnwrap(base.sections.last?.blocks.first)
        try book.moveStrips(owner, ids: [waiting.id], to: base.days[0].day?.id)
        try book.repeatStrips(owner, ids: [waiting.id], to: base.days[1].day?.id)
        let repeated = StripScreen(book: book, owner: owner)
        XCTAssertEqual(repeated.covered, 8)
        XCTAssertEqual(repeated.takes, 9)
        XCTAssertEqual(projection.display(book, owner: owner).takes, 9)
        let extra = try XCTUnwrap(repeated.days[1].all.last)
        try book.editStrips(owner, ids: [extra]) { _, rows in rows[0].info.status = "取消" }
        let cancelled = StripScreen(book: book, owner: owner)
        XCTAssertEqual(cancelled.covered, 8)
        XCTAssertEqual(cancelled.takes, 8)
        XCTAssertEqual(projection.display(book, owner: owner).takes, 8)
        XCTAssertEqual(cancelled.days[1].timing.minutes, 180)
    }

    @MainActor func testPreviewIsAtomicAndRejectsChangesSinceReview() throws {
        let root = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        let studio = Studio(root: root)
        var book = Batch2Fixture.make()
        Batch2Fixture.notices(&book)
        studio.book = book
        let owner = try XCTUnwrap(book.scopeID)
        let screen = StripScreen(book: book, owner: owner)
        let ui = StripSelection()
        let a = StripActions(studio: studio, screen: screen, ui: ui)
        let first = screen.days[0]
        let second = screen.days[1]
        a.select(first.all[0])
        a.select(first.all[2], modifiers: .shift)
        XCTAssertEqual(ui.selected, Set(first.all))
        a.select(first.all[1], modifiers: .command)
        XCTAssertEqual(ui.selected, [first.all[0], first.all[2]])
        a.select(first.all[2])
        let source = studio.book
        a.move([first.all[2]], second.day?.id, before: second.all[2])
        guard case .review(let preview)? = ui.panel?.content else { return XCTFail("跨日时段变化必须先核对") }
        XCTAssertEqual(studio.book, source)
        XCTAssertEqual(studio.history.count, 0)
        let candidate = StripScreen(book: preview.next, owner: owner)
        XCTAssertEqual(candidate.sections.map { $0.timing.minutes }, [75, 220, 20])
        XCTAssertEqual(candidate.sections.prefix(2).map { $0.timing.end }, ["09:45", "20:10"])
        XCTAssertTrue(candidate.days.allSatisfy { $0.difference > 0 })
        XCTAssertEqual(candidate.days[1].all[2], first.all[2])
        try a.accept(preview)
        XCTAssertEqual(studio.history.count, 1)
        XCTAssertThrowsError(try a.accept(preview))
        studio.undo()
        XCTAssertEqual(studio.book, source)
        studio.redo()
        XCTAssertEqual(studio.book, preview.next)
        XCTAssertTrue(studio.save())
        XCTAssertEqual(Studio(root: root).book, preview.next)
    }

    @MainActor func testInspectorWidthsAndDayHeadersInNativeHost() throws {
        let root = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        let studio = Studio(root: root)
        studio.book = Batch2Fixture.make()
        let library = Library(root)
        let dir = try fixtures.appendingPathComponent("Stripboard").create()
        for size in [
            CGSize(width: 980, height: 600), CGSize(width: 1210, height: 780), CGSize(width: 1500, height: 890),
        ] {
            for dark in [false, true] {
                let file = dir.appendingPathComponent("\(Int(size.width))-\(dark ? "dark" : "light").png")
                try captureWorkspace(
                    Root(studio: studio, library: library), studio: studio, to: file, size: size, dark: dark)
                let image = try XCTUnwrap(NSImage(contentsOf: file))
                XCTAssertEqual(image.size.width / image.size.height, size.width / size.height, accuracy: 0.01)
            }
        }
        XCTAssertEqual(studio.book.days(studio.book.scopeID).map { $0.items.count }, [4, 4])
        XCTAssertTrue(studio.history.isEmpty)
    }
}

extension StripboardTests {
    @MainActor func testChangingDayRebindsVisibleStripWithoutChangingItsProductionID() throws {
        var book = Batch2Fixture.make()
        let projection = StripProjection()
        let first = projection.display(book, owner: book.scopeID)
        let block = first.days[0].blocks[2]
        let target = first.days[1].blocks[2]
        XCTAssertEqual(block.rows[0].time, "09:45–10:25")
        try book.moveStrips(book.scopeID, ids: [block.id], to: target.day, before: target.id)
        let second = projection.display(book, owner: book.scopeID)
        let visible = second.days[1].blocks[2]
        XCTAssertEqual(visible.id, block.id)
        XCTAssertNotEqual(visible.listAnchor, block.listAnchor)
        XCTAssertEqual(visible.listAnchor, second.index[block.id]?.listAnchor)
        XCTAssertEqual(visible.rows[0].time, "18:15–18:55")
        XCTAssertEqual(visible.rows[0].time, second.index[block.id]?.rows.first?.time)
        XCTAssertEqual(second.days[1].blocks[3].listAnchor, target.listAnchor)
    }
}
