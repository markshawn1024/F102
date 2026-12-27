import PDFKit
import XCTest

@testable import F102

final class SchedulingTests: XCTestCase {
    private func fixture() throws -> (Book, UUID, UUID, UUID) {
        let book = Batch2Fixture.make()
        let owner = try XCTUnwrap(book.scopeID)
        let days = book.days(owner)
        return (book, owner, try XCTUnwrap(days.first?.id), try XCTUnwrap(days.last?.id))
    }
    @MainActor func testCrossDayTransactionFrozenCallSheetsAndPersistence() throws {
        var (book, owner, first, second) = try fixture()
        Batch2Fixture.notices(&book)
        let days = book.days(owner)
        let before = book.blocks(owner, day: first)
        let anchor = book.blocks(owner, day: second)[2]
        let items = before[2].rows
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(book.timing(owner, day: first).minutes, 115)
        XCTAssertEqual(book.timing(owner, day: second).minutes, 180)
        XCTAssertEqual(book.timing(owner, day: first).end, "10:25")
        XCTAssertEqual(book.timing(owner, day: second).end, "19:30")
        XCTAssertEqual(book.timing(owner, day: nil).minutes, 20)
        XCTAssertTrue(days.allSatisfy { book.conflicts($0).isEmpty })
        let folder = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .create()
        let app = Studio(root: folder)
        app.book = book
        XCTAssertTrue(
            app.perform { try $0.moveStrips(owner, ids: [before[2].id], to: second, before: anchor.id) })
        let moved = app.book.days(owner)
        XCTAssertEqual(app.book.boards(owner), book.boards(owner))
        XCTAssertEqual(app.book.production(owner).pending, book.production(owner).pending)
        XCTAssertEqual(app.book.timing(owner, day: first).minutes, 75)
        XCTAssertEqual(app.book.timing(owner, day: first).end, "09:45")
        XCTAssertEqual(app.book.timing(owner, day: second).minutes, 220)
        XCTAssertEqual(app.book.timing(owner, day: second).end, "20:10")
        XCTAssertEqual(Set(moved.flatMap(\.items).compactMap(\.source)).count, 7)
        XCTAssertEqual(Array(moved[1].items[2...3]).map(\.id), items.map(\.id))
        let setup = try XCTUnwrap(moved[1].state.setups.first)
        XCTAssertEqual(moved[1].state.setups.count, 1)
        XCTAssertNotEqual(setup.id, days[0].state.setups[0].id)
        XCTAssertEqual(setup.history, days[0].state.setups[0].history)
        XCTAssertEqual(setup.drawing, days[0].state.setups[0].drawing)
        XCTAssertEqual(moved[1].attached(setup.id).map(\.id), items.map(\.id))
        let deleted = moved[0].editableNotice.changes(app.book.noticeBase(moved[0])).filter { $0.key == "删除" }
        let added = moved[1].editableNotice.changes(app.book.noticeBase(moved[1])).filter { $0.key == "新增" }
        XCTAssertEqual(deleted.compactMap(\.row), items.map(\.id))
        XCTAssertEqual(added.compactMap(\.row), items.map(\.id))
        XCTAssertEqual(moved.map { $0.state.notices[0] }, days.map { $0.state.notices[0] })
        XCTAssertEqual(app.history.count, 1)
        app.undo()
        XCTAssertEqual(app.book, book)
        app.redo()
        XCTAssertEqual(app.book.days(owner), moved)
        let index = try XCTUnwrap(app.book.drafts.firstIndex { $0.id == second })
        let next = app.book.noticeBase(moved[1])
        let changes = moved[1].editableNotice.changes(next)
        for change in changes {
            app.book.drafts[index].editableNotice.resolve(change, next, accept: true)
        }
        XCTAssertTrue(app.save())
        let reopened = Studio(root: folder)
        let latest = reopened.book.days(owner)[1]
        XCTAssertEqual(latest.editableNotice.content.lines.map(\.id), next.lines.map(\.id))
        XCTAssertTrue(latest.editableNotice.changes(reopened.book.noticeBase(latest)).isEmpty)
        XCTAssertEqual(latest.editableNotice.fields["停车"], "北门访客车位")
        XCTAssertEqual(latest.editableNotice.fields["各岗位与个人到场时间"], "摄影甲 16:00")
        XCTAssertEqual(latest.editableNotice.content.lines[0].place, "北门装卸平台")
        XCTAssertEqual(latest.state.notices[0], days[1].state.notices[0])
        let pdf = try Paper(latest.state.notices[0].printable(), reopened, .call).data()
        let text = try XCTUnwrap(PDFDocument(data: pdf)?.string)
        XCTAssertTrue(text.contains("2027-01-13"))
        XCTAssertTrue(text.contains("04-01"))
        XCTAssertTrue(text.contains("06-01"))
        XCTAssertFalse(text.contains("03-01"))
        try pdf.write(to: fixtures.appendingPathComponent("DAY02-V1-跨日后复印.pdf"))
    }
    func testPendingReshootCancellationAndCoverage() throws {
        var (book, owner, first, second) = try fixture()
        let pending = try XCTUnwrap(book.blocks(owner, day: nil).first)
        try book.moveStrips(owner, ids: [pending.id], to: first)
        XCTAssertEqual(book.timing(owner, day: first).minutes, 135)
        XCTAssertEqual(Set(book.days(owner).flatMap(\.items).compactMap(\.source)).count, 8)
        XCTAssertThrowsError(
            try book.schedule(
                owner, shots: pending.rows.compactMap(\.source), scene: pending.strip.scene, to: second))
        try book.repeatStrips(owner, ids: [pending.id], to: second)
        let added = try XCTUnwrap(book.blocks(owner, day: second).last)
        XCTAssertNotEqual(added.id, pending.id)
        XCTAssertNotEqual(added.rows[0].id, pending.rows[0].id)
        XCTAssertEqual(added.rows[0].source, pending.rows[0].source)
        XCTAssertEqual(added.rows[0].info.status, "待拍")
        XCTAssertEqual(book.days(owner).flatMap(\.items).compactMap(\.source).count, 9)
        XCTAssertEqual(Set(book.days(owner).flatMap(\.items).compactMap(\.source)).count, 8)
        try book.editStrips(owner, ids: [added.id]) { _, rows in rows[0].info.status = "取消" }
        XCTAssertEqual(book.timing(owner, day: second).minutes, 180)
        XCTAssertEqual(
            Set(book.days(owner).flatMap(\.items).filter { $0.info.status != "取消" }.compactMap(\.source)).count,
            8)
    }
    func testDayBreakRequiresAllocationAndCanMerge() throws {
        var (book, owner, first, _) = try fixture()
        let original = book
        let group = try XCTUnwrap(book.blocks(owner, day: first).last)
        let a = group.rows[0].id
        let b = group.rows[1].id
        XCTAssertThrowsError(try book.insertWork(first, title: "休息", minutes: 15, before: b)) {
            XCTAssertTrue($0 is SplitAllocation)
        }
        XCTAssertEqual(book, original)
        XCTAssertThrowsError(
            try book.insertWork(first, title: "休息", minutes: 15, before: b, allocations: [a: 15, b: 40]))
        XCTAssertEqual(book, original)
        try book.insertWork(first, title: "休息", minutes: 15, before: b, allocations: [a: 15, b: 25])
        let blocks = book.blocks(owner, day: first)
        XCTAssertEqual(blocks.compactMap(\.minutes), [30, 45, 15, 15, 25])
        XCTAssertEqual(blocks[2].rows[0].id, a)
        XCTAssertEqual(blocks[3].rows[0].text, "休息")
        XCTAssertEqual(blocks[4].rows[0].id, b)
        XCTAssertEqual(book.timing(owner, day: first).end, "10:40")
        XCTAssertThrowsError(try book.mergeStrips(owner, ids: [blocks[2].id, blocks[4].id]))
        let rest = blocks[3].rows[0].id
        try book.resequence(
            first, rows: book.days(owner)[0].items.map(\.id).filter { $0 != rest }, remove: [rest])
        try book.mergeStrips(owner, ids: [blocks[2].id, blocks[4].id])
        let merged = try XCTUnwrap(book.blocks(owner, day: first).last)
        XCTAssertEqual(merged.rows.map(\.id), [a, b])
        XCTAssertEqual(merged.minutes, 40)
        XCTAssertEqual(book.timing(owner, day: first).minutes, 115)
    }
    func testSetupSubsetSplitAndAtomicInvalidMove() throws {
        var (book, owner, first, second) = try fixture()
        let group = try XCTUnwrap(book.blocks(owner, day: first).last)
        let setup = try XCTUnwrap(group.rows[0].info.setup)
        let waiting = try XCTUnwrap(book.blocks(owner, day: nil).first)
        try book.moveStrips(owner, ids: [waiting.id], to: first)
        try book.editStrips(owner, ids: [waiting.id]) { _, rows in rows[0].info.setup = setup }
        try book.splitStrip(owner, id: group.id, rows: [group.rows[1].id], firstMinutes: 15)
        let halves = book.blocks(owner, day: first).filter {
            $0.rows.first?.info.setup == setup && $0.id != waiting.id
        }
        XCTAssertEqual(halves.compactMap(\.minutes), [15, 25])
        let both = Set(halves.map(\.id))
        let old = book
        XCTAssertThrowsError(try book.moveStrips(owner, ids: both, to: second, before: UUID()))
        XCTAssertEqual(book, old)
        try book.moveStrips(owner, ids: both, to: second)
        let dest = book.days(owner)[1]
        let copy = try XCTUnwrap(dest.state.setups.first)
        XCTAssertEqual(dest.state.setups.count, 1)
        XCTAssertEqual(dest.attached(copy.id).count, 2)
        XCTAssertEqual(book.days(owner)[0].attached(setup).map(\.id), waiting.rows.map(\.id))
        let i = try XCTUnwrap(book.drafts.firstIndex { $0.id == first })
        book.drafts[i].state.setups[0].drawing.elements[0].rotation = 71
        XCTAssertEqual(book.days(owner)[1].state.setups[0], copy)
    }
    func testManualAnchorsExplicitOvernightLockedParallelAndPrivacy() throws {
        var day = Draft(
            kind: .plan,
            items: [
                Item(text: "集合", time: "09:10"),
                Item(text: "内部", note: "不应外传", detail: Details(minutes: 20, internalOnly: true)),
                Item(text: "午后", time: "15:00–16:00", detail: Details(camera: "B 机", locked: true)),
                Item(text: "并行", time: "15:30–16:00", detail: Details(camera: "B 机")),
                Item(text: "夜戏", time: "23:40–次日00:20"),
            ])
        day.state.startTime = "09:10"
        var book = Book(drafts: [day])
        try book.calculateDay(day.id)
        XCTAssertEqual(book.drafts[0].items[1].time, "")
        XCTAssertNil(day.items[0].detailMinutes)
        XCTAssertNil(Item(time: "23:50–00:20").interval)
        XCTAssertEqual(book.timing(nil, day: day.id).unknown, 1)
        XCTAssertEqual(book.timing(nil, day: day.id).minutes, 150)
        XCTAssertEqual(book.timing(nil, day: day.id).occupied, 100)
        XCTAssertEqual(book.timing(nil, day: day.id).end, "次日00:20")
        XCTAssertFalse(book.noticeBase(day).lines.contains { $0.id == day.items[1].id })
        let conflict = try XCTUnwrap(book.conflicts(day).first)
        XCTAssertTrue(conflict.message.contains("机号"))
        try book.acceptParallel(day.id, conflict: conflict.id, accept: true)
        XCTAssertTrue(book.conflicts(book.drafts[0]).allSatisfy(\.accepted))
        book.drafts[0].items[3].info.camera = "A 机"
        XCTAssertTrue(book.conflicts(book.drafts[0]).allSatisfy { !$0.accepted })
        let original = book
        XCTAssertThrowsError(try book.moveStrips(nil, ids: [day.items[0].id, day.items[2].id], to: nil))
        XCTAssertEqual(book, original)
        XCTAssertThrowsError(
            try book.editStrips(nil, ids: [day.items[2].id]) { _, rows in rows[0].time = "14:00" })
        XCTAssertEqual(book, original)
    }
}

