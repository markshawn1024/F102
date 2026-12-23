import AppKit
import XCTest

@testable import F102

final class AI: XCTestCase {
    let config = Service(text: "test-text", image: "test-image")
    func response(_ rows: [[String: String]]) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: ["items": rows])
        return try JSONSerialization.data(withJSONObject: [
            "status": "completed",
            "output": [
                [
                    "type": "message",
                    "content": [["type": "output_text", "text": String(decoding: json, as: UTF8.self)]],
                ]
            ],
        ])
    }
    func testOfflineAndPrivacy() throws {
        let plan = RequestPlan(
            .shots, "采访 Mark，联系人小李 13888888888，备用文件 /Users/crew/private.MP4\n示例 a@example.net")
        for secret in ["小李", "13888888888", "/Users/", "a@example.net"] {
            XCTAssertFalse(plan.inputs[0].contains(secret))
        }
        XCTAssertThrowsError(try plan.request(config, token: "", index: 0))
        XCTAssertThrowsError(try Service(base: "https://example.org/?key=invalid").endpoint())
        let request = try plan.request(config, token: "unit-test", index: 0)
        XCTAssertEqual(request.url?.path, "/v1/responses")
        XCTAssertFalse(String(decoding: request.httpBody!, as: UTF8.self).contains("unit-test"))
        let shot = try plan.parse(response([["text": "运营看向监视器", "size": "近景"]]), status: 200)[0]
        XCTAssertEqual(shot.shot.size, "近景")
        XCTAssertThrowsError(try plan.parse(Data("bad".utf8), status: 200))
        XCTAssertThrowsError(try plan.parse(response([["text": ""]]), status: 200))
        XCTAssertThrowsError(try plan.parse(Data(), status: 429))
    }
    func testCandidateValidation() throws {
        var plan = RequestPlan(.match, "候选")
        let key = UUID()
        plan.allowed = [key]
        XCTAssertThrowsError(try plan.parse(response([["id": UUID().uuidString, "text": "无来源"]]), status: 200))
        let valid = try plan.parse(response([["id": key.uuidString, "text": "文件号一致"]]), status: 200)
        XCTAssertEqual(valid.first?.reference, key)
        XCTAssertEqual(valid.first?.checked, false)
        let notes = RequestPlan(.notes, "下午补空镜")
        XCTAssertThrowsError(try notes.parse(response([["time": "37:92", "text": "空镜"]]), status: 200))
        XCTAssertEqual(try notes.parse(response([["text": "补空镜"]]), status: 200)[0].record.time, "")
    }
    @MainActor func testPartialAndAdoption() async throws {
        let plan = RequestPlan(.notes, "甲\n乙")
        let state = Suggestions()
        var attempts = 0
        await state.run(plan, service: config, token: "test") { _ in
            attempts += 1
            if attempts == 2 { throw URLError(.timedOut) }
            return (try self.response([["text": "第一行"]]), 200)
        }
        XCTAssertEqual(state.results.count, 1)
        XCTAssertNotNil(state.failures[1])
        var accepted: [String] = []
        XCTAssertTrue(accepted.isEmpty)
        await state.run(plan, service: config, token: "test") { request in
            XCTAssertTrue(String(decoding: request.httpBody!, as: UTF8.self).contains("乙"))
            attempts += 1
            return (try self.response([["text": "第二行"]]), 200)
        }
        XCTAssertEqual(attempts, 3)
        XCTAssertTrue(state.failures.isEmpty)
        state.results[1]?[0].checked = false
        for _ in 0..<2 { try state.adopt { accepted += $0.map(\.text) } }
        XCTAssertEqual(accepted, ["第一行"])
    }
    @MainActor func testRejectionAndCancel() async throws {
        let state = Suggestions()
        let work = Task {
            await state.run(RequestPlan(.narrative, "材料"), service: config, token: "test") { _ in
                try await Task.sleep(for: .seconds(1))
                return (try self.response([["text": "未采用"]]), 200)
            }
        }
        work.cancel()
        await work.value
        XCTAssertTrue(state.results.isEmpty)
        try state.adopt { _ in XCTFail() }
        XCTAssertFalse(state.adopted)
    }
    @MainActor func testImageAndHistory() throws {
        let plan = RequestPlan(.drawing, "全景")
        let request = try plan.request(config, token: "test", index: 0)
        XCTAssertEqual(request.url?.path, "/v1/images/generations")
        XCTAssertTrue(String(decoding: request.httpBody!, as: UTF8.self).contains("low"))
        let image = NSImage(size: NSSize(width: 30, height: 40))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        image.unlockFocus()
        let bytes = try XCTUnwrap(
            NSBitmapImageRep(data: image.tiffRepresentation!)?.representation(using: .png, properties: [:]))
        let response = try JSONSerialization.data(withJSONObject: [
            "data": [["b64_json": bytes.base64EncodedString()]]
        ])
        let s = Studio(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let shot = Item(text: "全景", image: "original.png")
        s.book.add(Draft(kind: .shots, items: [shot]))
        let result = try plan.parse(response, status: 200)
        XCTAssertEqual(s.book.shots[0].image, "original.png")
        try s.useImage(try XCTUnwrap(result.first?.picture), shot: shot.id)
        XCTAssertEqual(s.book.shots[0].alternatives, ["original.png"])
        XCTAssertEqual(try Data(contentsOf: s.url(s.book.shots[0].image)), bytes)
        XCTAssertThrowsError(try plan.parse(Data(#"{"data":[{"b64_json":"YWJj"}]}"#.utf8), status: 200))
    }
}
