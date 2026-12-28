import AVFoundation
import AppKit
import XCTest

@testable import F102

final class SourceFilmstripTests: XCTestCase {
    func testScaledFramesAndExclusiveBoundary() {
        let times = [0, 17, 50, 100, 150].map { CMTime(value: Int64($0), timescale: 1_000) }
        let scale = FilmstripScale(width: 1500, times: times)
        XCTAssertEqual(scale.frame(-10), 0)
        XCTAssertEqual(scale.frame(169), 0)
        XCTAssertEqual(scale.frame(170.1), 1)
        XCTAssertEqual(scale.frame(1501), 3)
        XCTAssertEqual(scale.boundary(0, out: true), 0)
        XCTAssertEqual(scale.boundary(500, out: false), 2)
        XCTAssertEqual(scale.boundary(500, out: true), 1)
        XCTAssertEqual(scale.boundary(1500, out: true), 3)
        XCTAssertFalse(FilmstripScale(width: 100, times: [.zero]).valid)
        let ntsc = (0...180).map { CMTime(value: 1001 * Int64($0), timescale: 30_000) }
        for zoom in [1.0, 2.5, 32.0] {
            let scale = FilmstripScale(width: 825 * zoom, times: ntsc)
            for i in 0..<180 {
                XCTAssertEqual(scale.frame(scale.x(ntsc[i])), i)
                XCTAssertEqual(scale.boundary(scale.x(ntsc[i + 1]), out: true), i)
            }
        }
    }

    func testZoomKeepsViewportAnchor() {
        let viewport = NSRect(x: 200, y: 0, width: 500, height: 120)
        XCTAssertEqual(
            FilmstripScale.origin(anchor: 300, oldWidth: 1000, newWidth: 2000, viewport: viewport), 500)
        XCTAssertEqual(FilmstripScale.origin(anchor: 650, oldWidth: 1000, newWidth: 500, viewport: viewport), 0)
    }

    @MainActor func testNativeSourceRangeInteraction() async throws {
        let library = try await demoLibrary()
        let choice = try XCTUnwrap(library.catalog.choices.first)
        let clip = try XCTUnwrap(library.files[choice.media])
        let deck = Deck()
        deck.player.isMuted = true
        deck.open(clip)
        await deck.loadJob?.value
        let size = NSSize(width: 800, height: 120)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -16000, y: -16000))
        let track = FilmstripTrack(frame: NSRect(origin: .zero, size: size))
        defer {
            track.disconnect()
            deck.leave()
            window.close()
        }
        window.contentView = track
        window.orderBack(nil)
        track.update(deck, library: library, token: deck.look.token)
        var selection: UUID?
        track.select = { selection = $0.id }
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = [])
            throws -> NSEvent
        {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: track.convert(NSPoint(x: x, y: y), to: nil),
                    modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // 200 frames across 800 points, including a reversed drag.
        track.mouseDown(with: try event(.leftMouseDown, 401, 40, [.shift]))
        track.mouseDragged(with: try event(.leftMouseDragged, 101, 40, [.shift]))
        track.mouseUp(with: try event(.leftMouseUp, 101, 40, [.shift]))
        XCTAssertEqual(deck.rangeFrames, 25...100)
        track.mouseDown(with: try event(.leftMouseDown, 404, 50))
        track.mouseDragged(with: try event(.leftMouseDragged, 240, 50))
        track.mouseUp(with: try event(.leftMouseUp, 240, 50))
        XCTAssertEqual(deck.rangeFrames, 25...59)
        track.mouseDown(with: try event(.leftMouseDown, 100, 50))
        track.mouseDragged(with: try event(.leftMouseDragged, 720, 50))
        track.mouseUp(with: try event(.leftMouseUp, 720, 50))
        XCTAssertEqual(deck.rangeFrames, 59...59)
        track.mouseDown(with: try event(.leftMouseDown, 160, 94))
        XCTAssertEqual(selection, choice.id)
        for _ in 0..<100 where track.tiles.isEmpty { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertFalse(track.tiles.isEmpty)
        XCTAssertLessThanOrEqual(track.tiles.count, 10)
        let scroll = FilmstripScroll(frame: track.bounds)
        scroll.documentView = scroll.track
        window.contentView = scroll
        defer { scroll.track.disconnect() }
        deck.seek(deck.pts[160])
        scroll.track.update(deck, library: library, token: deck.look.token)
        scroll.fit(4)
        XCTAssertTrue(scroll.contentView.bounds.contains(NSPoint(x: scroll.track.cursorX, y: 40)))
        let before = deck.player.currentItem
        let firstTile = try XCTUnwrap(track.tiles.first)
        deck.open(clip, choice: choice)
        track.update(deck, library: library, token: deck.look.token)
        XCTAssertTrue(deck.player.currentItem === before)
        XCTAssertTrue(track.tiles[firstTile.key] === firstTile.value)
        XCTAssertEqual(deck.index(), 25)
        await deck.loadJob?.value
        scroll.track.update(deck, library: library, token: deck.look.token)
        scroll.fit(4)
        XCTAssertTrue(scroll.contentView.bounds.contains(NSPoint(x: scroll.track.cursorX, y: 40)))
        deck.open(nil)
        track.update(deck, library: library, token: deck.look.token)
        XCTAssertTrue(track.tiles.isEmpty)
    }
}
