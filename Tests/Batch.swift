import PDFKit
import XCTest

@testable import F102

final class Batch: XCTestCase {
    func sandbox() throws -> URL {
        try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
    }
    @MainActor func testT01Migration() throws {
        let root = try sandbox()
        let file = root.appendingPathComponent("drafts.json")
        let image = try root.appendingPathComponent("Images").create().appendingPathComponent("a.jpg")
        try Data("legacy".utf8).write(to: image)
        let shot = Item(text: "场", image: "a.jpg", diagrams: ["d.jpg"], alternatives: ["b.jpg"])
        var book = Book()
        book.add(Draft(kind: .text, project: "甲 ", items: [Item(image: "c.jpg")]))
        book.add(Draft(kind: .shots, project: "甲", items: [shot]))
        book.add(Draft(kind: .plan, project: "甲", date: "日期待定", items: [Item(source: shot.id)]))
        book.add(Draft(kind: .call, meeting: "清晨"))
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as? [String: Any])
        json["futureField"] = "opaque"
        let raw = try JSONSerialization.data(withJSONObject: json)
        try raw.write(to: file)
        var archive = Archive()
        XCTAssertThrowsError(try archive.read(file) { throw Problem("模拟写入中断") })
        XCTAssertEqual(try Data(contentsOf: file), raw)
        let s = Studio(root: root)
        XCTAssertFalse(s.locked)
        XCTAssertEqual(s.book.drafts.map(\.id), book.drafts.map(\.id))
        XCTAssertEqual(s.book.drafts.flatMap(\.items), book.drafts.flatMap(\.items))
        XCTAssertNil(s.book.drafts[0].owner)
        XCTAssertEqual(s.book.prefs.projects.count, 2)
        XCTAssertEqual(s.book.prefs.legacy, ["d.jpg"])
        XCTAssertEqual(s.book.selected, book.selected)
        s.book.drafts[0].address = "深圳"
        XCTAssertTrue(s.save())
        XCTAssertTrue(try String(contentsOf: file).contains("opaque"))
        XCTAssertEqual(Studio(root: root).book.drafts, s.book.drafts)
        let backups = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 2)
        let restore = try XCTUnwrap(backups.first)
        XCTAssertEqual(
            try Data(contentsOf: restore.appendingPathComponent("Images/a.jpg")), Data("legacy".utf8))
        try Data(contentsOf: restore.appendingPathComponent("drafts.json")).write(to: file, options: .atomic)
        XCTAssertEqual(try Data(contentsOf: file), raw)
        json["version"] = 999
        let future = try JSONSerialization.data(withJSONObject: json)
        try future.write(to: file)
        let locked = Studio(root: root)
        XCTAssertTrue(locked.locked)
        locked.add(.text)
        locked.save()
        XCTAssertEqual(try Data(contentsOf: file), future)
    }
}
extension Batch {
    @MainActor func testT02Scope() throws {
        let s = Studio(root: try sandbox())
        let p = Project(name: "甲")
        let q = Project(name: "乙")
        for group in [p, q] {
            s.book.updateProject(group)
            s.book.create(.shots, owner: group.id, title: "同名", items: [Item(text: "旧镜头")])
        }
        let draft = s.book.drafts[0]
        s.book.drafts[0].state.emoji = "🌅"
        s.book.drafts[0].state.pinned = true
        s.book.drafts[0].state.tint = "橙"
        s.book.create(.plan, owner: q.id, items: [Item(time: "09:10", source: draft.items[0].id)])
        s.book.navigate(.board, scope: p.id.uuidString)
        XCTAssertEqual(s.book.visible.count, 1)
        XCTAssertNotEqual(s.book.selected, draft.id)
        s.book.navigate(.board, scope: q.id.uuidString)
        XCTAssertEqual(s.book.selected, draft.id)
        XCTAssertTrue(s.save())
        let other = Studio(root: s.root)
        XCTAssertEqual(other.book.visible.first?.state.emoji, "🌅")
        XCTAssertEqual(other.book.visible.first?.state.tint, "橙")
        XCTAssertEqual(other.book.visible.first?.state.pinned, true)
        other.checkpoint()
        other.book.delete(draft)
        XCTAssertNil(other.book.drafts[0].items[0].source)
        XCTAssertTrue(other.book.drafts[0].items[0].text.contains("旧镜头"))
        other.undo()
        XCTAssertEqual(other.book.drafts[0].items[0].source, draft.items[0].id)
    }
}
extension Batch {
    @MainActor func testT03OriginAndMood() throws {
        let s = Studio(root: try sandbox())
        var d = Draft(kind: .text, items: Templates.blocks("采访提纲"))
        d.items[0].text = "🎥 屏幕上的数字人持续播报。运营人员皱眉看向数据，改掉一句文案，靠回椅背。"
        let origin = try XCTUnwrap(
            d.origin([d.items[0].id], range: (d.items[0].text as NSString).range(of: "数字人持续播报")))
        XCTAssertEqual(origin.quote, "数字人持续播报")
        XCTAssertNil(d.origin([UUID()], range: NSRange(location: 0, length: 1)))
        let r = Look(image: "cool.png", group: "色彩")
        d.state.references = [r]
        d.place(r)
        d.place(r)
        d.state.mood.elements[0].x = 123
        d.items[0].text = "新原文"
        s.book.add(d)
        let shot = Item(text: origin.quote, detail: Details(origin: origin))
        s.book.add(Draft(kind: .shots, items: [shot]))
        s.jump(d.id, origin.blocks.first)
        XCTAssertEqual(s.book.drafts[1].state.focus, origin.blocks.first)
        XCTAssertTrue(s.save())
        var b = Studio(root: s.root).book
        XCTAssertEqual(b.children(d.items[0].id).first?.1.info.origin?.quote, "数字人持续播报")
        XCTAssertEqual(b.drafts[1].state.mood, d.state.mood)
        b.removeLook(r)
        XCTAssertEqual(b.drafts[1].state.mood.elements.count, 2)
        XCTAssertTrue(b.prefs.legacy.isEmpty)
    }
}
extension Batch {
    @MainActor func testT04Board() throws {
        XCTAssertEqual(Set(ShotScale.heights).count, 8)
        let s = Studio(root: try sandbox())
        let scene = SequenceScene(name: "深圳办公室", number: "03")
        var d = Draft(
            kind: .shots,
            items: ["环境", "屏幕", "皱眉", "手", "靠回椅背"].map { Item(text: $0, detail: Details(scene: scene.id)) })
        d.state.scenes.append(scene)
        let id = d.items[2].id
        d.bulk([id], Vocabulary.interview)
        XCTAssertEqual(d.number(d.items[2]), "03-03")
        XCTAssertEqual(d.items[2].parameters, Vocabulary.interview)
        XCTAssertEqual(d.items[2].duplicate(true).text, "")
        XCTAssertNotEqual(d.items[2].duplicate(false).id, id)
        d.state.layout = Vocabulary.layouts[2]
        s.book.add(d)
        s.checkpoint()
        s.book.drafts[0].bulk([id, d.items[3].id], ["运镜": "推、横摇", "焦段": "77 mm"], mode: "追加")
        XCTAssertEqual(s.book.shots[2].motion, "推、横摇")
        s.undo()
        XCTAssertEqual(s.book.shots[2].motion, "固定")
        XCTAssertEqual(s.book.drafts[0].state.layout.name, "摄影")
        _ = s.book.arrange([d.items[2]], owner: nil, day: nil, camera: "A 机")
        s.book.drafts[1].items.swapAt(0, 2)
        XCTAssertTrue(s.book.event(s.book.drafts[0].items[0]).contains("03-01"))
        XCTAssertEqual(s.book.drafts[0].items[0].source, id)
    }
}
extension Batch {
    @MainActor func testT05Versions() throws {
        let s = Studio(root: try sandbox())
        var day = Draft(
            kind: .plan, title: "DAY 01", date: "日期待定",
            items: [Item(text: "集合", time: "08:00"), Item(text: "03-05", note: "内部", time: "09:30")])
        day.generate(s.book.noticeBase(day))
        day.editableNotice.fields["联系人"] = "合成甲"
        day.editableNotice.fields["停车"] = "东门"
        day.editableNotice.fields["各岗位与个人到场时间"] = "灯光 08:30"
        day.editableNotice.confirmed = true
        let v1 = day.editableNotice
        day.items[1].time = "10:00"
        let next = s.book.noticeBase(day)
        XCTAssertEqual(v1.changes(next).count, 1)
        let diff = try XCTUnwrap(v1.changes(next).first)
        day.editableNotice.resolve(diff, next, accept: true)
        XCTAssertEqual(day.editableNotice, v1)
        day.fork(v1)
        day.editableNotice.content.lines[1].time = "09:45"
        XCTAssertEqual(day.editableNotice.changes(next).first?.conflict, true)
        day.editableNotice.resolve(diff, next, accept: true)
        XCTAssertEqual(day.editableNotice.changes(next).count, 0)
        XCTAssertEqual(day.editableNotice.fields, v1.fields)
        XCTAssertEqual(day.state.notices.first, v1)
        for n in day.state.notices {
            let data = try Paper(n.printable(), s, .call).data()
            let text = try XCTUnwrap(PDFDocument(data: data)?.string)
            XCTAssertTrue(text.contains(n.version == 1 ? "09:30" : "10:00"))
            XCTAssertFalse(text.contains("内部"))
            try data.write(to: fixtures.appendingPathComponent("通告V\(n.version).pdf"))
        }
        XCTAssertNil(Item(time: "未定").interval)
        day.items[0].time = "09:50–10:15"
        XCTAssertTrue(s.book.issues(day).contains { $0.1.contains("重叠") })
    }
}
extension Batch {
    @MainActor func testT06Plot() throws {
        let s = Studio(root: try sandbox())
        var day = Draft(kind: .plan, items: [Item(text: "03-03"), Item(text: "03-05"), Item(text: "03-04")])
        var a = Setup(name: "Setup A")
        for (i, t) in ["人物", "桌", "椅", "窗", "相机", "相机", "聚光灯", "黑旗", "走位"].enumerated() {
            var e = Element.make(t, at: CGPoint(x: (i % 3) * 220 - 420, y: (i / 3) * 160 - 200))
            if i == 5 {
                e.label = "B 机"
                e.rotation = 90
            }
            a.drawing.elements.append(e)
        }
        a.drawing.zoom = 0.5
        let who = a.drawing.elements[0]
        a.drawing.translate([who.id], by: CGSize(width: 50, height: 10))
        XCTAssertEqual(a.drawing.elements[0].x, who.x + 100)
        day.store(a, row: day.items[0].id, independent: false)
        day.items[1].info.setup = a.id
        var b = a
        b.name = "Setup B"
        b.drawing.elements[4].rotation = 21
        day.store(b, row: day.items[2].id, independent: true)
        XCTAssertEqual(day.attached(a.id).count, 2)
        XCTAssertEqual(day.state.setups[0], a)
        day.store(a, row: day.items[0].id, independent: false)
        XCTAssertEqual(day.state.setups[0].history.count, 1)
        s.book.add(day)
        XCTAssertTrue(s.save())
        XCTAssertEqual(Studio(root: s.root).book.drafts.first, day)
        let paper = Paper(Draft(kind: .text, title: "机位灯光图 · Setup A　03-03、03-05"), s, .diagram)
        paper.drawing = a.drawing
        let bytes = try paper.png()
        XCTAssertEqual(NSBitmapImageRep(data: bytes)?.pixelsWide, 3508)
        try bytes.write(to: fixtures.appendingPathComponent("Setup A.png"))
        let pdf = try paper.data()
        XCTAssertTrue(PDFDocument(data: pdf)?.string?.contains("03-05") == true)
        try pdf.write(to: fixtures.appendingPathComponent("Setup A.pdf"))
    }
}
extension Batch {
    @MainActor func testT07KeyAndProtocol() throws {
        XCTAssertTrue(LocalSettings.isolated)
        XCTAssertNotEqual(Vault.identity, "studio.markshawn.F102.api")
        let root = try sandbox()
        let url = root.appendingPathComponent("API key.txt")
        let token = "sk-" + UUID().uuidString
        try token.write(to: url, atomically: true, encoding: .utf8)
        try Vault.importFile(url, account: Vault.pending)
        try Vault.importFile(url, account: Vault.pending)
        XCTAssertThrowsError(try Vault.put("different", Vault.pending, replace: false))
        try Vault.clear(Vault.pending)
        XCTAssertThrowsError(try Vault.get(Vault.pending))
        XCTAssertThrowsError(try Vault.candidate(token + " " + token))
        let synthetic = "sk-" + (0..<6).map { _ in UUID().uuidString }.joined()
        for encoding: String.Encoding in [.utf8, .utf16, .utf16BigEndian, .utf16LittleEndian] {
            let data = try XCTUnwrap(synthetic.data(using: encoding))
            XCTAssertTrue(try Vault.candidate(Vault.decode(data)) == synthetic)
        }
        XCTAssertThrowsError(try Vault.candidate(token + "..."))
        XCTAssertTrue(try Vault.candidate("密钥＝" + token + ".abc_+~==") == token + ".abc_+~==")
        XCTAssertThrowsError(try Vault.candidate("sk-sp-" + UUID().uuidString))
        XCTAssertThrowsError(try Service().endpoint())
        XCTAssertThrowsError(try Service(region: "东京").endpoint())
        XCTAssertEqual(
            try Service(region: "北京", workspace: "ws-abc").endpoint().host,
            "ws-abc.cn-beijing.maas.aliyuncs.com")
        XCTAssertThrowsError(try Suggestions.resultRequest("https://unrelated.invalid/test.png"))
        var p = RequestPlan(.planning, "检查")
        p.allowed = [UUID()]
        XCTAssertThrowsError(try p.parse(Data(), status: 403))
        XCTAssertThrowsError(try p.parse(Data("{}".utf8), status: 200))
        XCTAssertThrowsError(
            try p.parse(AI().response([["text": "违规", "id": UUID().uuidString]]), status: 200))
    }
    @MainActor func testT07BatchRetries() async throws {
        let s = Studio(root: try sandbox())
        let a = Project(name: "甲", fields: ["画幅": "16:9"])
        let b = Project(name: "乙", fields: ["主题": "私密"])
        s.book.prefs.projects = [a, b]
        let first = Item(text: "皱眉", image: "旧图", size: "中近景", motion: "推")
        let second = Item(text: "靠回椅背")
        s.book.create(.shots, owner: a.id, items: [first, second])
        let image = NSImage(size: CGSize(width: 96, height: 80))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        image.unlockFocus()
        let png = try XCTUnwrap(
            NSBitmapImageRep(data: image.tiffRepresentation!)?.representation(using: .png, properties: [:]))
        let file = s.root.appendingPathComponent("模拟参考.png")
        try png.write(to: file)
        var p = RequestPlan.drawing(s.book.drafts[0], [first, second], s, detailed: false)
        XCTAssertFalse(p.context.values.contains("私密"))
        var ref = ReferenceInput(file: file, use: "光影", checked: true)
        ref.data = try ref.derived()
        p.images = [ref]
        let state = Suggestions()
        let service = Service(region: "北京", workspace: "ws-test")
        var count = 0
        let transport: Suggestions.Transport = { req in
            if req.httpMethod == "GET" {
                XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
                return (png, 200)
            }
            count += 1
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
            XCTAssertEqual((body["image"] as? [String])?.count, 1)
            if count == 1 {
                XCTAssertTrue((body["prompt"] as? String)?.contains("中近景") == true)
                return (
                    try JSONSerialization.data(withJSONObject: [
                        "data": [["b64_json": png.base64EncodedString()]]
                    ]), 200
                )
            }
            if count == 2 { return (Data(), 429) }
            return (
                try JSONSerialization.data(withJSONObject: [
                    "data": [["url": "https://dashscope-result-sz.oss-cn-shenzhen.aliyuncs.com/example.png"]]
                ]), 200
            )
        }
        await state.run(p, service: service, token: "test", transport: transport)
        XCTAssertEqual(state.checked.count, 1)
        await state.run(p, service: service, token: "test", transport: transport)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(state.checked.count, 2)
        let old = s.book
        s.book.navigate(.board, scope: b.id.uuidString)
        XCTAssertThrowsError(try s.adoptPictures(p, state.checked))
        s.book = old
        s.book.removeShot(first.id)
        XCTAssertThrowsError(try s.adoptPictures(p, state.checked))
        s.book = old
        try s.adoptPictures(p, state.checked)
        XCTAssertEqual(s.book.shots[0].alternatives, ["旧图"])
        XCTAssertFalse(s.book.shots[1].image.isEmpty)
        s.undo()
        XCTAssertEqual(s.book.shots[0].image, "旧图")
    }
}
extension Batch {
    @MainActor func testBackgroundLoadAndConcurrentWriter() async throws {
        let root = try sandbox()
        let app = Studio(root: root, background: true)
        for _ in 0..<200 where app.loading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(app.locked)
        app.add(.text)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertFalse(app.dirty)
        let second = Studio(root: root)
        second.book.drafts[0].title = "独立编辑"
        XCTAssertTrue(second.save())
        app.book.drafts[0].title = "未提交编辑"
        XCTAssertFalse(app.save())
        XCTAssertTrue(app.dirty)
        XCTAssertEqual(app.book.drafts.first?.title, "未提交编辑")
        XCTAssertEqual(Studio(root: root).book.drafts.first?.title, "独立编辑")
    }
    @MainActor func testNoticeInsertDeleteReorderAndIgnore() throws {
        let book = Book()
        var day = Draft(kind: .plan, items: ["乙", "甲", "丙"].map { Item(text: $0) })
        day.generate(book.noticeBase(day))
        day.items.removeLast()
        day.items.reverse()
        day.items.insert(Item(text: "新增"), at: 1)
        let changed = book.noticeBase(day)
        XCTAssertEqual(Set(day.editableNotice.changes(changed).map(\.key)), ["新增", "删除", "顺序"])
        for diff in day.editableNotice.changes(changed) {
            day.editableNotice.resolve(diff, changed, accept: true)
        }
        XCTAssertEqual(day.editableNotice.content, changed)
        XCTAssertTrue(day.editableNotice.changes(changed).isEmpty)
        day.items[0].time = "11:00"
        let next = book.noticeBase(day)
        day.editableNotice.resolve(try XCTUnwrap(day.editableNotice.changes(next).first), next, accept: false)
        XCTAssertEqual(day.editableNotice.ignored.count, 1)
        XCTAssertTrue(day.editableNotice.changes(next).isEmpty)
        XCTAssertEqual(day.editableNotice.content.lines[0].time, "")
    }
}
extension Batch {
    @MainActor func testT07RejectTruncationAndStaleEdits() throws {
        let p = RequestPlan(.writing, "主题")
        func reply(_ body: String, _ reason: String = "stop", refusal: String = "") throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": reason, "message": ["content": body, "refusal": refusal]]]
            ])
        }
        XCTAssertThrowsError(try p.parse(reply("未完成", "length"), status: 200))
        XCTAssertThrowsError(try p.parse(reply("回答", refusal: "拒绝"), status: 200))
        XCTAssertThrowsError(try p.parse(reply("   "), status: 200))
        XCTAssertEqual(try p.parse(reply("核对原文"), status: 200).first?.text, "核对原文")
        let s = Studio(root: try sandbox())
        s.book.create(.shots, owner: nil, items: [Item(text: "原镜头")])
        let plan = RequestPlan.drawing(s.book.drafts[0], s.book.shots, s, detailed: true)
        s.book.drafts[0].items[0].text = "已修改"
        XCTAssertThrowsError(try plan.validate(s.book))
        let media = RequestPlan(.notes, "电话 13800000000\n地址 深圳\n素材 /Users/crew/file.mov")
        XCTAssertFalse(media.inputs.joined().contains("13800000000"))
        XCTAssertFalse(media.inputs.joined().contains("crew"))
    }
    @MainActor func testProjectScopedMoveAndRemoval() throws {
        let s = Studio(root: try sandbox())
        let p = Project(name: "甲")
        let q = Project(name: "乙")
        s.book.prefs.projects = [p, q]
        s.book.create(.shots, owner: p.id, items: [Item(text: "镜头")])
        let original = s.book.drafts[0]
        _ = s.book.arrange(original.items, owner: p.id, day: nil, camera: "A 机")
        s.book.relocate(original, to: q.id, copy: true)
        XCTAssertNotEqual(s.book.drafts[0].items[0].id, original.items[0].id)
        XCTAssertEqual(s.book.uses(original.items[0].id).count, 1)
        s.book.updateProject(q, dissolve: true)
        XCTAssertNil(s.book.drafts[0].owner)
        XCTAssertEqual(s.book.group(.shots, p.id).count, 1)
    }
}

