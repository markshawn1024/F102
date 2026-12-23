import PDFKit
import SwiftUI

enum Layout: String, CaseIterable {
    case writing = "创作稿"
    case diagram = "俯视图"
    case sheet = "分镜表"
    case cards = "故事板"
    case day = "拍摄计划"
    case call = "通告单"
}
@MainActor final class Paper {
    let draft: Draft, studio: Studio, layout: Layout
    var rect = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    var ctx: CGContext!
    var y: CGFloat = 0, page = 0
    let ink = NSColor(srgbRed: 0.09, green: 0.15, blue: 0.2, alpha: 1)
    let accent = NSColor(srgbRed: 0.02, green: 0.39, blue: 0.38, alpha: 1)
    var header: [String] = [], widths: [CGFloat] = []
    init(_ draft: Draft, _ studio: Studio, _ layout: Layout) {
        self.draft = draft
        self.studio = studio
        self.layout = layout
    }
    func attributes(_ size: CGFloat, _ bold: Bool, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: color]
    }
    func draw(
        _ s: String, _ x: CGFloat, _ t: CGFloat, _ size: CGFloat = 11, _ bold: Bool = false,
        _ color: NSColor? = nil
    ) {
        (s as NSString).draw(at: CGPoint(x: x, y: t), withAttributes: attributes(size, bold, color ?? ink))
    }
    func lines(_ text: String, _ width: CGFloat, _ size: CGFloat = 11, _ bold: Bool = false) -> [String] {
        let font = attributes(size, bold, ink)
        return text.components(separatedBy: "\n").flatMap { line -> [String] in
            var result: [String] = []
            var chunk = ""
            for c in line {
                if !chunk.isEmpty && ((chunk + String(c)) as NSString).size(withAttributes: font).width > width
                {
                    result.append(chunk)
                    chunk = ""
                }
                chunk.append(c)
            }
            return result + [chunk]
        }
    }
    func next() {
        if page > 0 { ctx.endPDFPage() }
        page += 1
        ctx.beginPDFPage(nil)
        ctx.translateBy(x: 0, y: rect.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw("F102    /    " + layout.rawValue, 38, 30, 12, true, accent)
        draw(String(format: "%02d", page), 532, 797, 10, true, accent)
        draw(String(draft.project.prefix(28)), 38, 797, 10)
        accent.setFill()
        NSRect(x: 38, y: 56, width: 519, height: 1.5).fill()
        y = 70
        if !header.isEmpty { tableHeader() }
    }
    func need(_ height: CGFloat) { if y + height > 778 { next() } }
    func para(_ value: String, _ size: CGFloat = 12, _ bold: Bool = false, _ color: NSColor? = nil) {
        let step = size * 1.6
        for s in lines(value, 518, size, bold) {
            need(step)
            draw(s, 38, y, size, bold, color)
            y += step
        }
        y += 7
    }
    func tableHeader() {
        accent.setFill()
        NSRect(x: 38, y: y, width: 519, height: 26).fill()
        var x: CGFloat = 44
        for (w, s) in zip(widths, header) {
            draw(s, x, y + 5, 10, true, .white)
            x += w
        }
        y += 26
    }
    func row(_ cells: [String], image: NSImage?, height: CGFloat) {
        let cols = zip(cells, widths).map { lines($0, $1 - 13, 10) }
        let count = cols.map(\.count).max() ?? 1
        var start = 0
        while start < count {
            if y + max(height, CGFloat(count - start) * 16 + 14) > 778 && y > 97 { next() }
            let n = min(count - start, max(1, Int((764 - y) / 16)))
            let h = max(start == 0 ? height : 0, CGFloat(n) * 16 + 14)
            var x: CGFloat = 38
            for (i, col) in cols.enumerated() {
                if i == 1, let image, start == 0 {
                    picture(image, NSRect(x: x + 5, y: y + 6, width: widths[i] - 10, height: h - 12))
                }
                for (j, s) in col.dropFirst(start).prefix(n).enumerated() {
                    draw(s, x + 6, y + 6 + CGFloat(j) * 16, 10)
                }
                x += widths[i]
            }
            y += h
            NSColor(white: 0.78, alpha: 1).setFill()
            NSRect(x: 38, y: y - 1, width: 519, height: 0.6).fill()
            start += n
        }
    }
    func picture(_ image: NSImage, _ box: NSRect) {
        let ratio = min(box.width / image.size.width, box.height / image.size.height)
        let size = NSSize(width: image.size.width * ratio, height: image.size.height * ratio)
        image.draw(
            in: NSRect(
                x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width,
                height: size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
            hints: nil)
    }
    func data() throws -> Data {
        let buffer = NSMutableData()
        guard let consumer = CGDataConsumer(data: buffer),
            let context = CGContext(consumer: consumer, mediaBox: &rect, nil)
        else { throw Problem("无法创建 PDF") }
        ctx = context
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        next()
        para(draft.label, 21, true)
        if !draft.date.isEmpty { para(draft.date, 12, true, accent) }
        func image(_ key: String) throws -> NSImage? {
            if key.isEmpty { return nil }
            guard let img = NSImage(contentsOf: studio.url(key)) else { throw Problem("参考图不可读 · " + key) }
            return img
        }
        switch layout {
        case .call:
            for (key, value) in [
                ("集合时间", draft.meeting), ("集合地址", draft.address), ("联系人", draft.contact), ("联系方式", draft.phone),
                ("当日安排", draft.schedule), ("注意事项", draft.notes),
            ] {
                need(52)
                para(key, 11, true, accent)
                para(value.isEmpty ? "—" : value)
            }
        case .writing, .diagram:
            for item in draft.items {
                if let img = try image(item.image) {
                    let h = min(layout == .diagram ? 640 : 370, 519 * img.size.height / img.size.width)
                    need(h)
                    picture(img, NSRect(x: 38, y: y, width: 519, height: h))
                    y += h + 12
                }
                if !item.text.isEmpty { para(item.text) }
            }
        case .day, .sheet, .cards:
            need(210)
            switch layout {
            case .day:
                header = ["时段", "地点", "事项", "备注"]
                widths = [84, 104, 211, 120]
            case .sheet:
                header = ["镜号", "画面", "描述", "景别", "运镜", "备注"]
                widths = [41, 104, 156, 55, 57, 106]
            default:
                header = ["镜号", "故事板", "镜头说明"]
                widths = [41, 264, 214]
            }
            tableHeader()
            for (i, item) in draft.items.enumerated() {
                if layout == .day {
                    row([item.time, item.place, studio.book.event(item), item.note], image: nil, height: 36)
                } else {
                    let fields =
                        layout == .sheet
                        ? ["\(i+1)", "", item.text, item.size, item.motion, item.note]
                        : [
                            "\(i+1)", "",
                            [item.text, item.size, item.motion, item.note].filter { !$0.isEmpty }.joined(
                                separator: "\n"),
                        ]
                    row(fields, image: try image(item.image), height: layout == .sheet ? 72 : 162)
                }
            }
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return buffer as Data
    }
    func output(printing: Bool = false) {
        do {
            let bytes = try data()
            if printing {
                guard let pdf = PDFDocument(data: bytes),
                    let operation = pdf.printOperation(
                        for: .shared, scalingMode: .pageScaleToFit, autoRotate: true)
                else { throw Problem("无法打印") }
                operation.run()
            } else {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = draft.label + "-" + layout.rawValue + ".pdf"
                if panel.runModal() == .OK, let url = panel.url {
                    try studio.checkOutput?(url)
                    try bytes.write(to: url, options: .atomic)
                }
            }
        } catch { studio.error = error.localizedDescription }
    }
}