extension SchedulingTests {
    func testDayReorderAndRemovalArchiveNoticeWithoutPlaceholder() throws {
        var (book, owner, first, second) = try fixture()
        let dates = book.days(owner).map(\.date)
        Batch2Fixture.notices(&book)
        let frozen = book.days(owner)[0].state.notices[0]
        let moved = book.days(owner)[0].items.map(\.id)
        try book.reorderDay(second, before: first)
        XCTAssertEqual(book.days(owner).map(\.id), [second, first])
        XCTAssertEqual(book.days(owner).map(\.date), Array(dates.reversed()))
        XCTAssertEqual(book.days(owner).map(book.dayDisplay), ["DAY 01", "DAY 02"])
        XCTAssertEqual(book.days(owner).map(\.title), ["DAY 02", "DAY 01"])
        try book.removeDay(first, to: nil)
        XCTAssertEqual(book.days(owner).map(\.id), [second])
        XCTAssertEqual(Array(book.production(owner).pending.suffix(moved.count)).map(\.id), moved)
        let archive = try XCTUnwrap(book.group(.call, owner).first)
        XCTAssertEqual(archive.currentNotice, frozen)
        XCTAssertTrue(archive.items.isEmpty)
        var restore = book
        let grouped = Array(restore.production(owner).pending.suffix(2))
        let movedStrip = try restore.schedule(
            owner, shots: grouped.compactMap(\.source), scene: nil, to: second)
        let added = try XCTUnwrap(restore.blocks(owner, day: second).first { $0.id == movedStrip })
        XCTAssertEqual(added.rows.map(\.id), grouped.map(\.id))
        XCTAssertEqual(added.minutes, 40)
        XCTAssertEqual(Set(added.rows.compactMap { $0.info.setup }).count, 1)
        let drawings = book.production(owner).setups
        XCTAssertEqual(drawings.count, 1)
        XCTAssertEqual(book.production(owner).pending.filter { $0.info.setup == drawings[0].id }.count, 2)
        var solo = Draft(kind: .plan)
        solo.state.setups = [Setup(name: "空场布置")]
        var standalone = Book(drafts: [solo])
        try standalone.removeDay(solo.id, to: nil)
        XCTAssertTrue(standalone.drafts.isEmpty)
        XCTAssertEqual(standalone.production(nil).setups, solo.state.setups)
    }

