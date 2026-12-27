import SwiftUI

extension WorkBlock {
    // The same production ID survives a move. Its view, however, now belongs
    // to a different lazy section and must not reuse that section's old row.
    var listAnchor: String { (day?.uuidString ?? "pending") + "/" + id.uuidString }
}

struct StripSummary {
    var number = "", light = "", set = "", title = "", location = ""
    var shots = "", people = "", duration = ""
    var details = "", priority = "", status = "", warning = ""
    var isLocked = false, isInternal = false
    var tint: Color {
        switch light {
        case "内 · 日": .teal
        case "外 · 日": .yellow
        case "内 · 夜": .purple
        case "外 · 夜": .blue
        default: .secondary
        }
    }
    func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return true }
        let fields = ["场号": number, "时段": light, "剧情场景": set, "拍摄地": location, "人物": people, "状态": status]
        if let colon = term.firstIndex(of: "："), let value = fields[String(term[..<colon])] {
            let find = term[term.index(after: colon)...]
            return value.components(separatedBy: "、").contains(String(find))
        }
        let search = [number, light, set, title, location, shots, people, details, priority, status, warning]
            .joined(separator: " ")
        return term.split(whereSeparator: \.isWhitespace).allSatisfy {
            search.localizedCaseInsensitiveContains(String($0))
        }
    }
}

struct StripSection: Identifiable {
    var day: Draft?
    var title: String
    var blocks: [WorkBlock]
    var all: [UUID]
    var timing: DayTiming
    var difference: Int
    var conflicts: Int
    var id: String { day?.id.uuidString ?? "pending" }
    var name: String {
        guard let day else { return title }
        let label = day.label
        let defaultDay = label.wholeMatch(of: /DAY [0-9]+/) != nil
        return [title, defaultDay ? "" : label, day.state.unit ?? ""].filter { !$0.isEmpty }.joined(
            separator: " · ")
    }
}

struct StripSource {
    var draft: UUID
    var name: String
    var number: String
    var row: Item
    var inScope: Bool
}

// The report and the screen share these resolved columns, filtering and order.
// Store indices per screen snapshot so dragging, hover and geometry updates do no work here.
struct StripScreen {
    let owner: UUID?
    var plan: ProductionPlan
    var sections: [StripSection] = []
    var sources: [UUID: StripSource] = [:]
    var scenes: [UUID: SequenceScene] = [:]
    var resources: [Resource]
    var issues: [UUID: [String]] = [:]
    var bySet: Bool { plan.filters?["strip.sort"] == "set" }
    var pendingFolded: Bool { plan.filters?["strip.fold"] == "1" }
    private(set) var total = 0, covered = 0, completed = 0, pending = 0, absent = 0, takes = 0
    private(set) var cards: [UUID: StripSummary] = [:]
    private(set) var visible: [UUID] = []
    private(set) var index: [UUID: WorkBlock] = [:]
    var days: [StripSection] { sections.filter { $0.day != nil } }
    var waiting: Int { sections.last?.all.count ?? 0 }
    func summary(_ block: WorkBlock) -> StripSummary { cards[block.id] ?? StripSummary() }

