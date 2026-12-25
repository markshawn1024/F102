import AppKit
import XCTest

@testable import F102

final class CompareShots: XCTestCase {
    @MainActor func testPairUsesTwoModelsAndOneHistory() async throws {
        let home = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        let studio = Studio(root: home)
        let p = Project(name: "对比测试", fields: ["画幅": "16:9"])
        studio.book.updateProject(p)
        var shot = Item(text: "举起相机", size: "中近景/中全景", note: "内部备注")
        shot["声音"] = "私有说明"
        let blank = Item(text: "  ")
        XCTAssertFalse(blank.hasDescription)
        studio.book.create(.shots, owner: p.id, items: [shot, blank])
        let plan = RequestPlan.comparison(studio.book.drafts[0], shot, studio)
        XCTAssertTrue(plan.images.isEmpty)
        let service = Service(region: "北京")
        let state = Suggestions()
        let preview = NSImage(size: NSSize(width: 160, height: 90))
        preview.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(origin: .zero, size: preview.size).fill()
        preview.unlockFocus()
        let png = try XCTUnwrap(
            NSBitmapImageRep(data: preview.tiffRepresentation!)?.representation(using: .png, properties: [:]))
        var calls = [String]()
        let transport: Suggestions.Transport = { req in
            if req.httpMethod == "GET" {
                XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
                XCTAssertEqual(req.url?.host, "dashscope-result-bj.oss-cn-beijing.aliyuncs.com")
                return (png, 200)
            }
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
            let model = try XCTUnwrap(body["model"] as? String)
            calls.append(model)
            XCTAssertEqual(
                req.url?.absoluteString,
                "https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation")
            let input = try XCTUnwrap(body["input"] as? [String: Any])
            let messages = try XCTUnwrap(input["messages"] as? [[String: Any]])
            let parts = try XCTUnwrap(messages.first?["content"] as? [[String: String]])
            XCTAssertEqual(parts.count, 1)
            let prompt = try XCTUnwrap(parts.first?["text"])
            let params = try XCTUnwrap(body["parameters"] as? [String: Any])
            XCTAssertEqual(params["response_format"] as? String, "b64_json")
            XCTAssertTrue(prompt.contains("中近景或中全景"))
            XCTAssertFalse(prompt.contains("私有说明") || prompt.contains("内部备注"))
            XCTAssertNil(body["image"])
            XCTAssertEqual(params["n"] as? Int, 1)
            XCTAssertEqual(params["size"] as? String, model == service.image ? "1280*720" : "1920*1080")
            XCTAssertTrue(prompt.contains(model == service.image ? "黑白" : "电影感"))
            if calls.count == 2 { return (Data(), 429) }
            return (
                try self.nativeResponse(
                    model == service.image
                        ? "data:image/png;base64," + png.base64EncodedString()
                        : "https://dashscope-result-bj.oss-cn-beijing.aliyuncs.com/test.png"),
                200
            )
        }
        await state.run(plan, service: service, token: "test", transport: transport)
        XCTAssertEqual(calls, [service.image, service.detailed])
        XCTAssertEqual(state.checked.count, 1)
        XCTAssertEqual(state.failures.count, 1)
        XCTAssertEqual(studio.book.shots.first, shot)
        await state.run(plan, service: service, token: "test", transport: transport)
        XCTAssertEqual(calls, [service.image, service.detailed, service.detailed])
        try studio.adoptPictures(plan, state.checked)
        XCTAssertTrue(studio.save())
        let copy = Studio(root: home)
        var result = try XCTUnwrap(copy.book.shots.first)
        XCTAssertEqual(result.versions.count, 2)
        XCTAssertEqual(result.imageStatus, "AI 精绘")
        XCTAssertTrue(result.info.credits[result.image]?.contains(service.detailed) == true)
        let previous = try XCTUnwrap(result.alternatives.first)
        XCTAssertTrue(result.info.credits[previous]?.contains(service.image) == true)
        for file in result.versions { XCTAssertEqual(try Data(contentsOf: copy.url(file)), png) }
        result.chooseImage(previous)
        XCTAssertEqual(result.imageStatus, "AI 线稿")
        result.chooseImage("")
        XCTAssertTrue(result.image.isEmpty)
        XCTAssertEqual(result.versions.count, 2)
        XCTAssertEqual(copy.book.shots.last, blank)
        XCTAssertThrowsError(try studio.adoptPictures(plan, state.checked))
    }
    @MainActor func testPairRejectsMismatchedPromptsAndImagesAreOptIn() throws {
        let home = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        let studio = Studio(root: home)
        let shot = Item(text: "远山", image: "example.png")
        studio.book.create(.shots, owner: nil, items: [shot])
        var plan = RequestPlan.comparison(studio.book.drafts[0], shot, studio)
        XCTAssertEqual(plan.images.count, 1)
        XCTAssertNil(plan.images.first?.index)
        for n in 0...1 {
            let req = try plan.request(Service(region: "北京"), token: "test", index: n)
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
            XCTAssertNil(obj["image"])
            XCTAssertFalse(String(decoding: req.httpBody!, as: UTF8.self).contains("data:image"))
        }
        plan.inputs[1] = "其他"
        XCTAssertThrowsError(try plan.request(Service(region: "北京"), token: "test", index: 0))
    }

    func nativeResponse(_ value: String, reason: String = "stop") throws -> Data {
        let message: [String: Any] = ["role": "assistant", "content": [["image": value]]]
        let choice: [String: Any] = ["finish_reason": reason, "message": message]
        return try JSONSerialization.data(withJSONObject: ["output": ["choices": [choice]]])
    }
    @MainActor func testNativeRefAndInvalidResults() async throws {
        var plan = RequestPlan(.drawing, "单镜")
        plan.images = [
            ReferenceInput(
                file: URL(fileURLWithPath: "/unused"), use: "色彩", checked: true, data: Data([1, 2, 3]))
        ]
        let service = Service(region: "北京")
        let req = try plan.request(service, token: "test", index: 0)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
        let input = try XCTUnwrap(body["input"] as? [String: Any])
        let messages = try XCTUnwrap(input["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(messages.first?["content"] as? [[String: String]])
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0]["image"], "data:image/jpeg;base64,AQID")
        XCTAssertTrue(parts[1]["text"]?.contains("仅参考色彩") == true)
        for response in try [
            nativeResponse("https://untrusted.invalid/test.png"), nativeResponse("data:image/png;base64,AQID"),
            nativeResponse("x", reason: "length"),
        ] {
            let state = Suggestions()
            var attempts = 0
            await state.run(plan, service: service, token: "test") { _ in
                attempts += 1
                return (response, 200)
            }
            XCTAssertEqual(attempts, 1)
            XCTAssertEqual(state.failures.count, 1)
            XCTAssertTrue(state.checked.isEmpty)
        }
    }
}