    func testPrivateNoticeAndReintroducedExecutionAfterIgnoredRemoval() throws {
        let book = Book()
        let person = Item(text: "合成拍摄", note: "内部备注")
        let admin = Item(text: "内部费用", detail: Details(internalOnly: true))
        var day = Draft(kind: .plan, title: "前期访谈", items: [person, admin])
        day.generate(book.noticeBase(day))
        day.editableNotice.fields["联系人"] = "制片甲"
        day.editableNotice.fields["联系方式"] = "示例分机 01"
        XCTAssertEqual(day.editableNotice.printable().schedule, "合成拍摄")
        XCTAssertTrue(day.editableNotice.printable().phone.isEmpty)
        XCTAssertTrue(day.editableNotice.printable().contact.isEmpty)
        day.editableNotice.shareContacts = true
        XCTAssertEqual(day.editableNotice.printable().phone, "示例分机 01")
        day.items.removeFirst()
        let removal = book.noticeBase(day)
        day.editableNotice.resolve(
            try XCTUnwrap(day.editableNotice.changes(removal).first), removal, accept: false)
        XCTAssertEqual(day.editableNotice.content.lines.count, 1)
        var revised = person
        revised.text = "合成拍摄改稿"
        day.items.insert(revised, at: 0)
        let addition = book.noticeBase(day)
        let diff = try XCTUnwrap(day.editableNotice.changes(addition).first)
        XCTAssertTrue(diff.conflict)
        day.editableNotice.resolve(diff, addition, accept: true)
        day.editableNotice.resolve(diff, addition, accept: true)
        XCTAssertEqual(day.editableNotice.content, addition)
        XCTAssertEqual(day.editableNotice.content.lines.count, 1)
        day.editableNotice.confirmed = true
        day.editableNotice.sent = true
        let issued = day.editableNotice
        day.editableNotice.content.lines[0].place = "覆盖尝试"
        XCTAssertEqual(day.editableNotice, issued)
    }