    init(book: Book, owner: UUID?) {
        self.owner = owner
        plan = book.production(owner)
        resources = book.resources(owner)
        let resourceNames = Dictionary(resources.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let setNames = Dictionary(plan.sets.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let scope = Set(book.boards(owner).map(\.id))
        var numbers: [UUID: String] = [:]
        var withShots = Set<UUID>()
        var sceneScope = Set<UUID>()
        var shotScope = Set<UUID>()
        var omitted = Set<UUID>()
        for d in book.group(.shots, owner) {
            let labels = ShotLabels(d)
            let include = scope.contains(d.id)
            for s in d.state.scenes {
                scenes[s.id] = s
                numbers[s.id] = d.sceneNumber(s.id)
                if include { sceneScope.insert(s.id) }
                if s.omitted == true { omitted.insert(s.id) }
            }
            for row in d.items {
                sources[row.id] = StripSource(
                    draft: d.id, name: d.label, number: labels[row.id], row: row, inScope: include)
                if include && row.info.omitted != true && row.info.scene.map(omitted.contains) != true {
                    shotScope.insert(row.id)
                    if let scene = row.info.scene { withShots.insert(scene) }
                }
            }
        }
        var planned = Set<UUID>()
        var done = Set<UUID>()
        var waiting = Set<UUID>()
        func join(_ strings: [String]) -> String {
            var seen = Set<String>()
            return strings.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: "、")
        }
        let days: [Draft?] = book.days(owner).map(Optional.some) + [nil]
        for (di, day) in days.enumerated() {
            let all = book.blocks(owner, day: day?.id)
            let diagnostics = day.map(book.issues) ?? []
            for (id, message) in diagnostics { issues[id, default: []].append(message) }
            let conflicts = diagnostics.filter {
                $0.1.contains("重叠") || $0.1.contains("锁") || $0.1.contains("冲突")
            }
            for block in all {
                index[block.id] = block
                let rows = block.rows
                let src = rows.compactMap { $0.source.flatMap { sources[$0] } }
                let sceneID = block.strip.scene ?? src.first?.row.info.scene
                let scene = sceneID.flatMap { scenes[$0] }
                var info = StripSummary()
                info.number = sceneID.flatMap { numbers[$0] } ?? ""
                if let scene {
                    let interior = scene.interior.replacingOccurrences(of: "景", with: "")
                    info.light = [interior, scene.period].filter { !$0.isEmpty }.joined(separator: " · ")
                    info.set = scene.setID.flatMap { setNames[$0] } ?? "待确认"
                }
                info.title =
                    [block.strip.title, rows.first?.text ?? "", src.first?.row.text ?? "", scene?.name ?? ""]
                    .first { !$0.isEmpty } ?? "未命名事项"
                info.location = join(
                    rows.map { row in
                        row.place.isEmpty ? (row.info.location.flatMap { resourceNames[$0] } ?? "") : row.place
                    })
                info.shots = join(src.map(\.number))
                let persons = rows.flatMap { $0.info.personnel } + (scene?.people ?? [])
                info.people = join(persons.compactMap { resourceNames[$0] })
                info.duration =
                    block.minutes.map { "\($0) 分" + (block.unknown > 0 ? " +" : "") }
                    ?? (rows.allSatisfy { $0.info.status == "取消" } ? "—" : "待定")
                let photographers = rows.flatMap { $0.info.photographers }.compactMap { resourceNames[$0] }
                info.details = join(
                    photographers + rows.map(\.text) + src.map { $0.row.text } + src.map(\.name)
                        + rows.map { $0.info.camera } + [scene?.name ?? "", scene?.info ?? ""])
                info.priority =
                    block.strip.priority.isEmpty ? join(src.map { $0.row["优先级"] }) : block.strip.priority
                info.status = join(rows.map { $0.info.status })
                info.isLocked = rows.contains { $0.info.locked }
                info.isInternal = rows.contains { $0.info.internalOnly == true }
                if scene?.omitted == true || src.contains(where: { $0.row.info.omitted == true }) {
                    info.warning = "已删减"
                } else if src.contains(where: { !$0.inScope })
                    || sceneID.map({ !sceneScope.contains($0) }) == true
                {
                    info.warning = "范围外"
                } else if src.isEmpty && sceneID.map(withShots.contains) == true
                    && rows.allSatisfy({ $0.source == nil })
                {
                    info.warning = "可补入镜头"
                } else if src.count != rows.compactMap(\.source).count {
                    info.warning = "核对来源"
                } else if rows.contains(where: { r in conflicts.contains { $0.0 == r.id } }) {
                    info.warning = "冲突"
                }
                cards[block.id] = info
                for r in rows where r.info.status != "取消" {
                    guard let id = r.source, shotScope.contains(id) else { continue }
                    if day == nil {
                        waiting.insert(id)
                    } else {
                        takes += 1
                        planned.insert(id)
                        if r.info.status == "已完成" { done.insert(id) }
                    }
                }
            }
            let title = day == nil ? "待排区" : String(format: "DAY %02d", di + 1)
            let changes = day.flatMap { d in d.currentNotice?.changes(book.noticeBase(d)).count } ?? 0
            sections.append(
                StripSection(
                    day: day, title: title, blocks: all, all: all.map(\.id),
                    timing: book.timing(owner, day: day?.id), difference: changes,
                    conflicts: Set(conflicts.map { $0.0 }).count))
        }
        total = shotScope.count
        covered = planned.count
        completed = done.count
        pending = waiting.subtracting(planned).count
        absent = shotScope.subtracting(planned.union(waiting)).count
        applyFilter()
    }

    mutating func applyFilter() {
        visible.removeAll(keepingCapacity: true)
        for i in sections.indices {
            let ids = sections[i].all
            var filtered = ids.compactMap { index[$0] }
            if !plan.query.isEmpty { filtered.removeAll { cards[$0.id]?.matches(plan.query) != true } }
            if bySet {
                filtered.sort {
                    (cards[$0.id]?.set ?? "").localizedStandardCompare(cards[$1.id]?.set ?? "")
                        == .orderedAscending
                }
            }
            sections[i].blocks = filtered
            if sections[i].day != nil || !pendingFolded { visible += filtered.map(\.id) }
        }
    }
}

// Keep a single view-local projection. Swift arrays share storage until edited.
// Selection, search and inspector toggles need no conflict or coverage recalculation.
@MainActor final class StripProjection {
    private var drafts: [Draft] = []
    private var data: ProductionPlan?
    private var current: StripScreen?

    func display(_ book: Book, owner: UUID?) -> StripScreen {
        let plan = book.production(owner)
        var content = plan
        content.focus = nil
        content.filters = nil
        content.query = ""
        if var screen = current, data == content, drafts == book.drafts,
            screen.resources == book.resources(owner)
        {
            let changed = plan.filters != screen.plan.filters || plan.query != screen.plan.query
            screen.plan = plan
            if changed { screen.applyFilter() }
            current = screen
            return screen
        }
        let fresh = StripScreen(book: book, owner: owner)
        drafts = book.drafts
        data = content
        current = fresh
        return fresh
    }
}
