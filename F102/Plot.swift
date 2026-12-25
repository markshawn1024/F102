import PDFKit
import SwiftUI

extension Element {
    static let kits = [
        ("摄影", ["相机", "滑轨"]), ("人物", ["人物"]), ("灯光", ["聚光灯", "柔光灯", "灯管"]),
        ("控光", ["黑旗", "白旗", "柔光布", "反光板"]), ("场地", ["墙", "门", "窗", "桌", "椅", "矩形", "圆"]),
        ("路线", ["走位", "运镜路线", "引线"]), ("标注", ["文字", "编号"]),
    ]
    static let colors: [String: NSColor] = [
        "墨蓝": .init(srgbRed: 0.12, green: 0.29, blue: 0.39, alpha: 1), "琥珀": .systemOrange, "青": .systemTeal,
        "红": .systemRed, "紫": .systemPurple, "黑": .black,
    ]
    var beam: Bool { ["相机", "聚光灯", "柔光灯", "灯管"].contains(kind) }
    static func make(_ type: String, at p: CGPoint) -> Element {
        var e = Element(kind: type, label: type, x: p.x, y: p.y)
        switch type {
        case "相机":
            e.label = "A 机"
            e.w = 52
            e.h = 32
        case "人物":
            e.w = 42
            e.h = 42
            e.color = "青"
        case "黑旗", "白旗", "柔光布", "反光板", "墙", "滑轨", "窗", "灯管":
            e.w = 116
            e.h = 14
        case "走位", "运镜路线", "引线":
            e.points = [.zero, CGPoint(x: 85, y: -34), CGPoint(x: 150, y: 20)]
            e.dashed = type != "引线"
            e.color = "红"
        case "聚光灯", "柔光灯":
            e.w = 40
            e.h = 32
            e.color = "琥珀"
        case "椅":
            e.w = 44
            e.h = 44
        case "文字", "编号":
            e.w = 140
            e.h = 40
        default: break
        }
        return e
    }
    var extent: CGFloat { max(radius, beam ? reach : 0) + 16 }
    var inkBox: CGRect {
        let r = extent
        return CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
    }
    func render(_ c: CGContext, center: CGPoint) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: rotation * .pi / 180)
        let ink = Self.colors[color] ?? .black
        c.setStrokeColor(ink.cgColor)
        c.setFillColor(ink.withAlphaComponent(0.15).cgColor)
        c.setLineWidth(2)
        c.setLineJoin(.round)
        c.setLineCap(.round)
        let box = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        func line(_ from: CGPoint, _ to: CGPoint) {
            c.move(to: from)
            c.addLine(to: to)
            c.strokePath()
        }
        if beam {
            let angle = spread * .pi / 360
            c.move(to: .zero)
            c.addArc(center: .zero, radius: reach, startAngle: -angle, endAngle: angle, clockwise: false)
            c.closePath()
            c.drawPath(using: .fillStroke)
        }
        if dashed { c.setLineDash(phase: 0, lengths: [6, 5]) }
        switch kind {
        case "走位", "运镜路线", "引线":
            if points.count > 1, let end = points.last {
                c.addLines(between: points)
                c.strokePath()
                c.setLineDash(phase: 0, lengths: [])
                let start = points[points.count - 2]
                let angle = atan2(end.y - start.y, end.x - start.x)
                for a in [angle - 0.48, angle + 0.48] {
                    line(end, CGPoint(x: end.x - 12 * cos(a), y: end.y - 12 * sin(a)))
                }
            }
        case "人物", "圆", "聚光灯":
            c.fillEllipse(in: box)
            c.strokeEllipse(in: box)
            if kind != "圆" {
                line(.zero, CGPoint(x: w * 0.61, y: 0))
                c.fillEllipse(in: box.insetBy(dx: w / 4, dy: h / 4))
            }
        case "门":
            line(CGPoint(x: -w / 2, y: h / 2), CGPoint(x: -w / 2, y: -h / 2))
            c.addArc(
                center: CGPoint(x: -w / 2, y: h / 2), radius: min(w, h), startAngle: -CGFloat.pi / 2,
                endAngle: 0, clockwise: false)
            c.strokePath()
        case "文字", "编号": break
        default:
            if ["黑旗", "墙"].contains(kind) { c.setFillColor(NSColor.black.cgColor) }
            if kind == "白旗" { c.setFillColor(NSColor.white.cgColor) }
            c.fill(box)
            c.stroke(box)
            if kind == "窗" || kind == "滑轨" { line(CGPoint(x: -w / 2, y: 0), CGPoint(x: w / 2, y: 0)) }
            if kind == "相机" { c.stroke(CGRect(x: w / 2, y: -h / 4, width: 10, height: h / 2)) }
            if kind == "椅" || kind == "柔光布" {
                line(CGPoint(x: -w / 3, y: -h / 2), CGPoint(x: -w / 3, y: h / 2))
            }
        }
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink,
            .backgroundColor: NSColor.white.withAlphaComponent(0.86),
        ]
        let size = (label as NSString).size(withAttributes: style)
        let limit = max(1, extent * 1.85)
        let factor = min(1, limit / max(size.width, 1), limit / max(size.height, 1))
        c.translateBy(
            x: 0, y: ["文字", "编号"].contains(kind) ? 0 : min(h / 2 + 11, extent - size.height * factor / 2))
        c.scaleBy(x: factor, y: factor)
        (label as NSString).draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: style)
    }
}
struct SymbolView: NSViewRepresentable {
    let element: Element
    class ShapeView: NSView {
        var element: Element?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext else { return }
            element?.render(c, center: CGPoint(x: bounds.midX, y: bounds.midY))
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> ShapeView { ShapeView() }
    func updateNSView(_ v: ShapeView, context: Context) {
        v.element = element
        v.needsDisplay = true
    }
}
extension Paper {
    func plot(_ data: CanvasData, _ box: CGRect) throws {
        guard !data.elements.isEmpty else { throw Problem("图中还没有对象，请先添加布置。") }
        let bounds = data.content.insetBy(dx: -18, dy: -18)
        let scale = min(box.width / bounds.width, box.height / bounds.height)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: box.midX, y: box.midY)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.midX, y: -bounds.midY)
        for e in data.elements {
            if !e.image.isEmpty {
                guard let img = NSImage(contentsOf: studio.url(e.image)) else {
                    throw Problem("底图缺失，请在图中重新导入或移除。")
                }
                ctx.saveGState()
                ctx.translateBy(x: e.x, y: e.y)
                ctx.rotate(by: e.rotation * .pi / 180)
                picture(img, CGRect(x: -e.w / 2, y: -e.h / 2, width: e.w, height: e.h))
                ctx.restoreGState()
            } else {
                e.render(ctx, center: CGPoint(x: e.x, y: e.y))
            }
        }
    }
    func png() throws -> Data {
        guard let drawing,
            let bmp = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 3508, pixelsHigh: 2480, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let gc = NSGraphicsContext(bitmapImageRep: bmp)
        else { throw Problem("无法创建画布") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        ctx = gc.cgContext
        ctx.translateBy(x: 0, y: 2480)
        ctx.scaleBy(x: 4, y: -4)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 877, height: 620).fill()
        let title = lines(draft.label, 825, 16, true)
        let size = min(16, 115 / CGFloat(max(1, title.count)))
        for (i, s) in title.enumerated() { draw(s, 26, 15 + CGFloat(i) * size * 1.35, size, true) }
        let top = 30 + CGFloat(title.count) * size * 1.35
        try plot(drawing, CGRect(x: 18, y: top, width: 841, height: 600 - top))
        guard let bytes = bmp.representation(using: .png, properties: [:]) else { throw Problem("无法生成 PNG") }
        return bytes
    }
    func savePNG() {
        do {
            let data = try png()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = "机位灯光图.png"
            if panel.runModal() == .OK, let url = panel.url {
                try studio.checkOutput?(url)
                try data.write(to: url, options: .atomic)
                studio.savedOutput = url
            }
        } catch { studio.error = error.localizedDescription }
    }
}
