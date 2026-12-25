import AppKit
import PDFKit
import XCTest

@testable import F102

final class StoryboardAcceptance: XCTestCase {
    func testCheckRequestLimits() throws {
        var connection = RequestPlan(.writing, "连通测试")
        connection.testing = true
        for p in [
            connection, RequestPlan(.coverage, "核对分镜"), RequestPlan(.writing, "普通写作"),
            RequestPlan(.drawing, "图"),
        ] {
            let check = p.testing || p.purpose == .coverage
            let request = try p.request(Service(region: "北京"), token: "test", index: 0)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            XCTAssertEqual(request.timeoutInterval, check || p.purpose == .drawing ? 180 : 60)
            XCTAssertEqual(body["enable_thinking"] as? Bool, check ? false : nil)
        }
        let model = Service(region: "北京", text: "qwen-custom")
        let req = try connection.request(model, token: "test", index: 0)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
        XCTAssertNil(body["enable_thinking"])
    }

    @MainActor func testTimeoutDoesNotRetryOrApply() async throws {
        let state = Suggestions()
        var attempts = 0
        let plan = RequestPlan(.coverage, "01")
        await state.run(plan, service: Service(region: "北京"), token: "test") { _ in
            attempts += 1
            throw URLError(.timedOut)
        }
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(state.failures.count, 1)
        XCTAssertTrue(state.failures[0]?.contains("可能已处理") == true)
        XCTAssertTrue(state.checked.isEmpty)
        try state.adopt { _ in XCTFail("不能采用超时结果") }
    }

    @MainActor func testCoverageSkipsPlaceholdersAndKeepsParameters() throws {
        var a = Item(text: "进场", image: "private.jpg", size: "中近景/中全景", motion: "横移", note: "不外发")
        a["焦段"] = "35mm"
        a["成片时长"] = "5 秒"
        let board = Draft(kind: .shots, items: [a, Item(text: "   ")])
        let result = RequestPlan.coverage(board, board.items, Book())
        XCTAssertEqual(result.targets, [a])
        XCTAssertTrue(result.images.isEmpty)
        XCTAssertTrue(result.inputs[0].contains("中近景或中全景"))
        XCTAssertTrue(result.inputs[0].contains("5 秒"))
        XCTAssertTrue(result.inputs[0].contains("35mm"))
        XCTAssertFalse(result.inputs[0].contains("不外发"))
        XCTAssertFalse(result.inputs[0].contains("private"))
        let blank = RequestPlan.coverage(board, [board.items[1]], Book())
        XCTAssertThrowsError(try blank.request(Service(region: "北京"), token: "test", index: 0))
    }

    func testCoverageAllowsNoMissingShots() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "choices": [["finish_reason": "stop", "message": ["content": #"{"items":[]}"#]]]
        ])
        XCTAssertTrue(try RequestPlan(.coverage, "01").parse(data, status: 200).isEmpty)
        XCTAssertThrowsError(try RequestPlan(.shots, "01").parse(data, status: 200))
    }

    private struct Row: Decodable {
        let number, file, scale, seconds, subject, notes, expectation, sound, angle, move, rig, lens: String
    }

