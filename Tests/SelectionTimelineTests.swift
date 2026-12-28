import AVFoundation
import XCTest
@testable import F102

final class SelectionTimelineTests: XCTestCase {
    @MainActor func testInclusiveEdgesAndScrubbing() async throws {
        let library = try await demoLibrary()
        let file = try XCTUnwrap(library.members.first { $0.person == "Jack" })
        let deck = Deck()
        defer { deck.leave() }
        deck.open(file)
        await deck.loadJob?.value
        let pts = deck.pts
        guard pts.count == 201 else { return XCTFail("未读取完整时间戳") }
        deck.setBoundary(true, frame: 199)
        deck.setBoundary(false, frame: 199)
        XCTAssertEqual(deck.rangeFrames, 199...199)
        XCTAssertEqual(deck.end, pts.last)
        deck.seek(pts[20])
        deck.step(1)
        deck.mark(true)
        XCTAssertNil(deck.start)
        XCTAssertEqual(deck.end, pts[22])
        deck.setBoundary(false, frame: 22)
        XCTAssertNil(deck.end)
        deck.setBoundary(true, frame: 23)
        XCTAssertEqual(deck.rangeFrames, 22...23)
        XCTAssertEqual(SelectionTime.label(file, frame: 23, time: pts[23]), "01:00:00:23")
        deck.choiceName = "试选"
        deck.clearRange()
        XCTAssertTrue(deck.choiceName.isEmpty)
        XCTAssertNil(deck.rangeFrames)
        XCTAssertNil(deck.editingID)
    }

    @MainActor func testVariableFrameTimes() {
        let deck = Deck()
        deck.pts = [0, 20, 81, 120, 155].map { CMTime(value: $0, timescale: 1_000) }
        deck.setBoundary(false, frame: 1)
        deck.setBoundary(true, frame: 2)
        XCTAssertEqual(deck.rangeFrames, 1...2)
        XCTAssertEqual(deck.end, deck.pts[3])
        XCTAssertEqual(SelectionTime.elapsed(deck.end!), "00:00.120")
        XCTAssertEqual(SelectionTime.elapsed(.invalid), "—")
        XCTAssertEqual(SelectionTime.elapsed(CMTime(value: 3_600_999, timescale: 1_000)), "01:00:00.999")
    }

    @MainActor func testRecutKeepsIdentityNotesAndReel() async throws {
        let library = try await demoLibrary()
        let file = try XCTUnwrap(library.members.first { $0.person == "Jack" })
        let pts = try await Probe.frames(file)
        library.choose([file.id])
        library.catalog.choices[0].rating = 4
        library.catalog.choices[0].note = "保留这段"
        let original = library.catalog.choices[0]
        library.append([original.id])
        let order = library.catalog.ordered.map(\.id)
        let title = "亮灯 & 门廊 <近景>"
        let updated = try library.saveChoice(file, pts[14], pts[51], name: "  " + title + "  ",
            replacing: original.id, include: true)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.name, title)
        XCTAssertEqual(updated.tags, original.tags)
        XCTAssertEqual(updated.rating, 4)
        XCTAssertEqual(updated.note, original.note)
        XCTAssertEqual(updated.start.cm, pts[14])
        XCTAssertEqual(updated.end.cm, pts[51])
        XCTAssertEqual(library.catalog.ordered.map(\.id), order)
        XCTAssertEqual(library.catalog.ordered.last?.name, title)
        XCTAssertThrowsError(try library.saveChoice(file, pts[5], pts[8], name: "错误原片",
            replacing: order[1], include: true))
        XCTAssertEqual(library.catalog.choices.count, 3)
        let proposed = library.nextChoiceName(file)
        let added = try library.saveChoice(file, pts[5], pts[8], name: "  ", replacing: nil, include: false)
        XCTAssertEqual(added.name, proposed)
        XCTAssertNotEqual(library.nextChoiceName(file), proposed)
        XCTAssertEqual(library.catalog.choices.count, 4)
        XCTAssertEqual(library.catalog.ordered.map(\.id), order)
    }
}
