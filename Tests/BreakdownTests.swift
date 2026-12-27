import PDFKit
import SwiftUI
import XCTest

@testable import F102

final class BreakdownTests: XCTestCase {
    func testT03CoverageAndGroupingInBothDomains() throws {
        var book = Batch2Fixture.make()
        let owner = book.scopeID
        let index = BreakdownIndex(book, owner: owner)
        XCTAssertEqual(index.scenes.map(\.number), ["01", "02", "03", "04", "05", "06"])
        XCTAssertEqual(index.scenes.flatMap(\.covered).count, 7)
        XCTAssertEqual(index.scenes[2].pendingNames, "03-03")
        XCTAssertEqual(index.scenes[2].pendingShots.count, 1)
        XCTAssertEqual(index.scenes[2].progress, "部分已排")
        XCTAssertEqual(index.groups.count, 4)
        let desk = try XCTUnwrap(index.groups.first { $0.name == "运营工位" })
        XCTAssertEqual(desk.numbers, "03、05")
        XCTAssertEqual(desk.covered, 3)
        XCTAssertEqual(desk.schedules, 3)
        XCTAssertEqual(desk.shotCount, 4)
        XCTAssertEqual(desk.timing.minutes, 110)
        XCTAssertEqual(desk.timing.unknown, 0)
        XCTAssertEqual(index.groups.first { $0.name == "直播间" }?.numbers, "02、06")
        var p = book.production(owner)
        p.breakdownFilter = BreakdownFilter(byLocation: true)
        book.setProduction(p)
        let locations = BreakdownIndex(book, owner: owner)
        XCTAssertEqual(locations.groups.count, 3)
        let building = try XCTUnwrap(locations.groups.first { $0.name == "南山 A 栋 8F" })
        XCTAssertEqual(building.numbers, "02、03、05、06")
        XCTAssertEqual(building.sceneCount, 4)
        XCTAssertEqual(building.shotCount, 6)
        XCTAssertEqual(building.timing.minutes, 180)
        XCTAssertEqual(locations.groups.flatMap(\.active).count, 8)
    }

    func testT03OnlyMoveSelectedExecutionAndKeepUnallocatedEstimate() throws {
        var book = Batch2Fixture.make()
        let owner = book.scopeID
        var p = book.production(owner)
        p.breakdownFilter = BreakdownFilter(byLocation: true)
        book.setProduction(p)
        let prior = BreakdownIndex(book, owner: owner)
        let target = try XCTUnwrap(prior.locations.last)
        let keys = prior.scenes[2].takes.map(\.id)
        let take = prior.scenes[2].scheduled[0]
        try book.relocateTakes(owner, takes: [take], location: target.id)
        let after = BreakdownIndex(book, owner: owner)
        XCTAssertEqual(after.scenes[2].takes.map(\.id), keys)
        XCTAssertEqual(after.scenes[2].takes[0].row.info.location, target.id)
        XCTAssertNotEqual(after.scenes[2].takes[1].row.info.location, target.id)
        XCTAssertEqual(after.scenes[2].scene, prior.scenes[2].scene)
        let other = try XCTUnwrap(after.groups.first { $0.resource?.id == target.id })
        XCTAssertEqual(other.numbers, "03、04")
        XCTAssertEqual(other.shotCount, 2)
        XCTAssertEqual(other.timing.minutes, 45)
        XCTAssertEqual(other.timing.unknown, 1)
        XCTAssertEqual(book.timing(owner, day: book.days(owner)[0].id).minutes, 115)
        var address = target
        address.address = "北门 12 号"
        try book.putBreakdownResource(address, owner: owner)
        XCTAssertEqual(book.production(owner).sets, p.sets)
        XCTAssertEqual(book.resources(owner).first { $0.id == address.id }?.address, address.address)
        let before = book
        XCTAssertThrowsError(try book.relocateTakes(owner, takes: [take], location: UUID()))
        XCTAssertEqual(book, before)
    }