extension Batch {
    @MainActor func testT01LaunchWaitsForUserBeforeUpgrade() async throws {
        let root = try sandbox()
        let path = root.appendingPathComponent("drafts.json")
        let original = try JSONEncoder().encode(Book(drafts: [Draft(kind: .text, title: "合成旧稿")]))
        try original.write(to: path)
        let s = Studio(root: root, background: true)
        for _ in 0..<200 where s.loading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(s.needsUpgrade && s.locked && !s.dirty)
        XCTAssertTrue(s.save())
        XCTAssertEqual(try Data(contentsOf: path), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Backups").path))
        s.loadInBackground(allowUpgrade: true)
        for _ in 0..<200 where s.loading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(s.needsUpgrade || s.locked || s.dirty)
        XCTAssertEqual(s.book.version, 1)
        XCTAssertEqual(s.book.drafts.first?.title, "合成旧稿")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Backups").path))
    }
    @MainActor func testT05DayCopyUsesIndependentNoticeAndSetupIDs() throws {
        var book = Book()
        let project = Project(name: "复制目的地")
        book.updateProject(project)
        let shots = Draft(kind: .shots, title: "短片", items: [Item(text: "甲"), Item(text: "乙")])
        book.add(shots)
        var day = Draft(
            kind: .plan, title: "DAY", items: shots.items.map { Item(time: "09:30", source: $0.id) })
        let setup = Setup(name: "A")
        day.store(setup, row: day.items[0].id, independent: false)
        day.generate(book.noticeBase(day))
        day.editableNotice.confirmed = true
        let first = day.editableNotice
        day.fork(first)
        day.items[0].time = "09:40"
        let next = book.noticeBase(day)
        day.editableNotice.resolve(try XCTUnwrap(day.editableNotice.changes(next).first), next, accept: false)
        book.add(day)
        book.relocate(day, to: project.id, copy: true)
        var other = book.drafts[0]
        XCTAssertNotEqual(other.items[0].id, day.items[0].id)
        XCTAssertEqual(other.attached(try XCTUnwrap(other.state.setups.first?.id)).count, 1)
        XCTAssertNotEqual(other.items[0].info.setup, setup.id)
        XCTAssertNotEqual(other.state.noticeID, day.state.noticeID)
        // The copy is explicitly named "DAY 副本". Only the title has changed.
        let titleChange = other.editableNotice.changes(book.noticeBase(other))
        XCTAssertEqual(titleChange.map(\.key), ["标题"])
        other.editableNotice.resolve(try XCTUnwrap(titleChange.first), book.noticeBase(other), accept: true)
        XCTAssertTrue(other.editableNotice.changes(book.noticeBase(other)).isEmpty)
        XCTAssertEqual(other.editableNotice.ignored, ["时间" + other.items[0].id.uuidString])
        XCTAssertEqual(other.state.notices[0].printable().schedule, first.printable().schedule)
        other.items[1].time = "11:00"
        XCTAssertEqual(other.editableNotice.changes(book.noticeBase(other)).map(\.key), ["时间"])
        XCTAssertEqual(book.drafts[1], day)
        book.delete(shots)
        XCTAssertTrue(book.drafts[1].items[1].text.contains("02"))
        XCTAssertNil(book.drafts[1].items[1].source)
    }
    @MainActor func testT03MoveKeepsArtworkLocalAndSourceQuote() throws {
        var b = Book()
        let p = Project(name: "甲")
        let q = Project(name: "乙")
        b.prefs.projects = [p, q]
        var d = Draft(kind: .text, items: [Item(text: "曾经的段落")])
        d.state.owner = p.id
        let look = Look(image: "合成.png")
        d.state.references = [look]
        d.place(look)
        let source = try XCTUnwrap(d.origin([d.items[0].id], range: nil))
        var board = Draft(kind: .shots, items: [Item(text: "反应镜头", detail: Details(origin: source))])
        board.state.owner = p.id
        b.add(d)
        b.add(board)
        b.relocate(d, to: p.id, copy: false)
        XCTAssertEqual(b.drafts[1], d)
        b.relocate(d, to: q.id, copy: true)
        let copy = b.drafts[0]
        XCTAssertNotEqual(copy.state.references.first?.id, look.id)
        XCTAssertEqual(copy.state.references.first?.id, copy.state.mood.elements.first?.reference)
        XCTAssertEqual(b.children(d.items[0].id).count, 1)
        b.relocate(d, to: q.id, copy: false)
        XCTAssertEqual(b.drafts[0].state.mood, d.state.mood)
        XCTAssertTrue(b.looks(p.id).isEmpty)
        XCTAssertTrue(b.children(d.items[0].id).isEmpty)
        XCTAssertEqual(b.shots.first?.info.origin?.quote, "曾经的段落")
    }
}