    // A private fixture can be supplied outside the repository's build inputs. Never send its contents.
    @MainActor func testLocalBoardRoundTripAndPrint() throws {
        XCTAssertTrue(LocalSettings.isolated)
        let folder = try fixtures.appendingPathComponent("StoryboardQA").create()
        let home = try folder.appendingPathComponent("Case").create()
        let studio = Studio(root: home)
        var board = Draft(kind: .shots, title: "分镜")
        var duration = 0
        var expected = 0
        var images = 0
        var title = "分镜往返测试"
        var aspect = "16:9"
        if let path = ProcessInfo.processInfo.environment["F102_STORYBOARD_CASE"] {
            let source = URL(fileURLWithPath: path, isDirectory: true)
            let input = try Data(contentsOf: source.appendingPathComponent("rows.json"))
            let rows = try JSONDecoder().decode([Row].self, from: input)
            let meta = try XCTUnwrap(
                try JSONSerialization.jsonObject(
                    with: Data(contentsOf: source.appendingPathComponent("meta.json"))) as? [String: Any])
            title = try XCTUnwrap(meta["title"] as? String)
            aspect = try XCTUnwrap(meta["aspect"] as? String)
            XCTAssertEqual(rows.count, meta["rows"] as? Int)
            XCTAssertEqual(Set(rows.map(\.number)).count, rows.count)
            for r in rows {
                var item = Item(text: r.subject, size: r.scale, motion: r.move, note: r.notes)
                item.info.number = r.number
                if !r.expectation.isEmpty {
                    item.note = [r.notes, "场景预期　" + r.expectation].filter { !$0.isEmpty }.joined(
                        separator: "\n")
                }
                if !r.file.isEmpty {
                    guard r.file.wholeMatch(of: /ref-[0-9]+\.jpg/) != nil else { throw Problem("无效的本地参考图路径") }
                    let url = source.appendingPathComponent(r.file)
                    guard
                        url.resolvingSymlinksInPath().deletingLastPathComponent().path
                            == source.resolvingSymlinksInPath().path
                    else { throw Problem("参考图不在案例目录") }
                    let img = try studio.copyImage(url)
                    item.image = img
                    item.info.credits[img] = "原分镜参考"
                    XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: studio.url(img)))
                    images += 1
                }
                for (key, value) in [("角度", r.angle), ("声音", r.sound), ("方式", r.rig), ("焦段", r.lens)]
                where !value.isEmpty {
                    item[key] = value
                }
                if !r.seconds.isEmpty {
                    let sec = try XCTUnwrap(Int(r.seconds))
                    item["成片时长"] = "\(sec) 秒"
                    duration += sec
                }
                board.items.append(item)
            }
            expected = try XCTUnwrap(meta["effective"] as? Int)
            XCTAssertEqual(images, meta["images"] as? Int)
            XCTAssertEqual(duration, meta["duration"] as? Int)
            print("LOCAL CASE VERIFIED rows=\(rows.count) images=\(images) duration=\(duration)")
        } else {
            board.items = [Item(text: "开头"), Item(text: "收尾"), Item()]
            expected = 2
        }
        board.project = title
        board.title = title + " · 分镜"
        var info = ["画幅": aspect]
        if duration > 0 { info["目标时长"] = "\(duration) 秒" }
        let project = Project(name: title, fields: info)
        board.state.owner = project.id
        board.state.layout = SheetLayout(
            name: "原分镜", columns: ["镜号", "画面", "描述", "景别", "成片时长", "备注", "声音", "角度", "运镜", "方式", "焦段"],
            widths: ["描述": 236, "备注": 204, "成片时长": 90])
        studio.book.updateProject(project)
        studio.book.add(board)
        XCTAssertTrue(studio.save())
        let opened = Studio(root: home)
        let draft = try XCTUnwrap(opened.book.drafts.first)
        XCTAssertEqual(draft, board)
        XCTAssertEqual(opened.book.shots.count, board.items.count)
        let plan = RequestPlan.coverage(draft, draft.items, opened.book)
        try plan.validate(opened.book)
        XCTAssertEqual(plan.targets.count, expected)
        XCTAssertTrue(plan.images.isEmpty)
        XCTAssertEqual(plan.inputs.count, 1)
        let req = try plan.request(Service(region: "北京"), token: "test", index: 0)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
        XCTAssertEqual((payload["response_format"] as? [String: String])?["type"], "json_object")
        let body = String(decoding: try XCTUnwrap(req.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("image_url") || body.contains("base64") || body.contains(".jpg"))
        for shot in plan.targets {
            XCTAssertTrue(plan.inputs[0].contains(draft.number(shot) + " · "))
            if !shot["成片时长"].isEmpty { XCTAssertTrue(plan.inputs[0].contains(shot["成片时长"])) }
        }
        try Data(plan.inputs[0].utf8).write(to: folder.appendingPathComponent("preview.txt"))
        for kind in [Layout.cards, .sheet] {
            let paper = Paper(draft, opened, kind)
            if kind == .sheet { paper.selectedColumns = draft.state.layout.columns }
            let data = try paper.data()
            if kind == .sheet {
                XCTAssertEqual(paper.widths.reduce(0, +), 519, accuracy: 0.01)
                XCTAssertGreaterThan(paper.widths[2], paper.widths[0])
            }
            let doc = try XCTUnwrap(PDFDocument(data: data))
            let full = try XCTUnwrap(doc.string).filter { !$0.isWhitespace }
            for shot in plan.targets {
                XCTAssertTrue(full.contains(shot.text.filter { !$0.isWhitespace }))
                for field in ["景别", "焦段", "方式", "成片时长"] where !shot[field].isEmpty {
                    XCTAssertTrue(full.contains(shot[field].filter { !$0.isWhitespace }))
                }
            }
            try data.write(to: folder.appendingPathComponent(kind.rawValue + ".pdf"))
        }
        // Only mutate a value copy. A real schedule cannot be inferred from screen time.
        var scratch = opened.book
        let ordered = Array(plan.targets.reversed())
        let dayID = scratch.arrange(ordered, owner: project.id, day: nil, camera: "")
        let day = try XCTUnwrap(scratch.drafts.first { $0.id == dayID })
        XCTAssertEqual(day.items.compactMap(\.source), ordered.map(\.id))
        XCTAssertTrue(day.items.allSatisfy { $0.time.isEmpty })
        XCTAssertEqual(scratch.shots, draft.items)
        XCTAssertEqual(Studio(root: home).book.drafts, [draft])
    }
}
