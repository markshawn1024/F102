import SwiftUI
import XCTest

@testable import F102

// Events are delivered to the test window only, without changing the system pointer.
@MainActor private final class StripWindow {
    let studio: Studio
    let ui = StripSelection()
    let window: NSWindow
    let screen: StripScreen
    let size = CGSize(width: 720, height: 480)
    let actions: StripActions
    init(book: Book) throws {
        let root = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        studio = Studio(root: root)
        studio.book = book
        screen = StripScreen(book: book, owner: book.scopeID)
        actions = StripActions(studio: studio, screen: screen, ui: ui)
        let surface = StripList(a: actions, ui: ui)
            .environmentObject(studio)
            .frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: surface)
        let rect = CGRect(origin: .zero, size: size)
        window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = rect
        window.setFrameOrigin(NSPoint(x: -16100, y: -16100))
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        settle(0.1)
    }

    func settle(_ seconds: Double = 0.035) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }
    func mouse(_ type: NSEvent.EventType, at y: CGFloat, x: CGFloat = 276, flags: NSEvent.ModifierFlags = [])
        throws
    {
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: size.height - y),
                modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        NSApp.sendEvent(event)
        settle()
    }
    func click(_ y: CGFloat, flags: NSEvent.ModifierFlags = []) throws {
        try mouse(.leftMouseDown, at: y, flags: flags)
        try mouse(.leftMouseUp, at: y, flags: flags)
        settle(0.09)
    }

    func drag(_ from: CGFloat, _ to: CGFloat, pause: Double = 0, escape: Bool = false) throws {
        try mouse(.leftMouseDown, at: from)
        try mouse(.leftMouseDragged, at: from + 10)
        try mouse(.leftMouseDragged, at: to)
        if pause > 0 { settle(pause) }
        if escape {
            let key = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil,
                    characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            NSApp.sendEvent(key)
            settle()
        }
        try mouse(.leftMouseUp, at: to)
        settle(0.1)
    }
}

final class StripboardMouse: XCTestCase {
    @MainActor func testNativeMoveToDay() throws {
        let initial = Batch2Fixture.make()
        let h = try StripWindow(book: initial)
        defer { h.window.close() }
        let source = h.screen.days[0].all[2]
        // Filter and table header occupy 72pt. Drag 03 after the transfer and before 05.
        try h.drag(232, 380)
        XCTAssertEqual(h.studio.book, initial)
        guard case .review(let candidate)? = h.ui.panel?.content else {
            return XCTFail("Expected preview for new times")
        }
        try h.actions.accept(candidate)
        let screen = StripScreen(book: h.studio.book, owner: initial.scopeID)
        XCTAssertEqual(screen.days[1].all[2], source)
        XCTAssertEqual(screen.days.map { $0.timing.minutes }, [75, 220])
        h.studio.undo()
        XCTAssertEqual(h.studio.book, initial)
    }

    @MainActor func testNativeCancelAndDropOutsideViewport() throws {
        let initial = Batch2Fixture.make()
        let h = try StripWindow(book: initial)
        defer { h.window.close() }
        try h.drag(232, 380, escape: true)
        XCTAssertNil(h.ui.panel)
        XCTAssertEqual(h.studio.book, initial)
        try h.drag(232, 16)
        XCTAssertNil(h.ui.panel)
        XCTAssertEqual(h.studio.book, initial)
        XCTAssertTrue(h.studio.history.isEmpty)
        try h.drag(232, 380)
        XCTAssertNotNil(h.ui.panel, "取消后仍可发起下一次拖动")
    }

    @MainActor func testNativeFilteredCommandSelectionAndMove() throws {
        var book = Book(version: 2)
        let rows = ["采访 A", "布光", "采访 B", "化妆", "采访 C"].map { Item(text: $0) }
        book.create(.plan, owner: nil, title: "早班", items: rows)
        book.create(.plan, owner: nil, title: "晚班")
        book.navigate(.production, scope: "-")
        var p = book.production(nil)
        p.query = "采访"
        book.setProduction(p)
        let h = try StripWindow(book: book)
        defer { h.window.close() }
        XCTAssertEqual(h.screen.visible, [rows[0].id, rows[2].id, rows[4].id])
        try h.click(136)
        XCTAssertEqual(h.ui.selected, [rows[0].id])
        try h.click(232, flags: .shift)
        XCTAssertEqual(h.ui.selected, [rows[0].id, rows[2].id, rows[4].id])
        try h.click(184, flags: .command)
        XCTAssertEqual(h.ui.selected, [rows[0].id, rows[4].id])
        try h.drag(136, 276)
        guard case .review(let candidate)? = h.ui.panel?.content else {
            return XCTFail("Expected a preview before batch move")
        }
        try h.actions.accept(candidate)
        let days = h.studio.book.days(nil)
        XCTAssertEqual(days[0].items.map(\.id), [rows[1].id, rows[2].id, rows[3].id])
        XCTAssertEqual(days[1].items.map(\.id), [rows[0].id, rows[4].id])
        XCTAssertEqual(h.studio.history.count, 1)
        h.studio.undo()
        XCTAssertEqual(h.studio.book.days(nil)[0].items, rows)
    }

    @MainActor func testNativeLongListEdgeDragAndUndo() throws {
        var book = Book(version: 2)
        for n in 1...24 {
            let items = (0..<50).map { Item(text: "第\(n)日 · 采访 \($0)", detail: Details(minutes: 5)) }
            book.create(.plan, owner: nil, title: "第\(n)日", items: items)
        }
        book.navigate(.production, scope: "-")
        let first = try XCTUnwrap(book.days(nil).first?.items.first?.id)
        let h = try StripWindow(book: book)
        defer { h.window.close() }
        try h.drag(136, 440, pause: 0.72)
        let newPosition = try XCTUnwrap(h.studio.book.days(nil).flatMap(\.items).firstIndex { $0.id == first })
        XCTAssertGreaterThan(newPosition, 7, "首屏最多可见 7 条，边缘停留应移至屏外目标")
        XCTAssertEqual(h.studio.history.count, 1)
        print("B2-EDGE · 24 × 50 · first strip dropped at index \(newPosition)")
        h.studio.undo()
        XCTAssertEqual(h.studio.book, book)
    }
}
