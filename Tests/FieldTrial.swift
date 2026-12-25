import PDFKit
import XCTest

@testable import F102

final class FieldTrial: XCTestCase {
    @MainActor func testT08T10Documentary() throws {
        let root = try fixtures.appendingPathComponent("Trial").create()
        let output = try fixtures.appendingPathComponent("Documentary").create()
        let studio = Studio(root: root)
        func image(_ name: String, _ color: NSColor, _ portrait: Bool = false) throws -> String {
            let size = portrait ? CGSize(width: 300, height: 540) : CGSize(width: 640, height: 360)
            let pic = NSImage(size: size)
            pic.lockFocus()
            color.setFill()
            NSRect(origin: .zero, size: size).fill()
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSRect(x: 20, y: 60, width: size.width * 0.45, height: size.height * 0.48).fill()
            NSColor.black.withAlphaComponent(0.45).setFill()
            NSRect(x: 0, y: 0, width: size.width, height: 55).fill()
            (name as NSString).draw(
                at: CGPoint(x: 15, y: 15),
                withAttributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.white])
            pic.unlockFocus()
            let bytes = try XCTUnwrap(
                NSBitmapImageRep(data: pic.tiffRepresentation!)?.representation(using: .png, properties: [:]))
            let url = root.appendingPathComponent(name + ".png")
            try bytes.write(to: url)
            return try studio.copyImage(url)
        }
        let cold = try image("冷色办公室", .systemIndigo)
        let warm = try image("暖色桌灯", .systemOrange, true)
        let photo = try image("普通资料图", .systemGray)
        var p = Project(
            name: "跨境电商数字人带货人物纪录片",
            fields: [
                "类型": "纪录片", "画幅": "16:9", "团队与分工": "甲摄影、乙录音", "相机器材": "A7M5、一盏主灯", "可用焦段": "24–70 mm、40 mm",
            ])
        p.resources = [
            Resource(kind: "成员", name: "摄影甲"), Resource(kind: "成员", name: "录音乙"),
            Resource(kind: "人物", name: "运营人员"), Resource(kind: "地点", name: "深圳办公室"),
            Resource(kind: "设备", name: "A7M5"),
        ]
        let line = "屏幕上的数字人持续播报。运营人员皱眉看向数据，改掉一句文案，靠回椅背。"
        var script = Draft(
            kind: .text, title: "运营的一天", project: p.name,
            items: [Item(text: line), Item(text: "外观调研", image: photo)])
        script.state.owner = p.id
        script.state.references = [
            Look(image: cold, purpose: "色彩", caption: "冷色办公室", group: "内景"),
            Look(image: warm, purpose: "光影", caption: "暖色桌灯", group: "内景"),
        ]
        for look in script.state.references { script.place(look) }
        script.state.mood.elements[0].x = -145
        script.state.mood.elements.append(Element(kind: "备注", label: "冷暖对比", x: 42, y: 109))
        p.references = script.state.references.map(\.id)
        studio.book.updateProject(p)
        studio.book.add(script)
        XCTAssertFalse(studio.book.prefs.legacy.contains(photo))
        let origin = try XCTUnwrap(
            script.origin([script.items[0].id], range: NSRange(line.startIndex..., in: line)))
        try studio.writeResult(
            "修改候选", draft: script, origin: origin, range: NSRange(line.startIndex..., in: line), mode: "替换选区")
        XCTAssertEqual(studio.book.drafts.first?.kind, .text)
        studio.undo()
        XCTAssertEqual(studio.book.drafts.first, script)
        let scene = SequenceScene(name: "深圳办公室", number: "03", place: "深圳办公室", interior: "内景", period: "夜")
        var board = Draft(kind: .shots, title: "数字人采访", project: p.name)
        board.state.owner = p.id
        board.state.scenes = [scene]
        board.items = ["办公室环境", "数字人屏幕", "运营人员皱眉", "修改文案的手", "靠回椅背"].map {
            Item(text: $0, detail: Details(origin: origin, scene: scene.id))
        }
        board.items[0].image = cold
        board.items[3].image = warm
        board.bulk([board.items[2].id], Vocabulary.interview)
        board.items[2].motion = "推"
        board.items[2]["速度"] = "慢速"
        studio.book.add(board)
        let shots = board.items
        let dayID = studio.book.arrange(
            [2, 4, 3, 1, 0].map { shots[$0] }, owner: p.id, day: nil, camera: "A 机")
        var day = try XCTUnwrap(studio.book.drafts.first { $0.id == dayID })
        day.title = "DAY 01 · 深圳办公室"
        day.date = "2026-12-24"
        day.items.insert(contentsOf: ["摄制组集合", "布光", "被摄者到场"].map { Item(text: $0) }, at: 0)
        for (i, t) in ["08:00", "08:30", "09:00", "09:10", "09:30", "10:30", "11:00", "11:30"].enumerated() {
            day.items[i].time = t
            day.items[i].place = "深圳办公室"
        }
        var setup = Setup(name: "Setup A")
        for (i, t) in ["人物", "桌", "椅", "窗", "相机", "相机", "柔光灯", "黑旗", "走位"].enumerated() {
            var e = Element.make(t, at: CGPoint(x: (i % 3) * 180 - 200, y: (i / 3) * 145 - 140))
            if i == 4 { e.rotation = -122 }
            if i == 5 {
                e.rotation = -150
                e.label = "B 机"
            }
            if i == 6 { e.rotation = -90 }
            setup.drawing.elements.append(e)
        }
        day.store(setup, row: day.items[3].id, independent: false)
        day.items[4].info.setup = setup.id
        var independent = setup
        independent.id = UUID()
        independent.name = "Setup B"
        independent.drawing.elements[4].rotation = 40
        day.store(independent, row: day.items[5].id, independent: false)
        day.items[3].info.status = "待补拍"
        day.items[5].info.status = "已完成"
        day.generate(studio.book.noticeBase(day))
        day.editableNotice.fields["联系人"] = "模拟制片甲"
        day.editableNotice.fields["停车"] = "东门停车场"
        day.editableNotice.fields["各岗位与个人到场时间"] = "布光 08:30 · 被摄者 09:00"
        day.editableNotice.confirmed = true
        let v1 = day.editableNotice
        day.items[4].time = "10:00"
        let next = studio.book.noticeBase(day)
        XCTAssertEqual(v1.changes(next).count, 1)
        day.fork(v1)
        day.editableNotice.resolve(try XCTUnwrap(v1.changes(next).first), next, accept: true)
        XCTAssertEqual(day.editableNotice.content.lines.count, 8)
        XCTAssertTrue(day.editableNotice.changes(next).isEmpty)
        day.state.secondary = false
        studio.book.drafts[0] = day
        _ = studio.book.arrange([shots[2]], owner: p.id, day: nil, camera: "B 机")
        studio.book.drafts[0].store(setup, row: studio.book.drafts[0].items[0].id, independent: true)
        studio.book.drafts[0].state.setups[0].drawing.elements[0].x = 818
        XCTAssertEqual(studio.book.drafts[1].state.setups.first, setup)
        studio.book.open(script)
        XCTAssertTrue(studio.save())
        let opened = Studio(root: root)
        XCTAssertEqual(opened.book.drafts, studio.book.drafts)
        XCTAssertEqual(opened.book.uses(shots[2].id).count, 2)
        XCTAssertEqual(opened.book.shots, shots)
        XCTAssertEqual(opened.book.chosen(board, shots[2]).count, 2)
        for layout in Layout.allCases {
            var document: Draft
            switch layout {
            case .day: document = day
            case .sheet, .cards: document = board
            case .writing: document = script
            case .diagram: document = Draft(kind: .text, title: "深圳办公室 · Setup A · 03-03、03-05")
            case .call: document = day.editableNotice.printable()
            }
            let paper = Paper(document, opened, layout)
            if layout == .diagram {
                paper.drawing = setup.drawing
                try paper.png().write(to: output.appendingPathComponent("Setup A.png"))
            }
            let pdf = try paper.data()
            let doc = try XCTUnwrap(PDFDocument(data: pdf))
            let body = (doc.string ?? "").filter { !$0.isWhitespace }
            XCTAssertEqual(try XCTUnwrap(doc.page(at: 0)).bounds(for: .mediaBox).height, 842, accuracy: 1)
            if layout == .day {
                XCTAssertTrue(body.contains("必拍") && body.contains("SetupA"))
                XCTAssertLessThan(
                    try XCTUnwrap(body.range(of: "03-05")?.lowerBound),
                    try XCTUnwrap(body.range(of: "03-04")?.lowerBound))
            }
            if layout == .sheet || layout == .cards {
                XCTAssertTrue(body.contains("03-03"))
                XCTAssertTrue(body.contains("靠回椅背"))
            }
            if layout == .call {
                XCTAssertTrue(body.contains("10:00"))
                XCTAssertFalse(body.contains("09:30"))
            }
            try pdf.write(
                to: output.appendingPathComponent(layout == .call ? "通告 V2.pdf" : layout.rawValue + ".pdf"))
        }
        let firstPDF = try Paper(v1.printable(), opened, .call).data()
        XCTAssertTrue(PDFDocument(data: firstPDF)?.string?.contains("09:30") == true)
        try firstPDF.write(to: output.appendingPathComponent("通告 V1.pdf"))
        var long = board
        long.items[2].note = String(repeating: "这里是狭窄备注列。", count: 180) + "最后一行"
        let narrow = Paper(long, opened, .sheet)
        narrow.selectedColumns = Vocabulary.layouts[1].columns
        let data = try narrow.data()
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(doc.pageCount, 1)
        XCTAssertTrue((doc.string ?? "").filter { !$0.isWhitespace }.contains("最后一行"))
        try data.write(to: output.appendingPathComponent("窄列与长备注.pdf"))
    }
}
