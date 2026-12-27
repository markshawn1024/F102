import SwiftUI

@MainActor final class StripSelection: ObservableObject {
    @Published var selected: Set<UUID> = []
    @Published var panel: StripPanel?
    @Published var reveal: UUID?
    @Published var expanded: Set<UUID> = []
    let projection = StripProjection()
    var anchor: UUID?
    var clickFlags: NSEvent.ModifierFlags?
}

struct StripPanel: Identifiable {
    enum Content {
        case day(Draft?, before: UUID?, tail: [UUID])
        case work(day: UUID?, title: String)
        case remove(Draft)
        case split(WorkBlock)
        case edit([WorkBlock], StripField)
        case setup(Draft, Item)
        case review(StripReview)
    }
    let id = UUID()
    let content: Content
}

enum StripField: String {
    case title = "拍摄内容"
    case estimate = "预计耗时"
    case start = "开始时间"
    case camera = "机号"
    case note = "内部备注"
    case place = "实际拍摄地"
    case people = "人员"
    case photographers = "摄影师"
}

struct StripReview {
    let title: String
    let details: [String]
    let old: Book
    let next: Book
    let reveal: UUID?
    let requiresReview: Bool
}

extension Book {
    mutating func rememberStrip(_ owner: UUID?, _ id: UUID) {
        var p = production(owner)
        p.focus = id
        setProduction(p)
    }
}

// Commands operate on a value copy and reach the model in exactly one checkpoint.
// A sheet previews the very same copy, including newly allocated Setup and item IDs.
@MainActor struct StripActions {
    let studio: Studio
    let screen: StripScreen
    let ui: StripSelection
    var owner: UUID? { screen.owner }
    var selected: [WorkBlock] {
        screen.visible.compactMap { ui.selected.contains($0) ? screen.index[$0] : nil }
    }

    func show(_ content: StripPanel.Content) { ui.panel = StripPanel(content: content) }

    func update(_ edit: (inout ProductionPlan) -> Void) {
        var p = studio.book.production(owner)
        let previous = p
        edit(&p)
        if p != previous { studio.book.setProduction(p) }
    }

    func select(_ id: UUID, modifiers: NSEvent.ModifierFlags = []) {
        if modifiers.contains(.shift), let anchor = ui.anchor, let a = screen.visible.firstIndex(of: anchor),
            let b = screen.visible.firstIndex(of: id)
        {
            ui.selected = Set(screen.visible[min(a, b)...max(a, b)])
        } else if modifiers.contains(.command) {
            if !ui.selected.insert(id).inserted { ui.selected.remove(id) }
            ui.anchor = id
        } else {
            ui.selected = [id]
            ui.anchor = id
        }
        let focus = ui.selected.contains(id) ? id : screen.visible.first(where: ui.selected.contains)
        update { $0.focus = focus }
    }

    func go(_ day: Draft, item: UUID? = nil, notice: Bool = false) {
        studio.jump(day.id, item)
        if notice, let i = studio.book.current { studio.book.drafts[i].state.secondary = true }
    }

    func prepare(
        _ title: String, details: [String] = [], confirm: Bool = false, reveal: UUID? = nil,
        edit: (inout Book) throws -> Void
    ) throws -> StripReview {
        let old = studio.book
        var next = old
        try edit(&next)
        let times = next.scheduleChanges(from: old, owner: owner)
        let previous = Dictionary(uniqueKeysWithValues: old.days(owner).map { ($0.id, $0) })
        var summary = details
        var conflict = false
        for (i, day) in next.days(owner).enumerated() where previous[day.id] != day {
            let timing = next.timing(owner, day: day.id)
            var text = String(format: "DAY %02d", i + 1) + "　\(timing.minutes) 分钟"
            if timing.unknown > 0 { text += " · \(timing.unknown) 项待定" }
            if !timing.end.isEmpty { text += " · 预计 \(timing.end) 结束" }
            summary.append(text)
            let before = Set(previous[day.id].map { d in old.issues(d).map { $0.0.uuidString + $0.1 } } ?? [])
            for (id, note) in next.issues(day) where !before.contains(id.uuidString + note) {
                if note.contains("重叠") || note.contains("锁") || note.contains("冲突") || note.contains("次日") {
                    let row = day.items.first { $0.id == id }
                    summary.append("⚠︎ " + (row.map(next.event) ?? "") + " · " + note)
                    conflict = true
                }
            }
        }
        if !times.isEmpty { summary += ["时段变化 · \(times.count) 项"] + times }
        return StripReview(
            title: title, details: summary, old: old, next: next, reveal: reveal,
            requiresReview: confirm || !times.isEmpty || conflict)
    }

    func accept(_ review: StripReview) throws {
        guard studio.book == review.old else { throw Problem("计划在预览期间已改变，请取消后重新操作。") }
        guard studio.perform({ $0 = review.next }) else { throw Problem("工作库暂不可写，请核对保存状态。") }
        if let id = review.reveal {
            ui.selected = [id]
            ui.anchor = id
            ui.reveal = id
        }
    }

