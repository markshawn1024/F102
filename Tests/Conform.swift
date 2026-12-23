import AVFoundation
import XCTest

@testable import F102

final class Conform: XCTestCase {
    @MainActor func testDelivery() async throws {
        let lib = try await demoLibrary()
        let base = fixtures.appendingPathComponent("C")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let m = try XCTUnwrap(lib.members.first { $0.person == "Jack" })
        lib.catalog.points = [
            Point(media: m.id, time: Tick(CMTime(value: 2, timescale: 25)), text: "开场 & <侧面>")
        ]
        for target in Target.allCases {
            let d = try await Delivery(lib, target, .reel).checked(exclude: false)
            XCTAssertEqual(d.duration.xml, "9s")
            let out = try d.write(base)
            let xml = try XMLDocument(
                contentsOf: out.appendingPathComponent(target == .final ? "F102.fcpxml" : "F102.xml"))
            func strings(_ path: String) throws -> [String] {
                try xml.nodes(forXPath: path).compactMap(\.stringValue)
            }
            if target == .final {
                XCTAssertEqual(try strings("//spine/asset-clip/@start"), ["3601s", "4s", "2s"])
                XCTAssertEqual(try strings("//spine/asset-clip/@duration"), ["4s", "2s", "3s"])
                XCTAssertEqual(try strings("//spine/asset-clip/@offset"), ["0s", "4s", "6s"])
                XCTAssertEqual(try strings("//spine/asset-clip/@ref"), ["r1", "r2", "r2"])
                XCTAssertEqual(try strings("//marker/@value"), ["开场 & <侧面>"])
            } else {
                let p = "//sequence/media/video/track/clipitem"
                XCTAssertEqual(try strings(p + "/in"), ["25", "100", "50"])
                XCTAssertEqual(try strings(p + "/out"), ["125", "150", "125"])
                XCTAssertEqual(try strings(p + "/start"), ["0", "100", "150"])
                XCTAssertEqual(try strings(p + "/end"), ["100", "150", "225"])
                XCTAssertEqual(
                    try strings("//sequence/media/audio/track/clipitem/in"),
                    ["25", "100", "50", "25", "100", "50"])
                XCTAssertEqual(try strings("//timecode/frame"), ["90000", "0"])
            }
            let pool = try await Delivery(lib, target, .all).checked(exclude: false)
            _ = try pool.write(base.appendingPathComponent("项目", isDirectory: true).create())
            XCTAssertEqual(pool.files.count, 3)
        }
    }
    @MainActor func testMixedAndFractional() async throws {
        let lib = try await demoLibrary()
        let m = try XCTUnwrap(lib.members.first { $0.person.isEmpty })
        let times = try await Probe.frames(m)
        XCTAssertEqual(m.tech.frame?.cm.xml, "1001/30000s")
        XCTAssertEqual(m.tech.timecode(0), "01:00:00;00")
        try lib.addChoice(m, times[30], times[90], include: true)
        do {
            _ = try await Delivery(lib, .final, .reel).checked(exclude: false)
            XCTFail("混合帧率应被阻止")
        } catch { XCTAssertTrue(error.localizedDescription.contains("混合")) }
        let partial = try await Delivery(lib, .final, .reel).checked(exclude: true)
        XCTAssertEqual(partial.excluded.count, 1)
        lib.catalog.reels[0].order = [lib.catalog.choices.last!.id]
        for t in Target.allCases {
            let d = try await Delivery(lib, t, .reel).checked(exclude: false)
            XCTAssertEqual(d.duration.xml, "1001/500s")
            _ = try d.write(fixtures.appendingPathComponent("C/2997", isDirectory: true).create())
        }
    }
}
extension URL {
    func create() throws -> URL {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true)
        return self
    }
}