    func testUnknownDurationResumeAndManualMidnightReview() throws {
        var d = Draft(
            kind: .plan,
            items: [
                Item(text: "准备", detail: Details(minutes: 20)),
                Item(text: "采访"),
                Item(text: "工时未定时不猜测开始时间", detail: Details(minutes: 10)),
                Item(text: "手工锚点", time: "23:30", detail: Details(minutes: 20)),
                Item(text: "夜场", detail: Details(minutes: 40)),
                Item(text: "错误日期", time: "01:10", detail: Details(minutes: 10)),
            ])
        d.state.startTime = "20:00"
        var book = Book(drafts: [d])
        try book.calculateDay(d.id)
        let values = book.days(nil)[0].items.map(\.time)
        XCTAssertEqual(values, ["20:00–20:20", "20:20", "", "23:30", "23:50–次日00:30", "01:10"])
        XCTAssertEqual(book.timing(nil, day: d.id).unknown, 1)
        XCTAssertEqual(book.timing(nil, day: d.id).minutes, 100)
        XCTAssertTrue(book.issues(book.drafts[0]).contains { $0.0 == d.items[5].id && $0.1.contains("次日") })
        book.drafts[0].items[5].time = "次日01:10"
        try book.calculateDay(d.id)
        XCTAssertEqual(book.timing(nil, day: d.id).end, "次日01:20")
        XCTAssertFalse(book.issues(book.drafts[0]).contains { $0.1.contains("次日") })
    }
    func testManualIntervalWinsAndDetailMinutesAreExclusive() throws {
        var (book, owner, first, second) = try fixture()
        let block = book.blocks(owner, day: first)[2]
        let ids = block.rows.map(\.id)
        try book.setDetailMinutes(first, id: ids[0], minutes: 15, allocations: [ids[0]: 15, ids[1]: 25])
        XCTAssertNil(book.blocks(owner, day: first)[2].strip.estimate)
        XCTAssertEqual(book.timing(owner, day: first).minutes, 115)
        try book.setDetailMinutes(first, id: ids[1], minutes: 30)
        XCTAssertEqual(book.timing(owner, day: first).minutes, 120)
        XCTAssertEqual(book.timing(owner, day: first).end, "10:30")
        try book.editStrips(owner, ids: [block.id]) { _, rows in
            rows[1].time = "10:00–10:40"
        }
        XCTAssertEqual(book.timing(owner, day: first).minutes, 130)
        XCTAssertThrowsError(try book.editStrips(owner, ids: [block.id]) { value, _ in value.estimate = 45 })
        try book.repeatRow(ids[1], from: first, to: second)
        let repeated = try XCTUnwrap(book.days(owner)[1].items.last)
        XCTAssertNotEqual(repeated.id, ids[1])
        XCTAssertEqual(repeated.source, block.rows[1].source)
        XCTAssertEqual(repeated.info.minutes, 40)
        XCTAssertEqual(repeated.info.status, "待拍")
        XCTAssertNotEqual(repeated.info.setup, block.rows[1].info.setup)
    }
}

