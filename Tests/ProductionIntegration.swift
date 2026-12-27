import PDFKit
import SwiftUI
import XCTest

@testable import F102

final class ProductionIntegration: XCTestCase {
    private func sandbox() throws -> URL {
        try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
    }
    @MainActor func testV1PreservesExtensionsAtEveryLevelAndRejectsConcurrentChanges() throws {
        let root = try sandbox()
        let storage = root.appendingPathComponent("drafts.json")
        var b = Batch2Fixture.make()
        Batch2Fixture.notices(&b)
        b.version = 1
        b.productions = nil
        b.navigate(.day)
        for i in b.drafts.indices {
            b.drafts[i].state.strips = nil
            for j in b.drafts[i].items.indices { b.drafts[i].items[j].info.stripID = nil }
        }
        b.drafts[2].items.append(Item(text: "临时采访", time: "09:10"))
        let original = b.drafts
        let opaque = ["vendor": "合成扩展"]
        typealias Obj = [String: Any]
        func extend(_ object: Obj) -> Obj {
            var result = object
            if object["id"] != nil { result["opaque"] = opaque }
            for (key, v) in object {
                if let nested = v as? Obj { result[key] = extend(nested) }
                if let rows = v as? [Obj] { result[key] = rows.map(extend) }
            }
            return result
        }
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(b)) as? Obj)
        let bytes = try JSONSerialization.data(withJSONObject: extend(obj))
        try bytes.write(to: storage)
        var a = Archive()
        XCTAssertThrowsError(try a.read(storage, allowUpgrade: false))
        XCTAssertEqual(try Data(contentsOf: storage), bytes)
        let backups = root.appendingPathComponent("Backups")
        try Data([0]).write(to: backups)
        XCTAssertThrowsError(try a.read(storage))
        XCTAssertEqual(try Data(contentsOf: storage), bytes)
        try FileManager.default.removeItem(at: backups)
        let newer = bytes + Data([32])
        XCTAssertThrowsError(try a.read(storage) { try newer.write(to: storage) })
        XCTAssertEqual(try Data(contentsOf: storage), newer)
        var upgraded = try a.read(storage)
        XCTAssertEqual(upgraded.version, 2)
        XCTAssertEqual(upgraded.drafts.map(\.id), original.map(\.id))
        XCTAssertEqual(upgraded.drafts.flatMap(\.items), original.flatMap(\.items))
        XCTAssertEqual(upgraded.drafts.map { $0.state.notices }, original.map { $0.state.notices })
        let p = try XCTUnwrap(upgraded.prefs.projects.first)
        let days = upgraded.days(p.id)
        XCTAssertEqual(days.map(\.id), original.filter { $0.kind == .plan }.map(\.id))
        XCTAssertEqual(upgraded.blocks(p.id, day: days[0].id).map(\.id), days[0].items.map(\.id))
        let row = days[0].items[0].id
        try upgraded.moveStrips(p.id, ids: [row], to: nil)
        upgraded.prefs.projects[0].resources.reverse()
        try a.encode(upgraded).write(to: storage)
        let count = try FileManager.default.contentsOfDirectory(atPath: backups.path).count
        var reader = Archive()
        let reopened = try reader.read(storage, allowUpgrade: false)
        XCTAssertEqual(reopened, upgraded)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).count, count)
        XCTAssertEqual(reader.unknown["items/" + row.uuidString]?["opaque"] as? [String: String], opaque)
        XCTAssertEqual(
            reader.unknown["resources/" + p.resources[0].id.uuidString]?["opaque"] as? [String: String], opaque)
        XCTAssertEqual(
            reader.unknown["scenes/" + b.boards(p.id)[0].state.scenes[0].id.uuidString]?["opaque"]
                as? [String: String], opaque)
        XCTAssertTrue(
            reader.unknown.keys.contains { $0.hasPrefix("notices/") && $0.contains("/content/lines/") })
        XCTAssertEqual(try reader.read(storage), reopened)
    }

    @MainActor func testIndependentCopyWithSetupPendingAndFrozenVersions() throws {
        var book = Batch2Fixture.make()
        Batch2Fixture.notices(&book)
        let project = try XCTUnwrap(book.prefs.projects.first)
        let old = book
        try book.duplicateProject(project)
        let target = try XCTUnwrap(book.scopeID)
        XCTAssertNotEqual(target, project.id)
        let p = book.production(target)
        let days = book.days(target)
        let board = try XCTUnwrap(book.boards(target).first)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(p.dayOrder, days.map(\.id))
        XCTAssertEqual(p.pending.first?.source, board.items[4].id)
        XCTAssertNotEqual(p.pending.first?.stripID, old.production(project.id).pending.first?.stripID)
        XCTAssertEqual(days[0].items[2].info.setup, days[0].state.setups.first?.id)
        XCTAssertEqual(days[0].items[2].stripID, days[0].items[3].stripID)
        XCTAssertEqual(days[0].items[2].info.location, book.resources(target)[1].id)
        XCTAssertEqual(days[0].items[2].source, board.items[2].id)
        XCTAssertEqual(book.blocks(target, day: days[0].id)[2].strip.estimate, 40)
        XCTAssertTrue(days[0].editableNotice.changes(book.noticeBase(days[0])).isEmpty)
        XCTAssertEqual(days[1].state.notices.first?.content.lines.map(\.id), days[1].items.map(\.id))
        XCTAssertEqual(book.days(project.id), old.days(project.id))
        book.delete(board)
        XCTAssertNil(book.production(target).pending.first?.source)
        XCTAssertTrue(book.production(target).pending.first?.text.contains("03-03") == true)
        XCTAssertEqual(book.production(project.id), old.production(project.id))
        book.updateProject(try XCTUnwrap(book.project(target)), dissolve: true)
        XCTAssertEqual(book.production(nil).pending.count, 1)
        XCTAssertEqual(book.days(nil).count, 2)
        XCTAssertEqual(book.resources(nil).count, project.resources.count)
    }

    @MainActor func testIssuedNumbersSurviveInsertionsMovesAndRestart() throws {
        let studio = Studio(root: try sandbox())
        var b = Batch2Fixture.make()
        Batch2Fixture.notices(&b)
        let owner = b.scopeID
        let original = b.days(owner)
        let i = try XCTUnwrap(b.drafts.firstIndex { $0.kind == .shots })
        var draft = b.drafts[i]
        let existing = draft.items[3].id
        let scene = draft.state.scenes[1].id
        draft.setNumberLock(true)
        let after = draft.insertScene(after: scene)
        XCTAssertEqual(draft.sceneNumber(after), "02A")
        let second = draft.insertScene(after: scene)
        XCTAssertEqual(draft.sceneNumber(second), "02B")
        draft.state.scenes.removeAll { $0.id == after }
        let third = draft.insertScene(after: second)
        XCTAssertEqual(draft.sceneNumber(third), "02C")
        draft.state.scenes[1].omitted = true
        let prior = draft
        let added = Item(text: "补充镜头", detail: Details(scene: draft.items[3].info.scene))
        draft.items.insert(added, at: 4)
        draft.issueNewNumbers(previous: prior)
        XCTAssertEqual(draft.number(draft.items[4]), "03-02A")
        let changed = try XCTUnwrap(draft.reordering([existing], to: .before(draft.items[0].id)))
        XCTAssertEqual(changed.number(changed.items[0]), "03-02")
        b.drafts[i] = changed
        studio.book = b
        XCTAssertTrue(studio.save())
        let again = Studio(root: studio.root).book
        XCTAssertEqual(again.days(owner), original)
        let reopened = again.drafts[i]
        XCTAssertEqual(ShotLabels(reopened)[existing], "03-02")
        XCTAssertEqual(reopened.state.scenes[1].omitted, true)
        XCTAssertEqual(again.uses(existing).first?.1.id, original[0].items.last?.id)
        XCTAssertEqual(again.days(owner)[0].state.notices[0].content, original[0].state.notices[0].content)
        XCTAssertTrue(BreakdownNumbers([reopened, reopened]).conflicts.contains { $0.contains("03-02") })
    }

    @MainActor func testProjectNavigationAndAtomicRollback() throws {
        let s = Studio(root: try sandbox())
        s.book.navigate(.production, scope: "-")
        XCTAssertNil(s.book.current)
        XCTAssertTrue(s.book.drafts.isEmpty)
        s.perform { _ = try $0.addWork(nil, title: "独立采访", minutes: nil, to: nil) }
        XCTAssertTrue(s.book.drafts.isEmpty)
        s.book.create(.call, owner: nil, title: "开机通告")
        let call = try XCTUnwrap(s.book.selected)
        s.openProduction(nil)
        let initial = s.book
        let history = s.history.count
        XCTAssertFalse(
            s.perform { book in
                _ = try book.addWork(nil, title: "不应保存", minutes: 10, to: nil)
                try book.moveStrips(nil, ids: [UUID()], to: nil)
            })
        XCTAssertEqual(s.book, initial)
        XCTAssertEqual(s.history.count, history)
        s.jump(call, nil)
        s.goBack()
        XCTAssertEqual(s.book.tab, .production)
        s.goBack()
        XCTAssertEqual(s.book.selected, call)
        XCTAssertEqual(s.book.drafts.count, 1)
        for width in [700.0, 770, 1000, 1290] {
            let panel = WorkSplit<EmptyView, EmptyView>.width(width, wished: 280)
            XCTAssertGreaterThanOrEqual(width - panel, 470)
            XCTAssertTrue((230...280).contains(panel))
        }
    }

    @MainActor func testLargeListProjectionMoveFilterUndoAndSave() throws {
        let studio = Studio(root: try sandbox())
        var b = Book(version: 2)
        for i in 0..<24 {
            let items = (0..<50).map { Item(text: "第\(i)日 · 观察 \($0)", detail: Details(minutes: 5)) }
            b.create(.plan, owner: nil, title: "DAY \(i+1)", items: items)
        }
        b.navigate(.production, scope: "-")
        studio.book = b
        let days = b.days(nil)
        let ids = Set(days[0].items.prefix(12).map(\.id))
        let start = CFAbsoluteTimeGetCurrent()
        let first = StripScreen(book: b, owner: nil)
        XCTAssertEqual(first.visible.count, 1200)
        let anchor = days[23].items[24].id
        XCTAssertTrue(studio.perform { try $0.moveStrips(nil, ids: ids, to: days[23].id, before: anchor) })
        XCTAssertEqual(
            Array(studio.book.days(nil)[23].items[24..<36]).map(\.id), Array(days[0].items.prefix(12)).map(\.id)
        )
        var p = studio.book.production(nil)
        p.query = "第10日"
        studio.book.setProduction(p)
        XCTAssertEqual(StripScreen(book: studio.book, owner: nil).visible.count, 50)
        studio.book.navigate(.day)
        studio.book.navigate(.production)
        studio.undo()
        XCTAssertEqual(studio.book, b)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print("B2-PERF · 24 days × 50 items · project, move 12, filter, switch and undo · \(elapsed)s")
        XCTAssertTrue(studio.save())
        XCTAssertEqual(Studio(root: studio.root).book, b)
    }
}

