import XCTest
@testable import F102

final class BoundaryTests: XCTestCase {
    private typealias Object = [String: Any]

    private func storage() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("drafts.json")
    }

    func testOpaqueFieldsFollowLowercaseIDsAndDissolvedResources() throws {
        for version in [1, 2] {
            let url = try storage()
            let location = Resource(kind: "地点", name: "港口")
            let project = Project(name: "夜景", resources: [location])
            var book = Book(version: version)
            book.prefs.projects = [project]
            book.create(.shots, owner: project.id, items: [Item(text: "海面")])
            let shot = book.drafts[0].items[0]
            func extend(_ raw: Object) -> Object {
                var result = raw
                if let id = raw["id"] as? String {
                    result["id"] = id.lowercased()
                    result["opaque"] = id
                    result["futureNull"] = NSNull()
                }
                for (key, value) in raw {
                    if let object = value as? Object { result[key] = extend(object) }
                    if let rows = value as? [Object] { result[key] = rows.map(extend) }
                }
                return result
            }
            let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as? Object)
            try JSONSerialization.data(withJSONObject: extend(raw)).write(to: url)
            var archive = Archive()
            var copy = try archive.read(url)
            XCTAssertEqual(archive.loadedBytes, try Data(contentsOf: url))
            copy.updateProject(project, dissolve: true)
            let data = try archive.encode(copy)
            try data.write(to: url)
            var second = Archive()
            let opened = try second.read(url, allowUpgrade: false)
            XCTAssertEqual(opened.resources(nil), [location])
            XCTAssertEqual(second.unknown["resources/" + location.id.uuidString]?["opaque"] as? String,
                           location.id.uuidString)
            XCTAssertEqual(second.unknown["items/" + shot.id.uuidString]?["opaque"] as? String, shot.id.uuidString)
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Object)
            let plan = try XCTUnwrap((root["productions"] as? [Object])?.first)
            let resource = try XCTUnwrap((plan["localResources"] as? [Object])?.first)
            XCTAssertTrue(resource["futureNull"] is NSNull)
        }
    }

    func testStagedOpaqueMutationBackupMutationAndActiveWriterStopUpgrade() throws {
        let url = try storage()
        let folder = url.deletingLastPathComponent()
        let fm = FileManager.default
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Book())) as? Object)
        legacy["opaque"] = "迁移前"
        let original = try JSONSerialization.data(withJSONObject: legacy)
        try original.write(to: url)
        var archive = Archive()
        var tampered = false
        XCTAssertThrowsError(try archive.read(url) {
            let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            let candidate = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix(".upgrade-") })
            var data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: candidate)) as? Object)
            data["opaque"] = "改变扩展字段"
            try JSONSerialization.data(withJSONObject: data).write(to: candidate)
            tampered = true
        })
        XCTAssertTrue(tampered)
        XCTAssertNil(archive.loadedBytes)
        XCTAssertEqual(try Data(contentsOf: url), original)
        let backups = folder.appendingPathComponent("Backups")
        let existing = try fm.contentsOfDirectory(atPath: backups.path)
        XCTAssertThrowsError(try archive.read(url) {
            let added = try fm.contentsOfDirectory(atPath: backups.path).filter { !existing.contains($0) }
            let backup = backups.appendingPathComponent(try XCTUnwrap(added.first))
            try Data([0]).write(to: backup.appendingPathComponent("drafts.json"))
        })
        try withLibraryLock(url) {
            XCTAssertThrowsError(try archive.read(url))
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(try archive.read(url).version, 2)
        XCTAssertEqual(archive.loadedBytes, try Data(contentsOf: url))
    }

    func testMigrationIsolatesForeignAndMissingLinksWithoutChangingLocalRowsOrHistory() throws {
        for version in [1, 2] {
            let local = Project(name: "同名")
            let other = Project(name: "同名")
            let foreign = Item(text: "不得通过错误链接读取的镜头")
            let own = Item(text: "本人镜头")
            let valid = Item(time: "08:30", source: own.id)
            let bad = Item(text: "执行说明", time: "09:00", source: foreign.id, detail: Details(snapshot: "历史摘录"))
            var day = Draft(kind: .plan, items: [valid, bad])
            day.state.owner = local.id
            let content = NoticeBase(lines: [NoticeLine(id: bad.id, time: "08:00", place: "", event: "原通告")])
            day.state.notices = [Notice(confirmed: true, base: content, content: content)]
            var book = Book(version: version)
            book.prefs.projects = [local, other]
            book.create(.shots, owner: other.id, items: [foreign])
            book.create(.shots, owner: local.id, items: [own])
            book.add(day)
            var plan = book.production(local.id)
            plan.pending = [Item(source: foreign.id), Item(source: UUID())]
            book.setProduction(plan)
            let url = try storage()
            try JSONEncoder().encode(book).write(to: url)
            var archive = Archive()
            let safe = try archive.read(url)
            let loaded = try XCTUnwrap(safe.days(local.id).first)
            XCTAssertEqual(loaded.items.first, valid)
            XCTAssertEqual(loaded.state.notices, day.state.notices)
            let released = loaded.items[1]
            XCTAssertEqual(released.id, bad.id)
            XCTAssertEqual(released.time, bad.time)
            XCTAssertNil(released.source)
            XCTAssertEqual(released.info.detachedShot, true)
            XCTAssertEqual(released.info.privateSource, true)
            XCTAssertEqual(released.text, "历史摘录 · 执行说明")
            XCTAssertFalse(safe.event(released).contains(foreign.text))
            XCTAssertTrue(safe.uses(foreign.id).isEmpty)
            XCTAssertTrue(safe.production(local.id).pending.allSatisfy {
                $0.source == nil && $0.info.privateSource == true && !$0.text.isEmpty
            })
            try archive.encode(safe).write(to: url)
            XCTAssertEqual(try archive.read(url, allowUpgrade: false), safe)
        }
    }

    func testMovingManuscriptRetainsReadableQuoteAndCannotReconnect() throws {
        let p = Project(name: "甲"), q = Project(name: "乙")
        let block = Item(text: "采访问答")
        var book = Book()
        book.prefs.projects = [p, q]
        book.create(.text, owner: p.id, items: [block])
        let manuscript = book.drafts[0]
        let origin = Origin(draft: manuscript.id, blocks: [block.id], quote: block.text)
        book.create(.shots, owner: p.id, items: [Item(detail: Details(origin: origin))])
        book.relocate(manuscript, to: q.id, copy: false)
        XCTAssertEqual(book.group(.text, q.id).first?.id, manuscript.id)
        var request = RequestPlan(.planning, "")
        request.attach(book.drafts[0], book)
        XCTAssertFalse(request.context.values.joined().contains(block.text))
        let detached = try XCTUnwrap(book.shots.first?.info.origin)
        XCTAssertEqual(detached.quote, block.text)
        XCTAssertTrue(detached.blocks.isEmpty)
        XCTAssertNotEqual(detached.draft, manuscript.id)
        book.relocate(book.drafts[0], to: p.id, copy: false)
        XCTAssertTrue(book.children(block.id).isEmpty)
    }

    @MainActor func testMovedDaysKeepLocalHistoryAndRedactPlanningAndLightingPrompts() throws {
        for copy in [false, true] {
            let p = Project(name: "甲"), q = Project(name: "乙")
            var book = Book()
            book.prefs.projects = [p, q]
            let shot = Item(text: "前稿独有内容")
            book.create(.shots, owner: p.id, items: [shot])
            var day = Draft(kind: .plan, items: [Item(source: shot.id), Item(text: "内部会议")])
            let token = Element(kind: "摄影机", reference: UUID())
            let drawing = CanvasData(elements: [token])
            let setup = Setup(name: "机位", drawing: drawing, history: [drawing])
            day.state.setups = [setup]
            day.items[0].info.setup = setup.id
            day.state.owner = p.id
            day.generate(book.noticeBase(day))
            day.editableNotice.confirmed = true
            book.add(day)
            book.relocate(day, to: q.id, copy: copy)
            let moved = try XCTUnwrap(book.days(q.id).first)
            XCTAssertEqual(book.days(p.id).count, copy ? 1 : 0)
            XCTAssertEqual(moved.editableNotice.printable().schedule, day.editableNotice.printable().schedule)
            XCTAssertTrue(moved.items.allSatisfy { $0.source == nil && $0.info.privateSource == true })
            XCTAssertTrue(moved.items[0].text.contains(shot.text))
            XCTAssertTrue(moved.restrictNoticeAI)
            let local = try XCTUnwrap(moved.state.setups.first)
            XCTAssertEqual(moved.items[0].info.setup, local.id)
            XCTAssertEqual(local.drawing.elements[0].id == token.id, !copy)
            XCTAssertEqual(local.drawing, local.history.first)
            XCTAssertNil(local.drawing.elements[0].reference)
            for action in [Purpose.planning, .lighting] {
                let plan = book.dayRequest(action, for: moved)
                let payload = plan.inputs.joined() + plan.context.values.joined()
                XCTAssertFalse(payload.contains(shot.text))
                XCTAssertFalse(payload.contains("内部会议"))
                XCTAssertTrue(plan.targets.allSatisfy { $0.text.isEmpty })
                XCTAssertEqual(plan.targets.map(\.id), moved.items.map(\.id))
            }
            let url = try storage()
            var archive = Archive()
            try archive.encode(book).write(to: url)
            XCTAssertEqual(try archive.read(url).days(q.id).first, moved)
        }
    }

    func testStripIdentityDistinguishesConsecutiveRowsFromAmbiguousCopies() throws {
        let strip = Strip()
        let a = Item(detail: Details(stripID: strip.id))
        let b = Item(detail: Details(stripID: strip.id))
        var day = Draft(kind: .plan, items: [a, b])
        day.state.strips = [strip]
        let url = try storage()
        var archive = Archive()
        let good = Book(drafts: [day], version: 2)
        try archive.encode(good).write(to: url)
        XCTAssertEqual(try archive.read(url), good)
        var split = good
        split.drafts[0].items.insert(Item(), at: 1)
        var repeated = good
        repeated.drafts.append(Draft(kind: .plan, items: [Item(detail: Details(stripID: strip.id))]))
        for bad in [split, repeated] {
            XCTAssertThrowsError(try archive.encode(bad))
            let bytes = try JSONEncoder().encode(bad)
            try bytes.write(to: url)
            XCTAssertThrowsError(try archive.read(url))
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }
}
