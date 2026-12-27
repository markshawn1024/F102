import XCTest

@testable import F102

final class ContinuityTests: XCTestCase {
    func testCrossSceneAllocationAndReleasedNumber() throws {
        var book = Batch2Fixture.make()
        Batch2Fixture.notices(&book)
        let owner = try XCTUnwrap(book.scopeID)
        let i = try XCTUnwrap(book.drafts.firstIndex { $0.kind == .shots })
        book.drafts[i].setNumberLock(true)
        let original = book
        let day = book.days(owner)[0]
        let old = book.blocks(owner, day: day.id)[2]
        let shot = book.drafts[i].items[3].id
        let dest = book.drafts[i].state.scenes[3].id
        let moved = try XCTUnwrap(book.drafts[i].reordering([shot], to: .endOfScene(dest)))
        XCTAssertThrowsError(try book.applyBoardRevision(moved)) { error in
            XCTAssertEqual((error as? SplitAllocation)?.blocks.map(\.id), [old.id])
        }
        XCTAssertThrowsError(
            try book.applyBoardRevision(moved, allocations: [old.rows[0].id: 20, old.rows[1].id: 25]))
        XCTAssertEqual(book, original)
        try book.applyBoardRevision(moved, allocations: [old.rows[0].id: 15, old.rows[1].id: 25])
        let result = book.blocks(owner, day: day.id)
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result[2].id, old.id)
        XCTAssertNotEqual(result[3].id, old.id)
        XCTAssertEqual(result[3].strip.scene, dest)
        XCTAssertEqual(result.map(\.minutes), [30, 45, 15, 25])
        XCTAssertEqual(result.flatMap(\.rows).map(\.id), day.items.map(\.id))
        XCTAssertEqual(result.flatMap(\.rows).map { $0.info.setup }, day.items.map { $0.info.setup })
        XCTAssertEqual(book.days(owner)[0].state.notices, day.state.notices)
        XCTAssertEqual(book.timing(owner, day: day.id).end, "10:25")
        XCTAssertEqual(ShotLabels(book.drafts[i])[shot], "03-02")
        book.drafts[i].setNumberLock(false)
        XCTAssertEqual(ShotLabels(book.drafts[i])[shot], "03-02")
        let after = try JSONDecoder().decode(Book.self, from: Archive().encode(book))
        XCTAssertEqual(ShotLabels(after.drafts[i])[shot], "03-02")
        let index = try XCTUnwrap(book.drafts[i].items.firstIndex { $0.id == shot })
        book.drafts[i].items[index].info.number = "42"
        XCTAssertEqual(ShotLabels(book.drafts[i])[shot], "04-42")
    }

    func testWholeMoveAndRemovalReconcilePendingAndScheduled() throws {
        var book = Batch2Fixture.make()
        let owner = try XCTUnwrap(book.scopeID)
        let board = try XCTUnwrap(book.boards(owner).first)
        let day = book.days(owner)[0]
        let target = board.state.scenes[3].id
        let group = Set(board.items[2...4].map(\.id))
        let revised = try XCTUnwrap(board.reordering(group, to: .endOfScene(target)))
        try book.applyBoardRevision(revised)
        let moved = book.blocks(owner, day: day.id)
        XCTAssertEqual(moved.count, 3)
        XCTAssertEqual(moved.last?.strip.scene, target)
        XCTAssertEqual(moved.last?.strip.estimate, 40)
        XCTAssertEqual(book.blocks(owner, day: nil).first?.strip.scene, target)
        var removed = revised
        removed.detachScene(target)
        try book.applyBoardRevision(removed)
        let ids = book.days(owner).map { Optional($0.id) } + [nil]
        XCTAssertFalse(ids.flatMap { book.blocks(owner, day: $0) }.contains { $0.strip.scene == target })
        XCTAssertEqual(book.blocks(owner, day: day.id).last?.strip.estimate, 40)
        XCTAssertEqual(book.days(owner)[0].items, day.items)
        XCTAssertEqual(book.production(owner).pending.first?.source, board.items[4].id)
        XCTAssertNil(book.blocks(owner, day: nil).first?.strip.scene)
    }

    func testPendingMixedGroupAndEmptyScene() throws {
        var book = Batch2Fixture.make()
        let owner = try XCTUnwrap(book.scopeID)
        let day = book.days(owner)[0]
        let grouped = book.blocks(owner, day: day.id)[2]
        try book.moveStrips(owner, ids: [grouped.id], to: nil)
        var board = try XCTUnwrap(book.boards(owner).first)
        let target = board.state.scenes[4].id
        board.items[2].info.scene = target
        try book.applyBoardRevision(board, allocations: [grouped.rows[0].id: 10, grouped.rows[1].id: 30])
        let waiting = book.blocks(owner, day: nil)
        XCTAssertEqual(waiting.count, 3)
        XCTAssertEqual(waiting[1].strip.scene, target)
        XCTAssertEqual(waiting[2].strip.scene, board.state.scenes[2].id)
        XCTAssertEqual(waiting.map(\.minutes), [20, 10, 30])
        let empty = SequenceScene(name: "现场补访")
        board.commitScene(empty, after: nil)
        try book.applyBoardRevision(board)
        let work = try book.schedule(owner, shots: [], scene: empty.id, to: nil)
        board.detachScene(empty.id)
        try book.applyBoardRevision(board)
        let retained = try XCTUnwrap(book.blocks(owner, day: nil).first { $0.id == work })
        XCTAssertNil(retained.strip.scene)
        XCTAssertEqual(retained.rows.first?.text, "现场补访")
    }

    func testCancelledTakeAndUncommittedSceneHaveNoEffect() throws {
        var book = Batch2Fixture.make()
        let owner = try XCTUnwrap(book.scopeID)
        let day = book.days(owner)[0]
        let first = day.items[0]
        let shot = try XCTUnwrap(first.source)
        XCTAssertEqual(book.activeUses(shot).count, 1)
        try book.editStrips(owner, ids: [first.stripID]) { _, rows in rows[0].info.status = "取消" }
        XCTAssertEqual(book.activeUses(shot).count, 0)
        XCTAssertEqual(book.uses(shot).count, 1)
        var board = try XCTUnwrap(book.boards(owner).first)
        board.setNumberLock(true)
        let anchor = board.state.scenes[1].id
        let prior = board
        var preview = board
        let id = preview.insertScene(after: anchor)
        XCTAssertEqual(board, prior)
        XCTAssertEqual(preview.sceneNumber(id), "02A")
        board.commitScene(preview.state.scenes[2], after: anchor)
        XCTAssertEqual(board, preview)
    }
}