extension SchedulingTests {
    @MainActor func testUnapprovedFrozenContactsNeverPrintUntilAuthorizedOnNewDraft() throws {
        let dir = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        let studio = Studio(root: dir)
        var day = Draft(kind: .plan, title: "合成采访", date: "2027-01-12", items: [Item(text: "采访")])
        day.generate(studio.book.noticeBase(day))
        day.editableNotice.fields["联系人"] = "PRIVATELEAD"
        day.editableNotice.fields["联系方式"] = "PRIVATEEXT"
        day.editableNotice.fields.removeValue(forKey: "允许导出联系信息")
        day.editableNotice.confirmed = true
        let frozen = day.editableNotice
        let cold = try JSONDecoder().decode(Notice.self, from: JSONEncoder().encode(frozen))
        XCTAssertFalse(cold.shareContacts)
        XCTAssertTrue(cold.printable().phone.isEmpty)
        XCTAssertTrue(cold.printable().contact.isEmpty)
        let hidden = try XCTUnwrap(PDFDocument(data: Paper(cold.printable(), studio, .call).data())?.string)
        XCTAssertFalse(hidden.contains("PRIVATE"))
        XCTAssertTrue(hidden.contains("2027-01-12"))
        day.fork(frozen)
        day.editableNotice.shareContacts = true
        let visible = try XCTUnwrap(
            PDFDocument(data: Paper(day.editableNotice.printable(), studio, .call).data())?.string)
        XCTAssertEqual(day.editableNotice.printable().contact, "PRIVATELEAD")
        XCTAssertEqual(day.editableNotice.printable().phone, "PRIVATEEXT")
        XCTAssertTrue(visible.contains("PRIVATELEAD"), visible)
        XCTAssertTrue(visible.contains("PRIVATEEXT"))
        XCTAssertEqual(day.state.notices.first, frozen)
        day.fork(day.editableNotice)
        XCTAssertFalse(day.editableNotice.shareContacts)
        XCTAssertEqual(day.state.notices[1].printable().phone, "PRIVATEEXT")
    }

