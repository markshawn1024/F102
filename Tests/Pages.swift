import PDFKit
import XCTest

@testable import F102

let originalFixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("artifacts/Samples")
let fixtures: URL = {
    let root =
        ProcessInfo.processInfo.environment["F102_SAMPLES"].map { URL(fileURLWithPath: $0) }
        ?? Paths.base.appendingPathComponent("Samples")
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: root.appendingPathComponent("B").path) {
        try! FileManager.default.copyItem(
            at: originalFixtures.appendingPathComponent("B"), to: root.appendingPathComponent("B"))
    }
    return root
}()
final class Pages: XCTestCase {
    @MainActor func testBrokenFileAndRetry() throws {
        let s = Studio(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try Data("bad".utf8).write(to: s.storage)
        s.load()
        XCTAssertTrue(s.locked)
        s.save()
        XCTAssertEqual(try String(contentsOf: s.storage), "bad")
        try FileManager.default.removeItem(at: s.storage)
        s.load()
        try FileManager.default.createDirectory(at: s.storage, withIntermediateDirectories: true)
        s.add(.text)
        XCTAssertFalse(s.save())
        XCTAssertTrue(s.dirty)
        try FileManager.default.removeItem(at: s.storage)
        XCTAssertTrue(s.save())
    }
    @MainActor func testSnapshotsAndPDFs() throws {
        let fm = FileManager.default
        let s = Studio(root: fm.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        func photo(_ width: Int, _ height: Int) throws -> String {
            let source = s.root.appendingPathComponent("示例.png")
            let img = NSImage(size: NSSize(width: width, height: height))
            img.lockFocus()
            NSColor.systemTeal.setFill()
            NSRect(origin: .zero, size: img.size).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: 10, y: 10, width: 42, height: 42)).fill()
            ("现场  ·  \(width) × \(height)" as NSString).draw(
                at: NSPoint(x: 30, y: 110),
                withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white])
            img.unlockFocus()
            let bytes = try XCTUnwrap(
                NSBitmapImageRep(data: img.tiffRepresentation!)?.representation(using: .png, properties: [:]))
            try bytes.write(to: source)
            let name = try s.copyImage(source)
            try fm.moveItem(at: source, to: s.root.appendingPathComponent(UUID().uuidString))
            return name
        }
        let h = try photo(640, 280)
        let v = try photo(260, 460)
        XCTAssertNotEqual(h, v)
        let text = String(repeating: "记录一段关于数字人直播的采访。镜头跟随运营走过直播间，等候片场指令。\n", count: 95) + "全文结束"
        let script = Draft(
            kind: .text, title: "幕后采访", project: "数字人带货",
            items: [Item(image: h), Item(text: text), Item(image: v)])
        let shots = Draft(
            kind: .shots, title: "运营的一天",
            items: [
                Item(text: "数字人播报", image: h, size: "全景", motion: "固定", diagrams: [v]),
                Item(text: "运营皱眉", image: v, diagrams: [v]), Item(text: "手动改词"),
            ])
        var plan = Draft(
            kind: .plan, title: "直播间", date: "2026-12-23",
            items: [1, 2, 0].map { Item(time: "09:40", place: "机房", source: shots.items[$0].id) })
        s.book.add(script)
        s.book.add(shots)
        s.book.add(plan)
        s.book.snapshot(plan)
        s.book.drafts[0].notes = "停车请走东门"
        plan.items[0].time = "10:30"
        s.book.drafts[1] = plan
        s.book.snapshot(plan)
        XCTAssertTrue(s.save())
        var b = Studio(root: s.root).book
        XCTAssertEqual(b.shots.map(\.text), ["数字人播报", "运营皱眉", "手动改词"])
        XCTAssertEqual(b.drafts[2].items.map(\.source), [1, 2, 0].map { shots.items[$0].id })
        XCTAssertTrue(b.drafts[1].schedule.hasPrefix("09:40"))
        XCTAssertEqual(b.drafts[1].notes, "停车请走东门")
        XCTAssertTrue(b.drafts[0].schedule.hasPrefix("10:30"))
        b.drafts[3].items.swapAt(1, 2)
        XCTAssertTrue(b.event(plan.items[0]).contains("运营皱眉"))
        b.drafts[3].items[0].diagrams = []
        XCTAssertEqual(b.shots[2].diagrams, [v])
        b.removeShot(shots.items[1].id)
        XCTAssertNil(b.drafts[2].items[0].source)
        XCTAssertTrue(b.drafts[2].items[0].text.contains("皱眉"))
        var board = shots
        board.items += (1...20).map {
            Item(text: "采访补镜 \($0)", image: $0 % 2 == 1 ? v : h, size: "中景", motion: "跟随")
        }
        board.items.append(Item(text: text))
        plan.items += Array(repeating: Item(text: "场景转换", time: "12:00", place: "棚内"), count: 58)
        let dir = fixtures.appendingPathComponent("A")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (layout, d) in [
            (Layout.writing, script), (.diagram, Draft(kind: .text, title: "机位与灯光", items: [Item(image: v)])),
            (.sheet, board), (.cards, board), (.day, plan), (.call, b.drafts[1]),
        ] {
            let data = try Paper(d, s, layout).data()
            try data.write(to: dir.appendingPathComponent(layout.rawValue + ".pdf"), options: .atomic)
            let pdf = try XCTUnwrap(PDFDocument(data: data))
            let body = (pdf.string ?? "").filter { !$0.isWhitespace }
            XCTAssertTrue(body.contains(d.label.filter { !$0.isWhitespace }), d.label)
            if [.writing, .cards, .sheet].contains(layout) { XCTAssertTrue(body.contains("全文结束")) }
            for i in 0..<pdf.pageCount {
                let p = try XCTUnwrap(pdf.page(at: i))
                XCTAssertEqual(p.bounds(for: .mediaBox).width, 595, accuracy: 1)
                if [.sheet, .cards, .day].contains(layout) {
                    XCTAssertTrue(p.string?.contains(layout == .day ? "时段" : "镜号") == true)
                }
            }
        }
    }
}
