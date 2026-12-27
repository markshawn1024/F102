import PDFKit
import SwiftUI

struct ProductionOutput: View {
    @EnvironmentObject private var studio: Studio
    let owner: UUID?
    let view: ProductionView

    var body: some View {
        Menu {
            Button("预览" + view.rawValue, systemImage: "doc.text.magnifyingglass") { output(.preview) }
            Button("导出 A4 PDF…", systemImage: "square.and.arrow.up") { output(.export) }
            Button("打印…", systemImage: "printer") { output(.print) }
        } label: {
            Label("输出", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("预览、打印或导出当前筛选的" + view.rawValue)
        .accessibilityLabel("输出" + view.rawValue)
    }

    private enum Action { case preview, export, print }
    private func output(_ action: Action) {
        do {
            let bytes = try ProductionReport.pdf(studio, owner: owner, view: view)
            let name = studio.book.name(owner) + " · " + view.rawValue
            guard let doc = PDFDocument(data: bytes) else { throw Problem("无法读取制片表，请重试。") }
            switch action {
            case .preview:
                let viewer = PDFView(frame: NSRect(x: 0, y: 0, width: 640, height: 710))
                viewer.document = doc
                viewer.autoScales = true
                let window = NSPanel(
                    contentRect: viewer.frame, styleMask: [.closable, .titled, .resizable],
                    backing: .buffered, defer: false)
                window.title = name
                window.contentView = viewer
                window.isReleasedWhenClosed = false
                window.center()
                window.makeKeyAndOrderFront(nil)
                studio.previewWindow = window
            case .export:
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "／") + ".pdf"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try ProductionReport.save(bytes, at: url, studio: studio)
            case .print:
                guard
                    let operation = doc.printOperation(
                        for: .shared, scalingMode: .pageScaleToFit,
                        autoRotate: true)
                else { throw Problem("无法打印制片表。") }
                operation.run()
            }
        } catch { studio.error = error.localizedDescription }
    }
}

@MainActor enum ProductionReport {
    static func save(_ data: Data, at url: URL, studio: Studio) throws {
        try studio.checkOutput?(url)
        try data.write(to: url, options: .atomic)
        studio.savedOutput = url
    }

    static func pdf(_ studio: Studio, owner: UUID?, view: ProductionView) throws -> Data {
        let book = studio.book
        let project = book.name(owner)
        let paper = Paper(Draft(kind: .plan, title: view.rawValue, project: project), studio, .day)
        let buffer = NSMutableData()
        guard let consumer = CGDataConsumer(data: buffer),
            let context = CGContext(consumer: consumer, mediaBox: &paper.rect, nil)
        else { throw Problem("无法创建制片表 PDF。") }
        paper.ctx = context
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let table = ProductionPages(paper: paper)
        let index = BreakdownIndex(book, owner: owner, publicOnly: true)
        let sources = index.boards.compactMap { index.sourceNames[$0.id] }
        let source = "制作用稿  " + (sources.isEmpty ? "未指定" : sources.joined(separator: "、"))
        var criteria = index.criteria.isEmpty ? "全部场次" : "筛选  " + index.criteria
        switch view {
        case .scenes:
            table.begin(
                ["场号", "内外 / 时间", "剧情场景", "场次 / 摘要", "人物", "镜号", "排期覆盖"],
                [44, 70, 74, 105, 66, 60, 100], source: source, criteria: criteria)
            var board: UUID?
            for row in index.scenes {
                if board != row.board.id {
                    board = row.board.id
                    table.group(index.sourceNames[row.board.id] ?? row.board.label)
                }
                let story = row.storyDay.isEmpty ? row.light : row.light + "\n故事日 " + row.storyDay
                let titles = row.title == row.synopsis ? row.title : row.title + "\n" + row.synopsis
                table.row([
                    row.number, story, row.setName, titles, row.people.joined(separator: "、"),
                    row.shots.map { row.labels[$0.id] }.joined(separator: "\n"), row.coverage,
                ])
            }
        case .sets:
            let key = index.filter.byLocation ? "实际拍摄地" : "剧本场景"
            criteria = "按" + key + "分组   ·   " + criteria
            table.begin(
                [key, "关联场号", "内外 / 时间", "人物", "资源", "覆盖 / 排拍", "预计工时"],
                [89, 64, 70, 64, 88, 79, 65], source: source, criteria: criteria)
            table.group("按组去重   ·   排拍只计已排镜头   ·   工时含待排   ·   跨组数据不可直接相加")
            for group in index.groups {
                let coverage = "\(group.covered)/\(group.shotCount) 镜\n\(group.schedules) 次排拍"
                table.row([
                    group.name, "\(group.sceneCount) 场\n" + group.numbers,
                    group.light.replacingOccurrences(of: "、", with: "\n"),
                    group.people.joined(separator: "、"), group.resources.joined(separator: "、"),
                    coverage, group.duration,
                ])
            }
        case .strips:
            let screen = StripScreen(book: book, owner: owner)
            let filter = screen.plan.query
            criteria = (screen.bySet ? "按景查看" : "执行顺序") + (filter.isEmpty ? "" : "   ·   筛选  " + filter)
            table.begin(
                ["场号", "内外 / 时间", "剧情场景", "拍摄内容", "镜号", "拍摄地", "耗时"],
                [44, 70, 71, 111, 68, 95, 60], source: source, criteria: criteria)
            for section in screen.sections {
                let shown = section.blocks.filter { !screen.summary($0).isInternal }
                let date = section.day?.date ?? ""
                let minutes = shown.compactMap(\.minutes).reduce(0, +)
                let unknown = shown.map(\.unknown).reduce(0, +)
                let duration = "\(minutes) 分" + (unknown > 0 ? " + \(unknown) 待定" : "")
                table.group(
                    [section.name, date, "\(shown.count) 条", duration].filter { !$0.isEmpty }.joined(
                        separator: "   ·   "))
                for block in shown {
                    let fields = screen.summary(block)
                    let subject = fields.title + (fields.status == "待拍" ? "" : "\n" + fields.status)
                    table.row([
                        fields.number, fields.light, fields.set, subject,
                        fields.shots.replacingOccurrences(of: "、", with: "\n"), fields.location,
                        fields.duration,
                    ])
                }
            }
        }
        table.finish()
        return buffer as Data
    }
}

// Reuse Paper's glyph metrics, colors and A4 header. Production tables also
// need to repeat their current day or draft when one row spans multiple pages.
@MainActor private final class ProductionPages {
    let paper: Paper
    var groupLabel = ""
    var caption = ""
    var count = 0
    private let bottom: CGFloat = 777
    init(paper: Paper) { self.paper = paper }