    func testRevisedIgnoredAdditionRequiresExplicitOrderedReinstatement() throws {
        let book = Book()
        var d = Draft(kind: .plan, items: [Item(text: "B"), Item(text: "C")])
        d.generate(book.noticeBase(d))
        d.items.insert(Item(text: "A", time: "07:00"), at: 0)
        let first = book.noticeBase(d)
        let add = try XCTUnwrap(d.editableNotice.changes(first).first)
        d.editableNotice.resolve(add, first, accept: false)
        XCTAssertEqual(d.editableNotice.content.lines.map(\.event), ["B", "C"])
        XCTAssertEqual(d.editableNotice.ignored, [add.id])
        d.items[0].time = "07:30"
        let second = book.noticeBase(d)
        var draft = try JSONDecoder().decode(Notice.self, from: JSONEncoder().encode(d.editableNotice))
        let changes = draft.changes(second)
        XCTAssertEqual(changes.map(\.key), ["新增"])
        draft.resolve(try XCTUnwrap(changes.first), second, accept: true)
        XCTAssertEqual(draft.content.lines.map(\.event), ["A", "B", "C"])
        XCTAssertEqual(draft.content.lines.first?.time, "07:30")
        XCTAssertTrue(draft.ignored.isEmpty)
        XCTAssertTrue(draft.changes(second).isEmpty)
        draft.resolve(try XCTUnwrap(changes.first), second, accept: true)
        XCTAssertEqual(draft.content, second)
    }

    func testProductionScopeAndOmissionValidatedAtEveryScheduleEntry() throws {
        var (book, owner, first, second) = try fixture()
        var excluded = Draft(kind: .shots, title: "B")
        excluded.state.owner = owner
        excluded.items = [Item(text: "排除稿")]
        let foreignID = excluded.items[0].id
        book.drafts.append(excluded)
        let prior = book
        XCTAssertEqual(book.boards(owner).count, 1)
        XCTAssertThrowsError(try book.schedule(owner, shots: [foreignID], scene: nil, to: first))
        XCTAssertThrowsError(
            try book.schedule(owner, shots: [foreignID], scene: nil, to: first, repeatShoot: true))
        XCTAssertEqual(book, prior)
        let block = book.blocks(owner, day: first)[2]
        let board = try XCTUnwrap(book.drafts.firstIndex { $0.kind == .shots })
        let blocked = block.rows[0]
        let active = block.rows[1]
        book.drafts[board].items[2].info.omitted = true
        let omitted = book
        XCTAssertFalse(book.drafts[board].availableShots.contains { $0.id == blocked.source })
        XCTAssertThrowsError(try book.repeatRow(blocked.id, from: first, to: second))
        XCTAssertThrowsError(try book.repeatStrips(owner, ids: [block.id], to: second))
        XCTAssertEqual(book, omitted)
        try book.repeatRow(active.id, from: first, to: second)
        book.drafts[board].state.scenes[2].omitted = true
        let sceneOmitted = book
        XCTAssertThrowsError(try book.repeatRow(active.id, from: first, to: second))
        XCTAssertThrowsError(try book.repeatStrips(owner, ids: [block.id], to: nil))
        XCTAssertFalse(book.drafts[board].availableShots.contains { $0.id == active.source })
        XCTAssertEqual(book, sceneOmitted)
        var p = prior.production(owner)
        p.boards = [excluded.id]
        book = prior
        book.setProduction(p)
        XCTAssertThrowsError(try book.repeatRow(active.id, from: first, to: second))
        XCTAssertThrowsError(try book.repeatStrips(owner, ids: [block.id], to: second))
    }

