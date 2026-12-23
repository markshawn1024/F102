import AVKit
import CoreImage
import XCTest

@testable import F102

final class Regression: XCTestCase {
    @MainActor func testNativePlaybackAndOutBoundary() async throws {
        let lib = try await demoLibrary()
        let c = lib.catalog.ordered[0]
        let file = try XCTUnwrap(lib.files[c.media])
        let controller = Deck()
        defer { controller.leave() }
        let playerView = AVPlayerView()
        playerView.player = controller.player
        controller.open(file, choice: c)
        await controller.loadJob?.value
        XCTAssertEqual(controller.pts.count, 201)
        guard controller.pts.count == 201 else { return }
        XCTAssertEqual(controller.player.currentItem?.forwardPlaybackEndTime, c.end.cm)
        await controller.player.seek(to: controller.pts[25], toleranceBefore: .zero, toleranceAfter: .zero)
        controller.mark(false)
        await controller.player.seek(to: controller.pts[124], toleranceBefore: .zero, toleranceAfter: .zero)
        controller.mark(true)
        XCTAssertEqual(controller.start, c.start.cm)
        XCTAssertEqual(controller.end, c.end.cm)
        XCTAssertEqual(controller.tick(), CMTime(value: 124, timescale: 25))
        let url = try XCTUnwrap((controller.player.currentItem?.asset as? AVURLAsset)?.url)
        XCTAssertEqual(url.path, file.path)
    }
    func testCubeRender() throws {
        let cube = try Cube("LUT_3D_SIZE 2\n" + String(repeating: "1 0 0\n", count: 8))
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        var data = [UInt8](repeating: 0, count: 4)
        CIContext().render(
            cube.apply(black), toBitmap: &data, rowBytes: 4, bounds: black.extent, format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        XCTAssertEqual(data, [255, 0, 0, 255])
    }
    @MainActor func testMatchPrivacyAndUndo() async throws {
        let db = try await demoLibrary()
        var m = db.members[0]
        m.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let plan = RequestPlan.matching(Shoot(text: "采访"), [m])
        XCTAssertTrue(plan.inputs[0].contains(m.id.uuidString))
        XCTAssertFalse(plan.inputs[0].contains(m.path))
        let old = db.members[1]
        db.choose([old.id])
        db.batch("好", "机房")
        db.status(old.id, .lost)
        db.undoBatch()
        XCTAssertEqual(db.selected?.status, .lost)
        XCTAssertEqual(db.selected?.scene, old.scene)
    }
}

extension Regression {
    @MainActor func testPhotoIndexAndRawError() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = try root.appendingPathComponent("测试照片").create()
        let image = NSImage(size: NSSize(width: 128, height: 64))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        image.unlockFocus()
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        for (ext, uti) in [("jpg", "public.jpeg"), ("png", "public.png"), ("heic", "public.heic")] {
            let url = photos.appendingPathComponent("照片." + ext)
            let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, uti as CFString, 1, nil))
            CGImageDestinationAddImage(
                target, cg,
                [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:23 09:40:01"]]
                    as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        try Data("invalid".utf8).write(to: photos.appendingPathComponent("损坏.ARW"))
        let db = Library(root)
        db.start(photos)
        await db.scanJob?.value
        XCTAssertEqual(db.members.count, 4)
        for m in db.members {
            if m.file.hasSuffix("ARW") {
                XCTAssertFalse(m.tech.issue.isEmpty)
                continue
            }
            XCTAssertEqual(m.tech.width, cg.width)
            if m.file.hasSuffix("jpg") { XCTAssertTrue(m.tech.created.contains("09:40")) }
            let thumb = await Probe.thumb(m)
            XCTAssertNotNil(thumb)
        }
        let source = try XCTUnwrap(db.catalog.roots.first)
        db.remove(source)
        XCTAssertTrue(db.members.isEmpty)
        db.start(photos)
        await db.scanJob?.value
        XCTAssertEqual(db.members.count, 4)
    }
}