    func request(
        _ title: String, details: [String] = [], confirm: Bool = false, reveal: UUID? = nil,
        _ edit: (inout Book) throws -> Void
    ) {
        do {
            let review = try prepare(title, details: details, confirm: confirm, reveal: reveal, edit: edit)
            guard review.next != review.old else { return }
            if review.requiresReview { show(.review(review)) } else { try accept(review) }
        } catch { studio.error = error.localizedDescription }
    }

    func move(_ ids: Set<UUID>, _ day: UUID?, before: UUID? = nil, reveal: Bool = false) {
        let blocked = ids.compactMap { screen.index[$0] }.filter {
            $0.locked || ($0.day != day && $0.completed)
        }
        if !blocked.isEmpty {
            let names = blocked.prefix(5).map { screen.summary($0).title }.joined(separator: "、")
            let remaining = ids.count - blocked.count
            let hint = remaining > 0 ? "可另选其余 \(remaining) 条移动。" : ""
            studio.error = "本次未移动。\(blocked.count) 条时段已锁定或已完成（\(names)）。先解锁时段，已完成的请另排补拍。\(hint)"
            return
        }
        let lead = screen.visible.first(where: ids.contains)
        let label = screen.sections.first { $0.day?.id == day }?.name ?? "待排区"
        request("移动 \(ids.count) 条至\(label)", confirm: ids.count > 1, reveal: reveal ? lead : nil) { book in
            try book.moveStrips(owner, ids: ids, to: day, before: before)
            if let lead, book != studio.book {
                var p = book.production(owner)
                p.focus = lead
                if day == nil { p.filters?["strip.fold"] = nil }
                book.setProduction(p)
            }
        }
    }

    func step(_ blocks: [WorkBlock], by delta: Int) {
        guard let first = blocks.first, let last = blocks.last,
            blocks.allSatisfy({ $0.day == first.day }),
            let section = screen.sections.first(where: { $0.day?.id == first.day }),
            let left = section.all.firstIndex(of: first.id), let right = section.all.firstIndex(of: last.id)
        else {
            studio.error = "请在同一拍摄日中选择拍摄条，或使用「安排至」跨日移动。"
            return
        }
        guard delta < 0 ? left > 0 : right < section.all.count - 1 else { return }
        let slot = delta < 0 ? left - 1 : right + 2
        move(
            Set(blocks.map(\.id)), first.day, before: slot < section.all.count ? section.all[slot] : nil,
            reveal: true)
    }

    func repeatShoot(_ ids: Set<UUID>, _ day: UUID?) {
        request("另排 \(ids.count) 条补拍", details: ["保留原记录，补拍使用新排拍编号并从待拍开始。"], confirm: true) {
            try $0.repeatStrips(owner, ids: ids, to: day)
        }
    }

    func merge(_ blocks: [WorkBlock]) {
        let minutes = blocks.compactMap(\.minutes).reduce(0, +)
        let unknown = blocks.reduce(0) { $0 + $1.unknown }
        request(
            "合并 \(blocks.count) 条",
            details: ["保留 \(blocks.flatMap(\.rows).count) 条明细 · 已知 \(minutes) 分钟 · \(unknown) 项待定"],
            confirm: true, reveal: blocks.first?.id
        ) { book in
            try book.mergeStrips(owner, ids: Set(blocks.map(\.id)))
            if let first = blocks.first { book.rememberStrip(owner, first.id) }
        }
    }

    func edit(
        _ blocks: [WorkBlock], _ title: String, confirm: Bool = false,
        _ change: (inout Strip, inout [Item]) -> Void
    ) {
        let ids = Set(blocks.map(\.id))
        let affected = blocks.reduce(0) { $0 + $1.rows.count }
        request(title, details: ["影响 \(ids.count) 条、\(affected) 项执行明细。"], confirm: confirm || ids.count > 1) {
            try $0.editStrips(owner, ids: ids, edit: change)
        }
    }

    func adjustDay(_ section: StripSection, by delta: Int) {
        guard let day = section.day, let i = screen.days.firstIndex(where: { $0.id == section.id }) else {
            return
        }
        let slot = i + (delta < 0 ? -1 : 2)
        guard (0...screen.days.count).contains(slot) else { return }
        request("调整日序") {
            try $0.reorderDay(day.id, before: slot == screen.days.count ? nil : screen.days[slot].day?.id)
        }
    }

    func insertDay(_ block: WorkBlock) {
        guard let i = screen.days.firstIndex(where: { $0.day?.id == block.day }),
            let n = screen.days[i].all.firstIndex(of: block.id)
        else { return }
        let next = screen.days.dropFirst(i + 1).first?.day?.id
        show(.day(nil, before: next, tail: Array(screen.days[i].all[n...])))
    }
}
