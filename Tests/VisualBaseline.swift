import SwiftUI
import XCTest

@testable import F102

@MainActor
func captureWorkspace<V: View>(_ view: V, studio: Studio, to file: URL, size: CGSize, dark: Bool) throws {
    let style = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
    let host = NSHostingView(
        rootView: view.environmentObject(studio).environment(\.locale, Locale(identifier: "zh-Hans"))
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
        defer: false)
    defer {
        window.contentView = nil
        window.close()
    }
    window.isReleasedWhenClosed = false
    window.appearance = style
    host.appearance = style
    window.contentView = host
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.07))
    host.layoutSubtreeIfNeeded()
    XCTAssertEqual(host.bounds.size, size)
    try snapshotView(host, style: style, to: file)
}

@MainActor private func snapshotView(_ host: NSView, style: NSAppearance, to file: URL) throws {
    func inspect(_ parent: NSView) {
        for child in parent.subviews where !child.isHidden && child.alphaValue > 0.1 {
            let frame = child.convert(child.bounds, to: host)
            XCTAssertTrue(frame.minX.isFinite && frame.maxY.isFinite)
            if child is NSScrollView { continue }
            if let button = child as? NSButton, frame.intersects(host.bounds), frame.width > 15,
                !button.title.isEmpty
            {
                XCTAssertLessThanOrEqual(frame.maxX, host.bounds.maxX + 2, button.title)
                XCTAssertGreaterThanOrEqual(frame.minX, -2, button.title)
            }
            inspect(child)
        }
    }
    inspect(host)
    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    style.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: bitmap) }
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    XCTAssertGreaterThan(png.count, 4000)
    try png.write(to: file)
}

@MainActor
func captureLoadedWorkspace<V: View>(_ view: V, studio: Studio, to file: URL, size: CGSize, dark: Bool)
    async throws
{
    let style = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
    let host = NSHostingView(
        rootView: view.environmentObject(studio).environment(\.locale, Locale(identifier: "zh-Hans"))
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
        defer: false)
    defer {
        window.contentView = nil
        window.close()
    }
    window.isReleasedWhenClosed = false
    window.appearance = style
    host.appearance = style
    window.contentView = host
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(file.lastPathComponent.contains("素材") ? 750 : 260))
    host.layoutSubtreeIfNeeded()
    XCTAssertEqual(host.bounds.size, size)
    try snapshotView(host, style: style, to: file)
}

final class VisualBaseline: XCTestCase {
    @MainActor func testMatchedPages() async throws {
        let dir = try fixtures.appendingPathComponent("Matched").create()
        let root = try fixtures.appendingPathComponent("VisualTrial").create()
        // Use the same project definition even when running this class alone.
        let synthetic = fixtures.appendingPathComponent("Trial")
        if !FileManager.default.fileExists(atPath: synthetic.appendingPathComponent("drafts.json").path) {
            try FieldTrial(selector: #selector(FieldTrial.testT08T10Documentary)).testT08T10Documentary()
        }
        for file in try FileManager.default.contentsOfDirectory(at: synthetic, includingPropertiesForKeys: nil)
        {
            try FileManager.default.copyItem(at: file, to: root.appendingPathComponent(file.lastPathComponent))
        }
        let studio = Studio(root: root)
        let lib = Library(root)
        let size = CGSize(width: 1210, height: 780)
        let day = try XCTUnwrap(
            studio.book.drafts.filter { $0.kind == .plan }.max { $0.items.count < $1.items.count })
        let setup = try XCTUnwrap(day.state.setups.first)
        func render<V: View>(_ view: V, _ name: String, _ dark: Bool) async throws {
            let filename = "1210-" + (dark ? "dark-" : "light-") + name + ".png"
            try await captureLoadedWorkspace(
                view, studio: studio, to: dir.appendingPathComponent(filename), size: size, dark: dark)
        }
        for dark in [false, true] {
            for kind in [Kind.text, .shots, .plan] {
                let index = try XCTUnwrap(
                    studio.book.drafts.firstIndex { $0.kind == kind && (kind != .plan || $0.id == day.id) })
                studio.book.open(studio.book.drafts[index])
                for secondary in [false, true] {
                    studio.book.drafts[index].state.secondary = secondary
                    let name =
                        secondary
                        ? [Kind.text: "Moodboard", .shots: "故事板", .plan: "通告单"][kind]! : kind.rawValue
                    try await render(Root(studio: studio, library: lib), name, dark)
                }
            }
            try await render(
                SetupEditor(draft: studio.binding(day), row: day.items[0], setup: setup, done: {}), "Setup",
                dark)
            try await render(ServiceSettings(), "设置", dark)
            studio.book.navigate(.media)
            try await render(Root(studio: studio, library: lib), "素材", dark)
        }
    }
}