    func testT02DistinctDraftIDsSameNamesAndFilters() throws {
        var book = Batch2Fixture.make()
        let owner = book.scopeID
        let original = try XCTUnwrap(book.boards(owner).first)
        var second = Draft(kind: .shots, title: original.title)
        second.state.owner = owner
        second.state.scenes = [SequenceScene(name: "同号场次")]
        book.drafts.append(second)
        var p = book.production(owner)
        p.boards = nil
        book.setProduction(p)
        XCTAssertTrue(BreakdownIndex(book, owner: owner).scenes.isEmpty)
        p.boards = [original.id, second.id]
        var other = Resource(kind: "剧情场景", name: "运营工位")
        p.sets.append(other)
        book.drafts[book.drafts.count - 1].state.scenes[0].setID = other.id
        book.setProduction(p)
        let all = BreakdownIndex(book, owner: owner)
        XCTAssertEqual(all.scenes.count, 7)
        XCTAssertEqual(all.groups.count, 5)
        XCTAssertEqual(Set(all.sourceNames.values).count, 2)
        XCTAssertEqual(BreakdownNumbers(all.boards).conflicts.count, 1)
        XCTAssertEqual(Set(all.groups.map(\.name)).count, 5)
        other.name = "新运营工位"
        try book.putBreakdownResource(other, owner: owner)
        XCTAssertEqual(BreakdownIndex(book, owner: owner).scenes.last?.setName, other.name)
        p = book.production(owner)
        p.breakdownFilter = BreakdownFilter(search: "03-02", period: "日", person: "运营员小林", progress: "部分已排")
        book.setProduction(p)
        XCTAssertEqual(BreakdownIndex(book, owner: owner).scenes.map(\.number), ["03"])
    }

    func testT03EmptyInterviewAddShotsLaterAndExplicitRepeat() throws {
        var book = Book(version: 2)
        var board = Draft(kind: .shots, title: "采访")
        var scene = SequenceScene(name: "先排后补")
        scene.breakdown = ["预计拍摄分钟": "45"]
        board.state.scenes = [scene]
        book.drafts = [board, Draft(kind: .plan, title: "采访日")]
        let day = book.drafts[1].id
        let first = BreakdownIndex(book, owner: nil)
        XCTAssertEqual(first.groups.first?.name, "待确认")
        _ = try book.scheduleBreakdown(nil, rows: first.scenes, selectedShots: [], day: day, repeatShoot: false)
        let interview = BreakdownIndex(book, owner: nil)
        XCTAssertEqual(interview.scenes[0].coverage, "已安排整场 · 镜头待细化")
        XCTAssertEqual(book.timing(nil, day: day).minutes, 45)
        let shot = Item(text: "补镜", detail: Details(scene: scene.id))
        book.drafts[0].items.append(shot)
        let after = BreakdownIndex(book, owner: nil)
        XCTAssertEqual(after.scenes.first?.covered.count, 0)
        XCTAssertEqual(book.days(nil)[0].items.count, 1)
        XCTAssertTrue(after.scenes[0].coverage.contains("可补入"))
        _ = try book.scheduleBreakdown(
            nil, rows: after.scenes, selectedShots: [shot.id], day: day, repeatShoot: false)
        let scheduled = BreakdownIndex(book, owner: nil)
        XCTAssertThrowsError(
            try book.scheduleBreakdown(
                nil, rows: scheduled.scenes, selectedShots: [shot.id],
                day: day, repeatShoot: false))
        _ = try book.scheduleBreakdown(
            nil, rows: scheduled.scenes, selectedShots: [shot.id], day: day, repeatShoot: true)
        let repeated = BreakdownIndex(book, owner: nil)
        XCTAssertEqual(repeated.groups.first?.shotCount, 1)
        XCTAssertEqual(repeated.groups.first?.schedules, 2)
        XCTAssertEqual(repeated.groups.first?.covered, 1)
    }

