import SwiftUI
import XCTest

@testable import F102

final class WindowCoverage: XCTestCase {
    @MainActor func testT10WindowLayouts() throws {
        let root = try FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).create()
        let lib = Library(root)
        let studio = Studio(root: root)
        let dir = try fixtures.appendingPathComponent("Windows").create()
        let long = "🎬 深圳跨境电商数字人带货人物纪录片 · 夜间办公室现场访谈"
        for (index, size) in [
            CGSize(width: 980, height: 600), CGSize(width: 1210, height: 780), CGSize(width: 1500, height: 890),
        ].enumerated() {
            for dark in [true, false] {
                for kind: Kind in [.text, .shots, .plan, .call] {
                    let item = Item(text: "屏幕上的数字人持续播报。运营人员皱眉看向数据，改掉一句文案，靠回椅背。", size: "中近景", motion: "推")
                    studio.book.create(kind, owner: nil, title: long, items: [item])
                    let style = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
                    let view = Root(studio: studio, library: lib).environmentObject(studio)
                        .environment(\.locale, Locale(identifier: "zh-Hans"))
                        .environment(\.dynamicTypeSize, index == 2 ? .xxLarge : .large)
                        .environment(\.colorScheme, dark ? .dark : .light)
                        .frame(width: size.width, height: size.height)
                        .background(dark ? Color(white: 0.13) : Color.white)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(
                        contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                        backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.appearance = style
                    host.appearance = style
                    window.contentView = host
                    host.frame = CGRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertEqual(host.bounds.size, size)
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    style.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: bitmap) }
                    let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    XCTAssertGreaterThan(bytes.count, 4000)
                    let file = "\(Int(size.width))-\(dark ? "dark" : "light")-\(kind.rawValue).png"
                    try bytes.write(to: dir.appendingPathComponent(file))
                    window.close()
                }
            }
        }
    }
}
