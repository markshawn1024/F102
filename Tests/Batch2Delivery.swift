import PDFKit
import SwiftUI
import XCTest

@testable import F102

final class Batch2Delivery: XCTestCase {
    @MainActor private func demo(_ name: String) throws -> Studio {
        let root = try fixtures.appendingPathComponent(name).create()
        let studio = Studio(root: root)
        var b = Batch2Fixture.make()
        let index = try XCTUnwrap(b.drafts.firstIndex { $0.kind == .shots })
        let writing = try XCTUnwrap(b.drafts.firstIndex { $0.kind == .text })
        for i in b.drafts[index].items.indices {
            let shot = b.drafts[index].items[i]
            let file = "frame-" + b.drafts[index].number(shot) + ".png"
            let size = NSSize(width: 640, height: 360)
            let image = NSImage(size: size)
            image.lockFocus()
            let warm = i == 0 || i == 5
            let night = i >= 6
            let sky =
                night
                ? NSColor(red: 0.08, green: 0.14, blue: 0.26, alpha: 1)
                : (warm
                    ? NSColor(red: 0.98, green: 0.79, blue: 0.5, alpha: 1)
                    : NSColor(red: 0.54, green: 0.77, blue: 0.79, alpha: 1))
            let ink = NSColor(red: 0.09, green: 0.20, blue: 0.26, alpha: 1)
            func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: NSColor) {
                c.setFill()
                NSRect(x: x, y: y, width: w, height: h).fill()
            }
            box(0, 0, 640, 360, sky)
            let glow = NSColor(red: 0.98, green: 0.85, blue: 0.58, alpha: 1)
            let pale = NSColor(white: 1, alpha: 0.60)
            if warm {
                for n in 0..<6 {
                    let height = 110 + ((n * 59 + i * 22) % 150)
                    box(n * 112 - 24, 84, 100, height, ink.withAlphaComponent(0.3))
                    for j in 0..<4 { box(n * 112 - 9, 112 + j * 24, 69, 9, pale) }
                }
                box(0, 0, 640, 100, ink)
                if i == 5 {
                    box(180, 70, 260, 125, glow)
                    box(445, 70, 93, 85, pale)
                } else {
                    for j in 0..<5 {
                        box(75 + j * 113, 50, 38, 90, ink)
                        ink.setFill()
                        NSBezierPath(ovalIn: NSRect(x: 74 + j * 113, y: 135, width: 40, height: 40)).fill()
                    }
                }
            } else {
                for n in 0...3 { box(22 + 156 * n, 102, 135, 230, ink.withAlphaComponent(0.3)) }
                box(0, 0, 640, 102, ink)
                let x = 160 + (i % 3) * 45
                box(x - 9, 103, 275, 183, ink)
                box(x, 113, 257, 163, night ? glow : pale)
                for n in 0..<6 { box(x + 18 + n * 39, 132, 22, 16 + (n * 19 + i * 14) % 111, sky) }
                if i != 7 {
                    ink.setFill()
                    NSBezierPath(ovalIn: NSRect(x: 53 + i * 9, y: 140, width: 92, height: 109)).fill()
                    NSBezierPath(ovalIn: NSRect(x: 20 + i * 9, y: -30, width: 166, height: 188)).fill()
                }
            }
            ((b.drafts[index].number(shot) + "   /   " + shot.size) as NSString).draw(
                at: CGPoint(x: 24, y: 18),
                withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .medium),
                    .foregroundColor: NSColor.white,
                ])
            image.unlockFocus()
            let png = try XCTUnwrap(
                NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(
                    using: .png, properties: [:]))
            try png.write(to: studio.newImageURL(file))
            b.drafts[index].items[i].image = file
            if [0, 2, 7].contains(i) {
                let look = Look(image: file, purpose: "色彩", caption: shot.text, group: "日夜变化")
                b.drafts[writing].state.references.append(look)
                b.drafts[writing].place(look)
            }
        }
        b.drafts[writing].state.mood.pan.y = 60
        Batch2Fixture.notices(&b)
        studio.book = b
        XCTAssertTrue(studio.save())
        XCTAssertEqual(Studio(root: root).book, b)
        return studio
    }

    @MainActor func testTrialAndAllOutputs() throws {
        let studio = try demo("Batch2Trial")
        let b = studio.book
        let owner = b.scopeID
        let out = try fixtures.appendingPathComponent("Batch2Print").create()
        let day = b.days(owner)[0]
        let original = try XCTUnwrap(day.currentNotice)
        let board = try XCTUnwrap(b.boards(owner).first)
        let script = try XCTUnwrap(b.group(.text, owner).first)
        let setup = try XCTUnwrap(day.state.setups.first)
        var evidence: [String] = []
        func check(_ bytes: Data, _ name: String, _ tokens: [String]) throws {
            let doc = try XCTUnwrap(PDFDocument(data: bytes))
            let body = try XCTUnwrap(doc.string).components(separatedBy: .whitespacesAndNewlines).joined()
            for token in tokens { XCTAssertTrue(body.contains(token), "\(name) missing \(token)") }
            XCTAssertGreaterThan(doc.pageCount, 0)
            for page in 0..<doc.pageCount {
                let rect = try XCTUnwrap(doc.page(at: page)).bounds(for: .mediaBox)
                XCTAssertEqual(rect.width, 595.28, accuracy: 1.0)
                XCTAssertEqual(rect.height, 841.89, accuracy: 1.0)
            }
            evidence.append("\(name)　\(doc.pageCount) 页　" + tokens.joined(separator: "、"))
            try bytes.write(to: out.appendingPathComponent(name + ".pdf"))
        }
        for layout in Layout.allCases {
            let source: Draft
            switch layout {
            case .writing: source = script
            case .sheet, .cards: source = board
            case .day: source = day
            case .call: source = original.printable()
            case .diagram: source = Draft(kind: .text, title: "Setup A · 运营工位")
            }
            let paper = Paper(source, studio, layout)
            if layout == .diagram {
                paper.drawing = setup.drawing
                let png = try paper.png()
                XCTAssertNotNil(NSImage(data: png))
                try png.write(to: out.appendingPathComponent("Setup A.png"))
            }
            try check(
                paper.data(), layout.rawValue,
                layout == .diagram ? ["运营工位"] : layout == .writing ? ["小林", "播报"] : ["03-02", "查看直播数据"])
        }
        for view in ProductionView.allCases {
            try check(
                ProductionReport.pdf(studio, owner: owner, view: view), view.rawValue,
                [view.rawValue, "运营工位", "直播间"])
        }
        let d = b.days(owner)
        let blocks = b.blocks(owner, day: d[0].id)
        let before = b.blocks(owner, day: d[1].id)[2]
        try studio.book.moveStrips(owner, ids: [blocks[2].id], to: d[1].id, before: before.id)
        let history = try XCTUnwrap(studio.book.days(owner).first?.currentNotice)
        XCTAssertEqual(history, original)
        try check(
            Paper(history.printable(), studio, .call).data(), "换日后重导-V1", ["2027-01-12", "03-02", "直播数据"])
        try evidence.joined(separator: "\n").write(
            to: out.appendingPathComponent("PDFKit.txt"), atomically: true, encoding: .utf8)
    }

    @MainActor func testProductionWindows() async throws {
        let studio = try demo("Batch2Render")
        let b = studio.book
        let owner = b.scopeID
        let lib = try await demoLibrary()
        let dir = try fixtures.appendingPathComponent("Batch2Windows").create()
        let board = try XCTUnwrap(b.boards(owner).first)
        let script = try XCTUnwrap(b.group(.text, owner).first)
        let days = b.days(owner)
        for width in [980, 1210, 1500] {
            for dark in [false, true] {
                let size = CGSize(width: width, height: width == 980 ? 600 : width == 1210 ? 780 : 890)
                func render<V: View>(_ view: V, _ label: String) async throws {
                    let file = "\(width)-" + (dark ? "dark-" : "light-") + label + ".png"
                    try await captureLoadedWorkspace(
                        view, studio: studio, to: dir.appendingPathComponent(file), size: size, dark: dark)
                }
                func main(_ name: String) async throws {
                    try await render(Root(studio: studio, library: lib), name)
                }
                for view in ProductionView.allCases {
                    studio.book = b
                    var p = b.production(owner)
                    p.view = view
                    if view == .scenes {
                        var f = BreakdownFilter()
                        f.sceneFocus = board.state.scenes[2].id
                        p.breakdownFilter = f
                    }
                    studio.book.setProduction(p)
                    try await main(view.rawValue)
                }
                studio.book = b
                studio.book.open(board)
                try await main("分镜表")
                studio.book.open(days[0])
                try await main("拍摄计划")
                guard width == 1210 else { continue }
                studio.book.open(board)
                studio.book.drafts[studio.book.current!].state.secondary = true
                try await main("故事板")
                studio.book.open(script)
                try await main("创作稿")
                studio.book.drafts[studio.book.current!].state.secondary = true
                try await main("Moodboard")
                let first = b.blocks(owner, day: days[0].id)[2]
                try studio.book.moveStrips(
                    owner, ids: [first.id], to: days[1].id, before: b.blocks(owner, day: days[1].id)[2].id)
                studio.book.open(days[1])
                studio.book.drafts[studio.book.current!].state.secondary = true
                try await main("通告单")
                let day = studio.book.days(owner)[1]
                let notice = day.editableNotice
                try await render(
                    NoticeComparison(
                        draft: studio.binding(day), original: notice, latest: studio.book.noticeBase(day),
                        candidate: notice), "通告差异")
                try await render(
                    SetupEditor(
                        draft: .constant(days[0]), row: days[0].items[2], setup: days[0].state.setups[0],
                        done: {}), "Setup")
                try await render(ServiceSettings(), "设置")
                studio.book.navigate(.media)
                try await main("素材")
            }
        }
    }
}
