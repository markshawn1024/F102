import AVFoundation
import XCTest

@testable import F102

@MainActor func demoLibrary(_ root: URL = fixtures.appendingPathComponent("B")) async throws -> Library {
    let db = Library(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    db.start(root)
    await db.scanJob?.value
    XCTAssertNil(db.error)
    XCTAssertEqual(db.files.count, 3)
    for (person, i, o) in [("Jack", 25, 125), ("Mark", 100, 150), ("Mark", 50, 125)] {
        let m = try XCTUnwrap(db.members.first { $0.person == person })
        let times = try await Probe.frames(m)
        XCTAssertEqual(times.count, 201)
        guard times.count == 201 else { throw Problem("样本长度错误") }
        XCTAssertEqual(m.tech.sourceFrame, person == "Jack" ? 90000 : 0)
        XCTAssertEqual(m.tech.frame?.cm, CMTime(value: 1, timescale: 25))
        XCTAssertEqual(m.tech.channels, 2)
        db.choose([m.id])
        try db.addChoice(m, times[i], times[o], include: true)
        db.catalog.choices[db.catalog.choices.count - 1].tags = "第 \(i) 帧"
    }
    return db
}
final class Footage: XCTestCase {
    @MainActor func testRepeatOfflineAndPrecision() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("原片")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.copyItem(at: fixtures.appendingPathComponent("B"), to: source)
        defer { try? fm.removeItem(at: root) }
        func fingerprint() throws -> [String: Data] {
            var dict: [String: Data] = [:]
            for case let u as URL in fm.enumerator(at: source, includingPropertiesForKeys: nil)!
            where !u.hasDirectoryPath {
                dict[u.path] = try Data(contentsOf: u) + JSONEncoder().encode(try Stamp(u).modified)
            }
            return dict
        }
        let before = try fingerprint()
        let l = try await demoLibrary(source)
        l.start(source)
        await l.scanJob?.value
        XCTAssertEqual(l.members.count, 3)
        XCTAssertEqual(try fingerprint(), before)
        XCTAssertThrowsError(try l.safeDestination(source.appendingPathComponent("覆盖.csv")))
        let path = root.appendingPathComponent("重开")
        let copy = Library(path)
        copy.update(l.members)
        copy.catalog = l.catalog
        let opened = Library(path)
        XCTAssertEqual(opened.catalog.ordered.map(\.tags), ["第 25 帧", "第 100 帧", "第 50 帧"])
        XCTAssertEqual(
            opened.catalog.ordered.reduce(CMTime.zero) { $0 + $1.length }, CMTime(value: 225, timescale: 25))
        let m = try XCTUnwrap(opened.selected)
        for (x, y) in [(0, 0), (3, 1), (-1, 2), (0, 210)] {
            XCTAssertThrowsError(
                try Choice(m, CMTime(value: Int64(x), timescale: 25), CMTime(value: Int64(y), timescale: 25)))
        }
        let temp = root.appendingPathComponent("断开")
        try fm.moveItem(at: source, to: temp)
        await opened.refresh()
        XCTAssertTrue(opened.members.allSatisfy { $0.status == .lost })
        XCTAssertEqual(opened.catalog.ordered.count, 3)
        try fm.moveItem(at: temp, to: source)
        opened.start(source)
        await opened.scanJob?.value
        XCTAssertTrue(opened.members.allSatisfy { $0.status == .ready })
        try Data([1, 2, 3]).write(to: m.url, options: .atomic)
        opened.start(source)
        await opened.scanJob?.value
        XCTAssertEqual(opened.files[m.id]?.status, .conflict)
        XCTAssertEqual(opened.catalog.ordered.count, 3)
    }
    @MainActor func testCollectionsRecordsAndCSV() async throws {
        let l = try await demoLibrary()
        let two = l.members.filter { !$0.person.isEmpty }
        l.choose(Set(two.map(\.id)))
        l.batch("运营 采访", "机房")
        l.filter.values = ["场景": ["机房"], "摄影师": ["Mark", "Jack"]]
        l.catalog.rules = [l.filter]
        XCTAssertEqual(l.results.count, 2)
        var m = two[0]
        m.id = UUID()
        m.relative = "另一个目录"
        m.scene = "机房"
        l.update([m])
        XCTAssertEqual(l.results.count, 3)
        l.update(l.undoFiles)
        XCTAssertEqual(l.results.count, 1)
        let rows = Shoot.split("09:40 Mark 拍运营改词，C0041 到 C0043，第二遍最佳。Jack 同时拍侧面。下午补直播间空镜。")
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows[2].time.isEmpty && rows[2].range.isEmpty)
        XCTAssertTrue(rows[0].reasons(two.first { $0.person == "Jack" }!).reason.contains("冲突"))
        XCTAssertEqual(rows[0].person, "Mark")
        XCTAssertEqual(rows[1].person, "Jack")
        l.catalog.records = rows
        XCTAssertTrue(l.catalog.records[0].links.isEmpty)
        l.associate(rows[0], [m.id])
        XCTAssertEqual(l.undoLinks?.links, [])
        XCTAssertTrue(CSV.encode([["=SUM(1)", "中\"文\n下一行"]]).contains("\"'=SUM(1)\",\"中\"\"文\n下一行\""))
        try CSV.reel(l.catalog.ordered, l.files).write(
            to: fixtures.appendingPathComponent("精选.csv"), atomically: true, encoding: .utf8)
    }
    func testCubeAndVariablePTS() throws {
        XCTAssertThrowsError(try Cube("LUT_3D_SIZE 2\n1 1 1"))
        XCTAssertEqual(try Cube("LUT_3D_SIZE 2\n" + String(repeating: "1 0 0\n", count: 8)).data.count, 128)
        let pts = [0, 30, 80, 160].map { CMTime(value: Int64($0), timescale: 1000) }
        XCTAssertEqual(Probe.position(CMTime(value: 79, timescale: 1000), pts), 1)
        XCTAssertEqual(Probe.position(pts[2], pts), 2)
    }
}

