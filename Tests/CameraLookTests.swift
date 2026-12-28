import AVFoundation
import XCTest

@testable import F102

final class CameraLookTests: XCTestCase {
    private let table = "LUT_3D_SIZE 2\n" + String(repeating: "1 0 0\n", count: 8)
    private func clip(
        _ root: URL, file: String = "C0001", gamut: String = "s-gamut3",
        cube: String = "SL3SG3tos709.cube", declaration: String = ""
    ) throws -> Media {
        let clips = try root.appendingPathComponent("M4ROOT/CLIP").create()
        let luts = try root.appendingPathComponent("M4ROOT/GENERAL/LUT").create()
        for name in ["SL3SG3tos709.cube", "SL3SG3Ctos709.cube"] {
            try Data(table.utf8).write(to: luts.appendingPathComponent(name))
        }
        let xml = """
            \(declaration)<NonRealTimeMeta>
            <Device manufacturer="Sony"/>
            <AcquisitionRecord><Group name="CameraUnitMetadataSet">
            <Item name="CaptureGammaEquation" value="s-log3"/>
            <Item name="CaptureColorPrimaries" value="\(gamut)"/>
            </Group></AcquisitionRecord>
            <RelevantFiles><RelatedTo rel="LUT" file="\(cube)"/></RelevantFiles>
            </NonRealTimeMeta>
            """
        try Data(xml.utf8).write(to: clips.appendingPathComponent(file + "M01.XML"))
        let url = clips.appendingPathComponent(file + ".MP4")
        try Data().write(to: url)
        return Media(root: UUID(), path: url.path, relative: url.lastPathComponent, stamp: try Stamp(url))
    }

    @MainActor func testAutoSwitchAndPerClipBypass() async throws {
        let root = try fixtures.appendingPathComponent(UUID().uuidString).create()
        defer { try? FileManager.default.removeItem(at: root) }
        let a = try clip(root)
        let b = try clip(root, file: "C0002", gamut: "s-gamut3.cine", cube: "SL3SG3Ctos709.cube")
        let look = CameraLook()
        var changes = 0
        look.onChange = { changes += 1 }
        look.open(a)
        await look.loading?.value
        XCTAssertEqual(look.name, "SL3SG3tos709.cube")
        XCTAssertEqual(look.input, .gamut3)
        XCTAssertTrue(look.active)
        let token = look.token
        look.open(a)
        XCTAssertEqual(look.token, token)
        XCTAssertEqual(changes, 1)
        look.toggle()
        XCTAssertFalse(look.active)
        XCTAssertNotEqual(look.token, token)
        look.open(b)
        await look.loading?.value
        XCTAssertEqual(look.name, "SL3SG3Ctos709.cube")
        XCTAssertEqual(look.input, .cine)
        XCTAssertTrue(look.active)
        look.open(a)
        XCTAssertFalse(look.active)
        look.automatic()
        await look.loading?.value
        XCTAssertTrue(look.active)
        look.reset()
        XCTAssertNil(look.name)
        XCTAssertFalse(look.active)
    }

    @MainActor func testRejectAmbiguousOrUnsafeLinksAndManualFallback() async throws {
        let root = try fixtures.appendingPathComponent(UUID().uuidString).create()
        defer { try? FileManager.default.removeItem(at: root) }
        let look = CameraLook()
        for movie in [
            try clip(root, file: "C0002", cube: "SL3SG3Ctos709.cube"),
            try clip(root, file: "C0003", cube: "../SL3SG3tos709.cube"),
            try clip(root, file: "C0004", declaration: "<!DOCTYPE NonRealTimeMeta>"),
            try clip(root, file: "C0005", gamut: "bt709"),
        ] {
            look.open(movie)
            await look.loading?.value
            XCTAssertFalse(look.active)
        }
        let movie = try clip(root)
        let lut = root.appendingPathComponent("M4ROOT/GENERAL/LUT/SL3SG3tos709.cube")
        let manual = root.appendingPathComponent("hand.cube")
        try FileManager.default.moveItem(at: lut, to: manual)
        try FileManager.default.createSymbolicLink(at: lut, withDestinationURL: manual)
        look.open(movie)
        await look.loading?.value
        XCTAssertFalse(look.active)
        XCTAssertEqual(look.input, .gamut3)
        look.loadManual(manual)
        await look.loading?.value
        XCTAssertEqual(look.name, "hand.cube")
        XCTAssertTrue(look.manual && look.active)
        let token = look.token
        look.setInput(.file)
        XCTAssertNotEqual(look.token, token)
        look.open(movie)
        XCTAssertTrue(look.active)
        XCTAssertEqual(look.input, .file)
        look.automatic()
        look.reset()
        await Task.yield()
        XCTAssertFalse(look.active)
    }
}
