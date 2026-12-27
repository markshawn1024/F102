import SwiftUI

typealias DayOperation = (inout Book, [UUID: Int]) throws -> Void
struct DayReview: Identifiable {
    let id = UUID()
    let title: String
    let original: Book
    let owner: UUID?
    let operation: DayOperation
    func candidate(_ times: [UUID: Int]) throws -> Book {
        var next = original
        try operation(&next, times)
        return next
    }
}
struct DayReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var studio: Studio
    let review: DayReview
    @State private var next: Book?
    @State private var allocation: [UUID: String] = [:]
    @State private var blocks: [WorkBlock] = []
    @State private var issue = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: review.title)
            if !blocks.isEmpty {
                DayAllocations(book: review.original, blocks: blocks, values: $allocation)
                    .onChange(of: allocation) { _, _ in
                        next = nil
                        issue = ""
                    }
            }
            if let next {
                DayPreview(old: review.original, next: next, owner: review.owner)
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(next == nil ? "预览" : "确认调整") {
                    if let next {
                        guard studio.book == review.original else {
                            issue = "计划已变更，请取消并重新操作。"
                            return
                        }
                        if studio.perform({ $0 = next }) { dismiss() }
                    } else {
                        prepare()
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 568).onAppear { prepare() }
    }
    private func prepare() {
        do {
            issue = ""
            next = try review.candidate(allocation.compactMapValues(Int.init))
        } catch let needs as SplitAllocation {
            if !blocks.isEmpty { issue = "请为每条有效明细填写分钟数。" }
            blocks = needs.blocks
        } catch { issue = error.localizedDescription }
    }
}

private struct DayAllocations: View {
    let book: Book, blocks: [WorkBlock]
    @Binding var values: [UUID: String]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(blocks) { block in
                    let amount = block.activeRows.compactMap {
                        ShootClock.duration(values[$0.id].flatMap(Int.init))
                    }.reduce(0, +)
                    Text("分配「\(block.strip.title)」整条估算 · \(amount) / \(block.strip.estimate ?? 0) 分钟").font(
                        .headline)
                    ForEach(block.activeRows) { r in
                        HStack {
                            Text(book.event(r)).lineLimit(2).help(book.event(r))
                            Spacer()
                            TextField(
                                "分钟", text: Binding(get: { values[r.id] ?? "" }, set: { values[r.id] = $0 })
                            ).frame(width: 64).monospacedDigit()
                        }
                    }
                }
            }.padding(2)
        }.frame(height: min(180, CGFloat(blocks.flatMap(\.activeRows).count * 42 + blocks.count * 36)))
    }
}

private struct DayPreview: View {
    let old: Book, next: Book, owner: UUID?
    var body: some View {
        let changes = next.scheduleChanges(from: old, owner: owner)
        let affected = next.days(owner).filter { !old.drafts.contains($0) }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(affected) { d in
                    let t = next.timing(owner, day: d.id)
                    Text(next.dayDisplay(d) + " · \(t.minutes) 分钟 · " + (t.end.isEmpty ? "结束待定" : "至 " + t.end))
                        .font(
                            .headline)
                    Text("日程占用 \(t.occupied) 分钟 · \(t.unknown) 项时长待定").foregroundStyle(.secondary)
                    ForEach(next.conflicts(d).filter { !$0.accepted }) { conflict in
                        Text(conflict.message).foregroundStyle(.orange)
                    }
                    ForEach(next.issues(d).filter { $0.1.contains("次日") }, id: \.0) { _, problem in
                        Text(problem).foregroundStyle(.orange)
                    }
                }
                Divider()
                if changes.isEmpty { Text("现有时段保持不变。").foregroundStyle(.secondary) }
                ForEach(changes.indices, id: \.self) { i in
                    Text(changes[i]).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).monospacedDigit()
        }.frame(height: min(175, CGFloat(changes.count * 38 + 95)))
    }
}