extension Footage {
    func testCaptureDayValidatesAndRespectsExplicitDates() throws {
        XCTAssertEqual(Tech(created: "2024:02:29 23:59:59").captureDay, "20240229")
        XCTAssertEqual(Tech(created: "20261227 02:03:04").captureDay, "20261227")
        for value in ["", "0000:00:00", "20230229", "2026:15:90", "24:01:23", "202601010"] {
            XCTAssertNil(Tech(created: value).captureDay)
        }
        let url = fixtures.appendingPathComponent("B")
        var m = Media(root: UUID(), path: url.path + "/项目-20260601-甲/C0001.MP4", relative: "", stamp: try Stamp(url))
        m.tech.created = "20260602 08:30:00"
        m.batch()
        m.indexCard(preview: false)
        XCTAssertEqual(m.date, "20260601")
        m.date = ""
        m.indexCard(preview: false)
        XCTAssertTrue(m.date.isEmpty)
        m.date = "20260112"
        XCTAssertTrue(Rule(query: "20260112").matches(m))
        XCTAssertTrue(Rule(query: "甲").matches(m))
    }

    @MainActor func testCardSkipsMatchedThumbnailsAndKeepsEdits() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let card = try root.appendingPathComponent("card").create()
        let clips = try card.appendingPathComponent("M4ROOT/CLIP").create()
        let thumbs = try card.appendingPathComponent("M4ROOT/THMBNL").create()
        let photos = try card.appendingPathComponent("DCIM").create()
        let clip = clips.appendingPathComponent("C0001.MP4")
        try fm.copyItem(at: fixtures.appendingPathComponent("B/数字人-带货-20261223-Jack/PRIVATE/C0041.MP4"), to: clip)
        let proxy = thumbs.appendingPathComponent("C0001T01.JPG")
        let orphan = thumbs.appendingPathComponent("C0099T01.JPG")
        let photo = photos.appendingPathComponent(proxy.lastPathComponent)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 40,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let cg = try XCTUnwrap(bitmap.cgImage)
        for file in [proxy, orphan, photo] {
            let target = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(target, cg, [
                kCGImagePropertyOrientation: 6,
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:03:01 09:00:00"]
            ] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(target))
        }
        XCTAssertFalse(Media.cameraThumbnail(proxy, depth: 1))
        let path = root.appendingPathComponent("index")
        let library = Library(path)
        library.start(card)
        await library.scanJob?.value
        XCTAssertNil(library.error)
        XCTAssertEqual(Set(library.members.map(\.relative)), ["M4ROOT/CLIP/C0001.MP4", "DCIM/C0001T01.JPG", "M4ROOT/THMBNL/C0099T01.JPG"])
        library.filter = Rule(values: ["日期": ["20250301"], "类型": ["照片"]])
        XCTAssertEqual(library.results.count, 2)
        var m = try XCTUnwrap(library.members.first { $0.relative == "DCIM/C0001T01.JPG" })
        XCTAssertEqual(m.tech.width, 40)
        XCTAssertEqual(m.tech.height, 80)
        m.cardRole = nil
        m.date = "20240101"
        m.tags = "保留"
        var old = Media(root: m.root, path: proxy.path, relative: "M4ROOT/THMBNL/C0001T01.JPG", stamp: try Stamp(proxy))
        library.update([m, old])
        library.choose([old.id])
        library.start(card)
        await library.scanJob?.value
        let reopened = Library(path)
        XCTAssertEqual(reopened.members.count, 3)
        XCTAssertNil(reopened.selected)
        XCTAssertEqual(reopened.files[m.id]?.date, "20240101")
        XCTAssertEqual(reopened.files[m.id]?.tags, "保留")
        XCTAssertEqual(reopened.files[old.id]?.cardRole, .preview)
        old.note = "保留已有批注"
        reopened.update([old])
        reopened.start(card)
        await reopened.scanJob?.value
        XCTAssertEqual(reopened.members.first { $0.id == old.id }?.note, "保留已有批注")
    }
}