    func testT06ExpandScheduledAndPendingWholeScenePreservesWorkIdentity() throws {
        for scheduled in [true, false] {
            var book = Book(version: 2)
            var board = Draft(kind: .shots, title: "采访")
            let scene = SequenceScene(name: "整场采访", breakdown: ["预计拍摄分钟": "45"])
            board.state.scenes = [scene]
            book.drafts = [board, Draft(kind: .plan, title: "采访日")]
            let day = scheduled ? book.drafts[1].id : nil
            let id = try book.schedule(nil, shots: [], scene: scene.id, to: day)
            let original = try XCTUnwrap(book.blocks(nil, day: day).first?.rows.first)
            let shots = ["采访者", "受访者"].map { Item(text: $0, detail: Details(scene: scene.id)) }
            book.drafts[0].items = shots
            let unchanged = book
            XCTAssertThrowsError(try book.expandScene(nil, block: id, shots: [UUID()]))
            XCTAssertEqual(unchanged, book)
            try book.expandScene(nil, block: id, shots: shots.map(\.id))
            let block = try XCTUnwrap(book.blocks(nil, day: day).first)
            XCTAssertEqual(block.id, id)
            XCTAssertEqual(block.rows.first?.id, original.id)
            XCTAssertEqual(block.rows.map(\.source), shots.map(\.id))
            XCTAssertEqual(block.minutes, 45)
            XCTAssertTrue(block.rows.allSatisfy { $0.info.minutes == nil })
            let after = BreakdownIndex(book, owner: nil)
            XCTAssertEqual(after.scenes[0].covered.count, scheduled ? 2 : 0)
            XCTAssertEqual(after.groups[0].timing.minutes, 45)
            XCTAssertThrowsError(try book.expandScene(nil, block: id, shots: shots.map(\.id)))
            try book.editStrips(nil, ids: [id]) { _, rows in
                for i in rows.indices { rows[i].info.status = "取消" }
            }
            let cancelled = BreakdownIndex(book, owner: nil)
            XCTAssertEqual(cancelled.groups[0].timing.minutes, 0)
            XCTAssertTrue(cancelled.scenes[0].covered.isEmpty)
        }
    }

