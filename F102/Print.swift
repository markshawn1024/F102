import PDFKit
import SwiftUI

enum Layout: String, CaseIterable {
    case writing = "创作稿"
    case diagram = "机位灯光图"
    case sheet = "分镜表"
    case cards = "故事板"
    case day = "拍摄计划"
    case call = "通告单"
}
@MainActor final class Paper {
    let draft: Draft, studio: Studio, layout: Layout
    var drawing: CanvasData?
    var selectedColumns: [String]?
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
            let remaining = max(start == 0 ? height : 0, CGFloat(count - start) * 16 + 14)
            // Keep short rows together. For a page-spanning note, use the rest of the current page.
            if y > 97
                && (y + max(start == 0 ? height : 0, 30) > 778 || (remaining <= 682 && y + remaining > 778))
            {
                next()
            }
            let n = min(count - start, max(1, Int((764 - y) / 16)))
            let h = max(start == 0 ? height : 0, CGFloat(n) * 16 + 14)
            var x: CGFloat = 38
            for (i, col) in cols.enumerated() {
                if header.indices.contains(i), ["画面", "故事板"].contains(header[i]), let image, start == 0 {
                    picture(image, NSRect(x: x + 5, y: y + 6, width: widths[i] - 10, height: h - 12))
                }
                if i == 0 && start > 0 && start >= col.count && !cells[0].isEmpty {
                    draw(String(cells[0].prefix(5)), x + 6, y + 6, 9, true, accent)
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
        page = 0
        header = []
        widths = []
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
        case .diagram where drawing != nil:
            need(420)
            try plot(drawing!, CGRect(x: 38, y: y, width: 519, height: 770 - y))
        case .writing, .diagram:
            for item in draft.items {
                if !item.info.heading.isEmpty { para(item.info.heading, 14, true, accent) }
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
                header = ["序号", "时段", "地点", "事项 / 场镜", "机号 / 布置", "备注"]
                widths = [40, 78, 76, 145, 88, 92]
            case .sheet:
                header = ["镜号", "画面", "描述", "景别", "运镜", "备注"]
                widths = [49, 100, 152, 55, 57, 106]
                if let selectedColumns {
                    let requested = selectedColumns.filter { !["镜号", "画面"].contains($0) }
                    header = ["镜号"] + (requested.count <= 5 ? requested : Array(requested.prefix(4)) + ["其余参数"])
                    if selectedColumns.contains("画面") { header.insert("画面", at: 1) }
                    // Leave room for the labels, then prioritize images and long text on A4.
                    let minimum = header.map { max(35, CGFloat($0.count) * 10 + 14) }
                    let weights = header.map { key -> CGFloat in
                        switch key {
                        case "镜号", "成片时长": return 1
                        case "描述", "备注", "其余参数": return 12
                        case "画面": return 11
                        default: return 3
                        }
                    }
                    let unit = (519 - minimum.reduce(0, +)) / weights.reduce(0, +)
                    widths = zip(minimum, weights).map { $0 + unit * $1 }
                }
            default:
                header = ["镜号", "故事板", "镜头说明"]
                widths = [51, 254, 214]
            }
            tableHeader()
            for (i, item) in draft.items.enumerated() {
                if layout == .day {
                    let setup = draft.state.setups.first { $0.id == item.info.setup }?.name ?? ""
                    let shot = studio.book.shots.first { $0.id == item.source }
                    let subject = [studio.book.event(item), shot?["优先级"] ?? "", item.info.status].filter {
                        !$0.isEmpty
                    }.joined(separator: "\n")
                    let crew =
                        studio.book.project(draft.owner)?.resources.filter {
                            item.info.photographers.contains($0.id) || item.info.personnel.contains($0.id)
                        }.map(\.name) ?? []
                    let gear = ([item.info.camera, setup] + crew).filter { !$0.isEmpty }.joined(separator: "\n")
                    row(
                        [String(i + 1), item.time, item.place, subject, gear, item.note], image: nil, height: 40
                    )
                } else {
                    let cells = header.map { key -> String in
                        switch key {
                        case "镜号": return draft.number(item)
                        case "画面", "故事板": return ""
                        case "运镜": return item.movement
                        case "其余参数":
                            let other = (selectedColumns ?? []).filter { !["镜号", "画面"].contains($0) }.dropFirst(
                                4)
                            return other.filter { !item[$0].isEmpty }.map { $0 + " " + item[$0] }.joined(
                                separator: "\n")
                        case "镜头说明":
                            let values = Vocabulary.tech.filter { !item[$0].isEmpty }.map {
                                $0 + " " + item[$0]
                            }
                            return ([item.text] + values + [item.note]).filter { !$0.isEmpty }.joined(
                                separator: "\n")
                        default: return item[key]
                        }
                    }
                    let picture = header.contains("画面") || header.contains("故事板") ? try image(item.image) : nil
                    row(cells, image: picture, height: layout == .sheet ? 72 : 162)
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
                    studio.savedOutput = url
                }
            }
        } catch { studio.error = error.localizedDescription }
    }
}
extension Studio {
    func preview(_ paper: Paper) {
        do {
            guard let document = PDFDocument(data: try paper.data()) else { throw Problem("无法预览 PDF") }
            let viewer = PDFView(frame: NSRect(x: 0, y: 0, width: 650, height: 720))
            viewer.document = document
            viewer.autoScales = true
            let panel = NSPanel(
                contentRect: viewer.frame, styleMask: [.closable, .titled, .resizable], backing: .buffered,
                defer: false)
            panel.title = paper.draft.label
            panel.contentView = viewer
            panel.isReleasedWhenClosed = false
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            previewWindow = panel
        } catch { self.error = error.localizedDescription }
    }
}