extension ProductionIntegration {
    @MainActor func testSerializedWriteAndDeferredIndex() throws {
        let dir = try sandbox()
        let lib = Library(dir, deferred: true)
        let index = dir.appendingPathComponent("index.sqlite")
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))
        let first = Studio(root: dir)
        first.book = Batch2Fixture.make()
        XCTAssertTrue(first.save())
        let second = Studio(root: dir)
        let bytes = try Data(contentsOf: first.storage)
        XCTAssertEqual(second.archive.loadedBytes, bytes)
        first.book.drafts[0].title = "第一次更改"
        try withLibraryLock(first.storage) {
            XCTAssertFalse(first.save())
            XCTAssertEqual(try Data(contentsOf: first.storage), bytes)
            XCTAssertTrue(first.dirty)
        }
        XCTAssertTrue(first.save())
        second.book.drafts[0].title = "稍后并发更改"
        XCTAssertFalse(second.save())
        XCTAssertTrue(second.dirty)
        XCTAssertEqual(Studio(root: dir).book.drafts[0].title, "第一次更改")
        lib.openIndex(dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: index.path))
    }

    @MainActor func testDeletedShotCannotBecomeWholeScene() throws {
        var book = Batch2Fixture.make()
        let owner = book.scopeID
        let board = try XCTUnwrap(book.boards(owner).first)
        let first = try XCTUnwrap(book.days(owner).first)
        let day = first.id
        book.removeShots([board.items[0].id, board.items[2].id, board.items[4].id])
        let rows = book.blocks(owner, day: day)
        XCTAssertNil(rows[0].strip.scene)
        XCTAssertNil(rows[0].rows[0].source)
        XCTAssertEqual(rows[0].rows[0].id, first.items[0].id)
        XCTAssertTrue(rows[0].rows[0].text.contains("01-01"))
        XCTAssertEqual(rows[2].strip.scene, board.state.scenes[2].id)
        XCTAssertEqual(rows[2].strip.estimate, 40)
        XCTAssertNil(book.blocks(owner, day: nil).first?.strip.scene)
        let index = BreakdownIndex(book, owner: owner)
        XCTAssertTrue(index.all[0].scheduled.isEmpty)
        XCTAssertEqual(index.all[2].scheduled.count, 1)
        XCTAssertFalse(index.all[2].hasWhole)
        XCTAssertTrue(index.all[2].waiting.isEmpty)
    }
}

extension ProductionIntegration {
    func testImportedDraftNeverBecomesImplicitBackground() throws {
        var book = Batch2Fixture.make()
        let current = try XCTUnwrap(book.days(book.scopeID).first)
        for i in book.drafts.indices where [.text, .shots].contains(book.drafts[i].kind) {
            book.drafts[i].state.privateSource = true
            book.drafts[i].items[0].text = "外部明细"
            book.drafts[i].state.style = "外部风格"
        }
        var plan = RequestPlan(.writing, "本次已选")
        plan.attach(current, book)
        XCTAssertFalse(plan.context.values.contains { $0.contains("外部") })
        XCTAssertEqual(plan.context["画幅"], "16:9")
    }
}