    func begin(_ labels: [String], _ widths: [CGFloat], source: String, criteria: String) {
        paper.header = labels
        paper.widths = widths
        caption = source + "     /     " + criteria
        page()
    }
    func page() {
        let p = paper
        if p.page > 0 { p.ctx.endPDFPage() }
        p.page += 1
        p.ctx.beginPDFPage(nil)
        p.ctx.translateBy(x: 0, y: p.rect.height)
        p.ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: p.ctx, flipped: true)
        p.draw("F102   /   " + p.draft.title, 38, 30, 12, true, p.accent)
        let title = p.lines(p.draft.project, 519, 19, true)
        p.y = 52
        for line in title.prefix(2) {
            p.draw(line, 38, p.y, 19, true)
            p.y += 26
        }
        let scope = p.lines(caption, 519, 10)
        for (i, line) in scope.prefix(3).enumerated() {
            p.draw(i == 2 && scope.count > 3 ? String(line.dropLast(2)) + "…" : line, 38, p.y, 10)
            p.y += 16
        }
        p.y += 9
        p.tableHeader()
        p.draw("仅含当前范围的公开排期资料", 38, 795, 10, false, p.accent)
        p.draw(String(format: "%02d", p.page), 530, 795, 10, true, p.accent)
        if !groupLabel.isEmpty { band() }
    }
    func group(_ name: String) {
        groupLabel = name
        if paper.y + 95 > bottom { page() } else { band() }
    }
    func band() {
        let p = paper
        let lines = p.lines(groupLabel, 502, 11, true)
        let height = CGFloat(min(2, lines.count)) * 16 + 12
        p.accent.withAlphaComponent(0.08).setFill()
        NSRect(x: 38, y: p.y, width: 519, height: height).fill()
        for (i, line) in lines.prefix(2).enumerated() {
            p.draw(line, 44, p.y + 5 + CGFloat(i) * 16, 11, true, p.accent)
        }
        p.y += height
    }
    func row(_ cells: [String]) {
        count += 1
        let p = paper
        let cols = zip(cells, p.widths).map { p.lines($0.isEmpty ? "—" : $0, $1 - 12, 10) }
        let lineCount = cols.map(\.count).max() ?? 1
        var cursor = 0
        while cursor < lineCount {
            let remaining = lineCount - cursor
            let height = CGFloat(remaining) * 16 + 14
            if p.y + 30 > bottom || (height < 490 && p.y + height > bottom) { page() }
            let fit = max(1, Int((bottom - p.y - 14) / 16))
            let lines = min(fit, remaining)
            var x: CGFloat = 44
            for (i, col) in cols.enumerated() {
                if i == 0 && cursor >= col.count, let first = col.first {
                    p.draw(first, x, p.y + 6, 10, true, p.accent)
                }
                for (j, line) in col.dropFirst(cursor).prefix(lines).enumerated() {
                    p.draw(line, x, p.y + 6 + CGFloat(j) * 16, 10)
                }
                x += p.widths[i]
            }
            p.y += CGFloat(lines) * 16 + 14
            NSColor(white: 0.78, alpha: 1).setFill()
            NSRect(x: 38, y: p.y - 1, width: 519, height: 0.6).fill()
            cursor += lines
        }
    }
    func finish() {
        if count == 0 { paper.draw("当前范围暂无可输出内容", 44, paper.y + 12) }
        paper.ctx.endPDFPage()
        paper.ctx.closePDF()
    }
}
