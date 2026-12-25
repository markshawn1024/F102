import XCTest

@testable import F102

final class ShotOrderTests: XCTestCase {
    func testDirectionsGapsEditorsAndOutOfBounds() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let size = CGSize(width: 400, height: 390)
        let rows =
            [a, b, c].enumerated().map { i, id in
                ShotRegion(kind: .row(id), rect: CGRect(x: 5, y: 5 + i * 108, width: 350, height: 100))
            } + [ShotRegion(kind: .editor, rect: CGRect(x: 110, y: 42, width: 200, height: 20))]
        func drop(_ y: Int, from id: UUID = a) -> ShotInsertion? {
            ShotDrop(at: CGPoint(x: 150, y: y), size: size, regions: rows, moving: [id], cards: false)?
                .insertion
        }
        XCTAssertEqual(ShotRegion.source(at: CGPoint(x: 50, y: 50), in: rows), a)
        XCTAssertNil(ShotRegion.source(at: CGPoint(x: 122, y: 50), in: rows))
        XCTAssertEqual(drop(154), .after(b))
        XCTAssertEqual(drop(54, from: b), .before(a))
        XCTAssertEqual(drop(110), .before(b))
        XCTAssertEqual(drop(235), .before(c))
        XCTAssertEqual(drop(310), .after(c))
        XCTAssertEqual(drop(377), .after(c))
        XCTAssertEqual(drop(50, from: c), .before(a))
        XCTAssertNil(drop(55))
        XCTAssertNil(drop(401))
        XCTAssertNil(drop(-1))
    }

    func testGridDropAndEmptyScene() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let scene = UUID()
        let regions =
            [a, b, c].enumerated().map { i, id in
                ShotRegion(kind: .row(id), rect: CGRect(x: 5 + i * 270, y: 8, width: 262, height: 280))
            } + [
                ShotRegion(kind: .header(scene), rect: CGRect(x: 5, y: 295, width: 1000, height: 30)),
                ShotRegion(kind: .header(nil), rect: CGRect(x: 5, y: 332, width: 1000, height: 30)),
            ]
        func drop(_ x: Int, _ y: Int, from ids: Set<UUID>) -> ShotInsertion? {
            ShotDrop(
                at: CGPoint(x: x, y: y), size: CGSize(width: 1100, height: 425), regions: regions,
                moving: ids, cards: true)?.insertion
        }
        XCTAssertEqual(drop(305, 28, from: [a]), .after(b))
        XCTAssertEqual(drop(602, 134, from: [a]), .before(c))
        XCTAssertEqual(drop(749, 134, from: [a]), .after(c))
        XCTAssertEqual(drop(999, 134, from: [a, b]), .after(c))
        XCTAssertEqual(drop(65, 307, from: [a, c]), .endOfScene(scene))
        XCTAssertEqual(drop(65, 348, from: [a]), .endOfScene(nil))
        XCTAssertNil(drop(595, 134, from: [a, c]))
    }

    func testFilteredAnchorsMoveGroupInDocumentOrder() throws {
        let items = ["A", "hidden", "B", "C", "D"].map { Item(text: $0) }
        let d = Draft(kind: .shots, items: items)
        let ids: Set = [items[2].id, items[0].id]
        let end = try XCTUnwrap(d.reordering(ids, to: .after(items[4].id)))
        XCTAssertEqual(end.items.map(\.text), ["hidden", "C", "D", "A", "B"])
        let start = try XCTUnwrap(end.reordering(ids, to: .before(items[3].id)))
        XCTAssertEqual(start.items.map(\.text), ["hidden", "A", "B", "C", "D"])
        XCTAssertEqual(start.items[0], items[1])
        XCTAssertNil(d.reordering([], to: .before(items[2].id)))
        XCTAssertNil(d.reordering(ids, to: .before(items[0].id)))
        XCTAssertNil(d.reordering(ids, to: .after(UUID())))
        XCTAssertNil(d.reordering([UUID()], to: .after(items[0].id)))
        XCTAssertNil(d.reordering([items[0].id], to: .before(items[1].id)))
        XCTAssertNil(d.reordering(ids, to: .endOfScene(UUID())))
    }

    func testSceneTransferPreservesVersionsNumbersAndReferences() throws {
        let left = SequenceScene(name: "室内", number: "03")
        let right = SequenceScene(name: "室外", number: "04", collapsed: true)
        let a = Item(
            text: "推门", image: "current.png", alternatives: ["line.png"],
            detail: Details(
                origin: Origin(draft: UUID(), blocks: [UUID()], quote: "开场"), scene: left.id, number: "7B"))
        let b = Item(text: "入场", detail: Details(scene: left.id))
        let c = Item(text: "街道")
        var d = Draft(kind: .shots, items: [a, b, c])
        d.state.scenes = [left, right]
        let moved = try XCTUnwrap(d.reordering([a.id], to: .endOfScene(right.id)))
        XCTAssertFalse(moved.state.scenes[1].collapsed)
        var expected = a
        expected.info.scene = right.id
        XCTAssertEqual(moved.items, [b, expected, c])
        XCTAssertEqual(moved.number(expected), "04-7B")
        XCTAssertEqual(moved.number(b), "03-01")
        let joined = try XCTUnwrap(moved.reordering([b.id], to: .after(a.id)))
        XCTAssertEqual(joined.items[1].info.scene, right.id)
        XCTAssertEqual(joined.number(joined.items[1]), "04-02")
        let ungrouped = try XCTUnwrap(joined.reordering([a.id], to: .endOfScene(nil)))
        expected.info.scene = nil
        XCTAssertEqual(ungrouped.items.last, expected)
        XCTAssertEqual(ungrouped.number(expected), "7B")
    }

    func testDisplayNumbersAndConflictsMatchPrintedSheet() {
        let scene = SequenceScene(number: "12")
        var d = Draft(
            kind: .shots,
            items: [
                Item(detail: Details(scene: scene.id, number: "02")), Item(detail: Details(scene: scene.id)),
                Item(), Item(detail: Details(number: "7A")),
            ])
        d.state.scenes = [scene]
        let labels = ShotLabels(d)
        XCTAssertEqual(d.items.map { labels[$0.id] }, d.items.map { d.number($0) })
        XCTAssertEqual(labels.conflicts, ["12-02"])
    }

    @MainActor func testPicturesUseDistinctDestinationsThroughLibraryAlias() throws {
        let fm = FileManager.default
        let directory = try fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        defer { try? fm.removeItem(at: directory) }
        let library = try directory.appendingPathComponent("Library").create()
        let alias = directory.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: library)
        let studio = Studio(root: alias)
        let shot = Item(text: "室内")
        studio.book.add(Draft(kind: .shots, items: [shot]))
        let first = Data("first".utf8)
        let second = Data("second".utf8)
        try studio.useImage(first, shot: shot.id)
        try studio.useImage(second, shot: shot.id)
        let versions = try XCTUnwrap(studio.book.shots.first).versions
        XCTAssertEqual(versions.count, 2)
        XCTAssertEqual(try versions.map { try Data(contentsOf: studio.url($0)) }, [second, first])
        XCTAssertFalse(fm.fileExists(atPath: library.appendingPathComponent("Images/.missing").path))
        XCTAssertThrowsError(try studio.newImageURL("../outside.png"))
        let outside = directory.appendingPathComponent("outside.png")
        try first.write(to: outside)
        try fm.createSymbolicLink(
            at: library.appendingPathComponent("Images/escape.png"), withDestinationURL: outside)
        XCTAssertThrowsError(try studio.newImageURL("escape.png"))
    }

    @MainActor func testMoveUndoRedoReopenAndShootingOrder() throws {
        let root = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(root: root)
        let items = ["开场", "街景", "采访"].map { Item(text: $0) }
        let board = Draft(kind: .shots, items: items)
        studio.book.add(board)
        let day = studio.book.arrange([items[1], items[0], items[1]], owner: nil, day: nil, camera: "A")
        let plan = try XCTUnwrap(studio.book.drafts.first { $0.id == day })
        let target = try XCTUnwrap(board.reordering([items[0].id], to: .after(items[2].id)))
        studio.checkpoint()
        studio.binding(board).wrappedValue = target
        XCTAssertEqual(studio.history.count, 1)
        XCTAssertEqual(studio.book.shots.map(\.text), ["街景", "采访", "开场"])
        XCTAssertTrue(studio.book.event(plan.items[1]).contains("03  开场"))
        studio.undo()
        XCTAssertEqual(studio.book.shots, items)
        studio.redo()
        XCTAssertTrue(studio.save())
        let reopened = Studio(root: root)
        XCTAssertEqual(reopened.book.shots, target.items)
        XCTAssertEqual(reopened.book.drafts.first { $0.id == day }, plan)
        XCTAssertEqual(reopened.book.uses(items[1].id).count, 2)
        XCTAssertTrue(reopened.book.event(plan.items[0]).contains("01  街景"))
    }
}