    @MainActor func testT06SelectionUsesStablePendingExecutionAndAtomicHistory() throws {
        let studio = Studio(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        studio.book = Batch2Fixture.make()
        let before = studio.book
        let owner = before.scopeID
        let days = before.days(owner)
        let index = BreakdownIndex(before, owner: owner)
        let shot = index.scenes[2].shots.last!
        let pending = try XCTUnwrap(before.production(owner).pending.first)
        XCTAssertTrue(
            studio.perform { book in
                _ = try book.scheduleBreakdown(
                    owner, rows: index.scenes, selectedShots: [shot.id],
                    day: days[0].id, repeatShoot: false)
            })
        XCTAssertEqual(studio.book.days(owner)[0].items.last?.id, pending.id)
        XCTAssertEqual(studio.book.timing(owner, day: days[0].id).minutes, 135)
        XCTAssertEqual(BreakdownIndex(studio.book, owner: owner).scenes.flatMap(\.covered).count, 8)
        XCTAssertEqual(studio.history.count, 1)
        studio.undo()
        XCTAssertEqual(studio.book, before)
    }

    @MainActor func testT11ProductionPDFsAndProtectedDestination() throws {
        let studio = Studio(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        studio.book = Batch2Fixture.make()
        let owner = studio.book.scopeID
        let dir = try fixtures.appendingPathComponent("Batch2PDF").create()
        for view in ProductionView.allCases {
            let data = try ProductionReport.pdf(studio, owner: owner, view: view)
            let file = dir.appendingPathComponent(view.rawValue + ".pdf")
            try ProductionReport.save(data, at: file, studio: studio)
            let pdf = try XCTUnwrap(PDFDocument(url: file))
            XCTAssertEqual(pdf.pageCount, 1)
            let page = try XCTUnwrap(pdf.page(at: 0))
            let body = (pdf.string ?? "").filter { !$0.isWhitespace }
            XCTAssertEqual(page.bounds(for: .mediaBox).width, 595, accuracy: 1)
            XCTAssertEqual(page.bounds(for: .mediaBox).height, 842, accuracy: 1)
            XCTAssertTrue(body.contains(view.rawValue))
            XCTAssertTrue(body.contains("数字人下班以后"))
            XCTAssertTrue(body.contains("运营工位"))
            if view != .sets { XCTAssertTrue(body.contains("03-02")) }
            if view == .strips {
                XCTAssertTrue(body.contains("DAY02"))
                XCTAssertTrue(body.contains("待排区"))
            }
            let preview = page.thumbnail(of: CGSize(width: 920, height: 1300), for: .mediaBox)
            let image = try XCTUnwrap(preview.tiffRepresentation)
            let png = try XCTUnwrap(NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent(view.rawValue + "-检查.png"))
        }
        let protected = dir.appendingPathComponent("protected.pdf")
        try Data("original".utf8).write(to: protected)
        studio.checkOutput = { _ in throw Problem("原片目录") }
        XCTAssertThrowsError(try ProductionReport.save(Data("replaced".utf8), at: protected, studio: studio))
        XCTAssertEqual(try Data(contentsOf: protected), Data("original".utf8))
        try FileManager.default.removeItem(at: protected)
    }

    @MainActor func testT11ProductionPrivacyPaginationAndActiveFilters() throws {
        let studio = Studio(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        studio.book = Batch2Fixture.make()
        let owner = studio.book.scopeID
        let day = try XCTUnwrap(studio.book.drafts.firstIndex { $0.kind == .plan })
        let board = try XCTUnwrap(studio.book.drafts.firstIndex { $0.kind == .shots })
        studio.book.drafts[day].items[0].note = "PRIVATE_NOTE"
        studio.book.drafts[day].phone = "PRIVATE_TELEPHONE"
        studio.book.drafts[board].state.scenes[1].breakdown?["备注"] = "PRIVATE_COMMENT"
        let id = try studio.book.addWork(
            owner, title: "PRIVATE_WORK", minutes: 10, to: studio.book.drafts[day].id)
        try studio.book.editStrips(owner, ids: [id]) { _, rows in rows[0].info.internalOnly = true }
        for view in ProductionView.allCases {
            let pdf = try XCTUnwrap(PDFDocument(data: ProductionReport.pdf(studio, owner: owner, view: view)))
            XCTAssertFalse((pdf.string ?? "").contains("PRIVATE"))
        }
        var p = studio.book.production(owner)
        p.breakdownFilter = BreakdownFilter(period: "夜")
        studio.book.setProduction(p)
        let pdf = try XCTUnwrap(PDFDocument(data: ProductionReport.pdf(studio, owner: owner, view: .scenes)))
        let text = (pdf.string ?? "").filter { !$0.isWhitespace }
        XCTAssertTrue(text.contains("核对当日订单"))
        XCTAssertFalse(text.contains("最后一车发货"))
        p.breakdownFilter = nil
        studio.book.setProduction(p)
        studio.book.drafts[board].state.scenes[0].info = String(repeating: "现场拍摄长摘要", count: 112) + "完整结束"
        for i in 1...50 {
            let key = Resource(kind: "剧情场景", name: "新增景 \(i)")
            try studio.book.putBreakdownResource(key, owner: owner)
            studio.book.drafts[board].state.scenes.append(SequenceScene(name: "补充场 \(i)", setID: key.id))
            _ = try studio.book.addWork(owner, title: "补充事项 \(i)", minutes: 1, to: studio.book.drafts[day].id)
        }
        for view in ProductionView.allCases {
            let doc = try XCTUnwrap(PDFDocument(data: ProductionReport.pdf(studio, owner: owner, view: view)))
            XCTAssertGreaterThan(doc.pageCount, 1)
            for i in 0..<doc.pageCount {
                let page = try XCTUnwrap(doc.page(at: i))
                XCTAssertTrue((page.string ?? "").contains(view == .sets ? "关联场号" : "场号"))
            }
            let all = (doc.string ?? "").filter { !$0.isWhitespace }
            if view == .scenes { XCTAssertTrue(all.contains("完整结束")) }
            if view == .strips { XCTAssertTrue((doc.page(at: 1)?.string ?? "").contains("DAY 01")) }
        }
    }

    @MainActor func testT10MatchingProductionWidthsAndAppearances() throws {
        let dir = try fixtures.appendingPathComponent("BreakdownChecks").create()
        let root = try fixtures.appendingPathComponent("BreakdownTrial").create()
        let studio = Studio(root: root)
        let library = Library(root)
        studio.book = Batch2Fixture.make()
        studio.showInspector = true
        for (width, height) in [(980, 600), (1210, 780), (1500, 890)] {
            for dark in [false, true] {
                for mode in ["顺场表", "剧本场景", "实际拍摄地"] {
                    var p = studio.book.production(studio.book.scopeID)
                    p.view = mode == "顺场表" ? .scenes : .sets
                    let index = BreakdownIndex(studio.book, owner: p.owner)
                    p.breakdownFilter = BreakdownFilter(
                        byLocation: mode == "实际拍摄地",
                        sceneFocus: index.scenes[2].id)
                    studio.book.setProduction(p)
                    let file = "\(width)-\(dark ? "dark" : "light")-\(mode).png"
                    try captureWorkspace(
                        Root(studio: studio, library: library), studio: studio,
                        to: dir.appendingPathComponent(file),
                        size: CGSize(width: width, height: height), dark: dark)
                }
            }
        }
    }
}