    func testDetachedShotIsNeverAnEmptySceneOrAnExpansionTarget() throws {
        var (book, owner, first, _) = try fixture()
        let index = try XCTUnwrap(book.drafts.firstIndex { $0.kind == .shots })
        let scene = SequenceScene(name: "新场", breakdown: ["预计拍摄分钟": "45"])
        book.drafts[index].state.scenes.append(scene)
        let old = try book.schedule(owner, shots: [], scene: scene.id, to: first)
        try book.editStrips(owner, ids: [old]) { _, items in items[0].info.detachedShot = true }
        let shot = Item(text: "新镜", detail: Details(scene: scene.id))
        book.drafts[index].items.append(shot)
        XCTAssertThrowsError(try book.expandScene(owner, block: old, shots: [shot.id]))
        var alternate = book
        let replacement = try alternate.schedule(owner, shots: [], scene: scene.id, to: first)
        XCTAssertNotEqual(replacement, old)
        let id = try book.schedule(owner, shots: [shot.id], scene: scene.id, to: first)
        XCTAssertEqual(book.blocks(owner, day: first).first(where: { $0.id == id })?.strip.estimate, 45)
    }

    func testPrivateExecutionNeverEntersAIInputs() throws {
        let privateRow = Item(
            text: "PRIVATE_TEXT", time: "PRIVATE_TIME", place: "PRIVATE_SITE",
            detail: Details(camera: "PRIVATE_CAMERA", locked: true, privateSource: true))
        var d = Draft(kind: .plan, title: "测试", date: "PRIVATE_DATE", items: [privateRow])
        let book = Book(drafts: [d])
        let planning = book.dayRequest(.planning, for: d)
        XCTAssertEqual(planning.inputs, [privateRow.id.uuidString + " 跨项目安排 · 已隐去"])
        XCTAssertEqual(planning.allowed, [privateRow.id])
        XCTAssertEqual(planning.targets, [Item(id: privateRow.id)])
        XCTAssertEqual(book.dayRequest(.lighting, for: d).inputs, ["跨项目安排 · 已隐去"])
        XCTAssertTrue(d.restrictNoticeAI)
        d.generate(book.noticeBase(d))
        d.editableNotice.confirmed = true
        let frozen = d.editableNotice
        d.items.removeAll()
        d.fork(frozen)
        XCTAssertTrue(d.restrictNoticeAI)
        d = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(d))
        XCTAssertTrue(d.restrictNoticeAI)
        XCTAssertEqual(d.state.notices.first, frozen)
        d.generate(book.noticeBase(d))
        XCTAssertFalse(d.restrictNoticeAI)
        d.state.noticeID = frozen.id
        XCTAssertTrue(d.restrictNoticeAI)
        d.items = [privateRow]
        d.items[0].info.privateSource = nil
        d.state.privateSource = true
        XCTAssertTrue(d.restrictNoticeAI)
        XCTAssertFalse(book.dayRequest(.lighting, for: d).inputs.joined().contains("PRIVATE"))
    }
}
