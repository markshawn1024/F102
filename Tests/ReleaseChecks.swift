import PDFKit
import SwiftUI
import XCTest

@testable import F102

/// Always test working copies. An optional test-only folder can provide the
/// synthetic pre-upgrade and post-interaction samples from a release run.
@MainActor final class ReleaseChecks: XCTestCase {
    private var samples: URL? {
        ProcessInfo.processInfo.environment["F102_VERIFICATION_FIXTURES"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
    }

    private func awaitRead(_ s: Studio) async throws {
        for _ in 0..<300 where s.loading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(s.loading)
        XCTAssertNil(s.error)
    }

    func testOldLibraryPromptPrecedesAllWritesAndBackupCanBeRestored() async throws {
        let fm = FileManager.default
        let output = try fixtures.appendingPathComponent("ReleaseChecks").create()
        let root = try fixtures.appendingPathComponent("LaunchFixture").create()
        let json = root.appendingPathComponent("drafts.json")
        let images = root.appendingPathComponent("Images")
        if let old = samples?.appendingPathComponent("legacy") {
            try Data(contentsOf: old.appendingPathComponent("drafts.json")).write(to: json)
            let originalFolder = old.appendingPathComponent("Images")
            try fm.createDirectory(at: images, withIntermediateDirectories: false)
            for picture in try fm.contentsOfDirectory(at: originalFolder, includingPropertiesForKeys: nil) {
                try Data(contentsOf: picture).write(to: images.appendingPathComponent(picture.lastPathComponent))
            }
            print("B2-LEGACY · synthetic baseline application library")
        } else {
            var b = Book(version: 1)
            b.add(Draft(kind: .text, title: "合成旧库", items: [Item(text: "纸样", image: "image.png")]))
            try JSONEncoder().encode(b).write(to: json)
            try Data([12, 36, 83]).write(to: images.create().appendingPathComponent("image.png"))
        }
        let bytes = try Data(contentsOf: json)
        let original = try JSONDecoder().decode(Book.self, from: bytes)
        XCTAssertEqual(original.version, 1)
        let originalImages = try fm.contentsOfDirectory(atPath: images.path)
        XCTAssertFalse(originalImages.isEmpty)
        let studio = Studio(root: root, background: true)
        let lib = Library(root, deferred: true)
        try await awaitRead(studio)
        XCTAssertTrue(studio.needsUpgrade && studio.locked && !studio.dirty)
        let backups = root.appendingPathComponent("Backups")
        for dark in [false, true] {
            let name = dark ? "升级前确认-深色.png" : "升级前确认-浅色.png"
            try await captureLoadedWorkspace(
                Root(studio: studio, library: lib), studio: studio,
                to: output.appendingPathComponent(name), size: CGSize(width: 980, height: 600), dark: dark)
        }
        XCTAssertNil(lib.db)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("index.sqlite").path))
        XCTAssertFalse(fm.fileExists(atPath: backups.path))
        XCTAssertTrue(studio.save())
        XCTAssertEqual(try Data(contentsOf: json), bytes)
        studio.loadInBackground(allowUpgrade: true)
        try await awaitRead(studio)
        XCTAssertFalse(studio.locked || studio.needsUpgrade)
        XCTAssertEqual(studio.book.version, 2)
        XCTAssertEqual(studio.book.drafts.map(\.id), original.drafts.map(\.id))
        XCTAssertEqual(
            studio.book.drafts.flatMap(\.items).map(\.id), original.drafts.flatMap(\.items).map(\.id))
        let names = try fm.contentsOfDirectory(atPath: backups.path)
        XCTAssertEqual(names.count, 1)
        let backup = backups.appendingPathComponent(try XCTUnwrap(names.first))
        let restore = fixtures.appendingPathComponent("RestoreFixture")
        try fm.copyItem(at: backup, to: restore)
        let saved = try Data(contentsOf: restore.appendingPathComponent("drafts.json"))
        XCTAssertEqual(saved, bytes)
        XCTAssertEqual(try JSONDecoder().decode(Book.self, from: saved), original)
        for key in originalImages {
            let from = images.appendingPathComponent(key)
            let to = restore.appendingPathComponent("Images").appendingPathComponent(key)
            XCTAssertTrue(fm.contentsEqual(atPath: from.path, andPath: to.path))
        }
        let reopened = Studio(root: root, background: true)
        try await awaitRead(reopened)
        XCTAssertEqual(reopened.book, studio.book)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: backups.path), names)
        print(
            "B2-RESTORE · \(original.drafts.count) drafts · \(originalImages.count) images · exact v1 restore · one upgrade"
        )
    }

    func testDayTwoNoticeAfterReopenExportsAllApprovedChanges() throws {
        let output = try fixtures.appendingPathComponent("ReleaseChecks").create()
        let root = try fixtures.appendingPathComponent("NoticeFixture").create()
        let file = root.appendingPathComponent("drafts.json")
        if let source = samples?.appendingPathComponent("reviewed/drafts.json") {
            try FileManager.default.copyItem(at: source, to: file)
            print("B2-REPLAY · saved synthetic Release UI session")
        } else {
            var b = Batch2Fixture.make()
            Batch2Fixture.notices(&b)
            let owner = b.scopeID
            let days = b.days(owner)
            let day = days[1].id
            try b.moveStrips(owner, ids: [days[0].items[2].stripID], to: day, before: days[1].items[2].stripID)
            try b.setDetailMinutes(day, id: days[1].items[2].id, minutes: 55)
            try b.calculateDay(day)
            let index = try XCTUnwrap(b.drafts.firstIndex { $0.id == day })
            let base = b.noticeBase(b.drafts[index])
            for change in b.drafts[index].editableNotice.changes(base) {
                b.drafts[index].editableNotice.resolve(change, base, accept: true)
            }
            try Archive().encode(b).write(to: file)
        }
        let s = Studio(root: root)
        XCTAssertFalse(s.locked)
        let days = s.book.days(s.book.scopeID)
        XCTAssertEqual(days.count, 2)
        let current = try XCTUnwrap(days.last)
        let first = try XCTUnwrap(current.state.notices.first)
        let active = try XCTUnwrap(current.currentNotice)
        XCTAssertTrue(first.frozen)
        XCTAssertEqual(first.version, 1)
        XCTAssertEqual(active.version, 2)
        XCTAssertTrue(active.changes(s.book.noticeBase(current)).isEmpty)
        XCTAssertEqual(active.content.lines.map(\.id), current.items.map(\.id))
        XCTAssertEqual(active.content.lines.count, 6)
        XCTAssertEqual(s.book.timing(s.book.scopeID, day: current.id).minutes, 225)
        let lib = Library(root)
        s.checkOutput = { try lib.safeDestination($0) }
        for version in [first, active] {
            let data = try Paper(version.printable(), s, .call).data()
            let name = "DAY02-V\(version.version).pdf"
            let target = output.appendingPathComponent(name)
            try ProductionReport.save(data, at: target, studio: s)
            XCTAssertEqual(s.savedOutput, target)
            let doc = try XCTUnwrap(PDFDocument(url: target))
            let body = try XCTUnwrap(doc.string).filter { !$0.isWhitespace }
            XCTAssertEqual(doc.pageCount, 1)
            XCTAssertTrue(body.contains("2027-01-13"))
            if version.version == 2 {
                for text in ["03-01", "03-02", "18:15", "20:15", "北门访客车位", "北门装卸平台", "摄影甲16:00"] {
                    XCTAssertTrue(body.contains(text), text)
                }
            } else {
                XCTAssertTrue(body.contains("19:30"))
                XCTAssertFalse(body.contains("03-01") || body.contains("北门装卸平台") || body.contains("20:15"))
            }
        }
    }
}