struct DayTimeEditor: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let day: Draft, row: Item, original: Book
    @State private var time = ""
    @State private var minutes = ""
    @State private var allocation: [UUID: String] = [:]
    @State private var issue = ""
    @State private var next: Book?
    @State private var auto = false
    @State private var allocates = false
    private var block: WorkBlock? { original.blocks(day.owner, day: day.id).first { $0.id == row.stripID } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeading(title: "时段与拍摄耗时")
            Text(original.event(row)).lineLimit(2).help(original.event(row))
            if row.info.locked {
                Text("该时段已锁定，请先在执行详情中解锁。").foregroundStyle(.orange)
            } else {
                Toggle("按顺序推算开始时间", isOn: $auto)
                if !auto {
                    TextField("开始或手填时段", text: $time)
                    Text("可填 09:10、09:10–09:30 或 23:30–次日00:20。手填区间以起止时间为准。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let block, block.rows.count > 1, let estimate = block.strip.estimate {
                    Toggle("将整条 \(estimate) 分钟分配到明细", isOn: $allocates)
                    if allocates {
                        DayAllocations(book: original, blocks: [block], values: $allocation)
                    } else {
                        Text("保留整条估算。开始时间只作用于首项。").font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    HStack {
                        Text("拍摄分钟")
                        TextField("待定", text: $minutes).frame(width: 80)
                        Text("留空表示时长待定").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let next { DayPreview(old: original, next: next, owner: day.owner) }
            if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if !row.info.locked {
                    Button(next == nil ? "预览" : "确认调整") {
                        if let next {
                            guard studio.book == original else {
                                issue = "计划已变动，请取消后重试。"
                                return
                            }
                            if studio.perform({ $0 = next }) { dismiss() }
                        } else {
                            prepare()
                        }
                    }.keyboardShortcut(.defaultAction)
                }
            }
        }.textFieldStyle(.roundedBorder).padding(20).frame(width: 548)
            .onAppear {
                time = row.time
                auto = row.info.calculated == true || row.time.isEmpty
                minutes = (block?.strip.estimate ?? row.detailMinutes).map(String.init) ?? ""
            }
            .onChange(of: [time, minutes, String(auto), String(allocates)]) { _, _ in
                next = nil
                issue = ""
            }
            .onChange(of: allocation) { _, _ in
                next = nil
                issue = ""
            }
    }
    private func prepare() {
        do {
            issue = ""
            var book = original
            guard let block else { throw Problem("拍摄条已变动。") }
            let text = auto ? "" : time.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, Item(time: text).interval == nil {
                throw Problem("时间格式有误。跨午夜时请在结束时间前填写「次日」。")
            }
            let inGroup = block.rows.count > 1 && block.strip.estimate != nil
            if inGroup && !allocates && !auto && block.activeRows.first?.id != row.id {
                throw Problem("请先把整条用时分配到明细，再单独安排此项。")
            }
            if !inGroup || allocates {
                let length = Item(time: text).manualRange?.count ?? Int(minutes)
                if !inGroup && !minutes.isEmpty && length == nil { throw Problem("分钟数须为正整数。") }
                try book.setDetailMinutes(
                    day.id, id: row.id, minutes: length, allocations: allocation.compactMapValues(Int.init))
            }
            if inGroup && !allocates, let span = Item(time: text).manualRange,
                span.count != block.strip.estimate
            {
                throw Problem("手填区间与整条估算不同，请先修改整条耗时或分配到明细。")
            }
            if inGroup && allocates, let span = Item(time: text).manualRange,
                span.count != allocation[row.id].flatMap(Int.init)
            {
                throw Problem("所填时段与分配的明细工时不符。")
            }
            guard let i = book.drafts.firstIndex(where: { $0.id == day.id }),
                let j = book.drafts[i].items.firstIndex(where: { $0.id == row.id })
            else { throw Problem("该安排已移除。") }
            book.drafts[i].items[j].time = text
            book.drafts[i].items[j].info.calculated = auto
            book.drafts[i].items[j].info.overlapKeys = nil
            try book.calculateDay(day.id)
            next = book
        } catch is SplitAllocation { issue = "请填写分配的分钟数。" } catch { issue = error.localizedDescription }
    }
}

struct DayChecks: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let draft: Draft, shots: [Item]
    let locate: (UUID) -> Void
    var body: some View {
        let d = studio.book.drafts.first(where: { $0.id == draft.id }) ?? draft
        let issues = studio.book.issues(d).filter { !$0.1.contains("重叠") }
        let overlaps = studio.book.conflicts(d)
        let required = shots.filter { $0["优先级"] == "必拍" && studio.book.activeUses($0.id).isEmpty }
        VStack(alignment: .leading, spacing: 14) {
            SheetHeading(title: "本地检查 · " + studio.book.dayDisplay(d))
            List {
                ForEach(overlaps) { pair in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(pair.message).foregroundStyle(pair.accepted ? Color.secondary : .orange)
                            Spacer()
                            Button(pair.accepted ? "撤销并行" : "接受本次并行") {
                                studio.perform {
                                    try $0.acceptParallel(d.id, conflict: pair.id, accept: !pair.accepted)
                                }
                            }
                        }
                        ForEach([pair.first, pair.second], id: \.self) { id in
                            if let r = d.items.first(where: { $0.id == id }) {
                                Button(studio.book.event(r)) { locate(r.id) }.buttonStyle(.link)
                            }
                        }
                    }
                }
                ForEach(issues.indices, id: \.self) { i in
                    if let r = d.items.first(where: { $0.id == issues[i].0 }) {
                        Button(issues[i].1 + " · " + studio.book.event(r)) { locate(r.id) }.buttonStyle(.link)
                    }
                }
                ForEach(required) { shot in
                    Button("未排必拍 · 点击追加　" + studio.book.shotName(shot.id)) {
                        if studio.perform({ try $0.schedule(d.owner, shots: [shot.id], scene: nil, to: d.id) })
                        {
                            dismiss()
                        }
                    }
                }
                if issues.isEmpty && overlaps.isEmpty && required.isEmpty {
                    Label("未发现需要处理的时段或安排", systemImage: "checkmark.circle")
                }
            }
            Text("单个时间只用于检查，不计作一分钟。调整时间、人员或机号后需重新核对并行。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 580, height: 422)
    }
}
