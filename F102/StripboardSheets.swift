import SwiftUI

struct StripSheet: View {
    let a: StripActions
    let content: StripPanel.Content
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var minutes = ""
    @State private var start = ""
    @State private var date = ""
    @State private var unit = ""
    @State private var chosen: UUID?
    @State private var checked = Set<UUID>()
    @State private var internalOnly = false
    @State private var review: StripReview?
    @State private var issue = ""
    @State private var changed = false
    @State private var loaded = false
    @FocusState private var writing: Bool

    private var title: String {
        switch content {
        case .day(let draft, _, _): draft == nil ? "新建拍摄日" : "编辑拍摄日"
        case .remove: "删除拍摄日"
        case .work: "新建拍摄条"
        case .split: "拆分拍摄条"
        case .edit(_, let field): "编辑" + field.rawValue
        case .setup: "机位灯光图"
        case .review(let input): input.title
        }
    }

    var body: some View {
        if case .setup(let day, let row) = content {
            SetupChooser(draft: a.studio.binding(day), row: row)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Text(review?.title ?? title).font(.system(size: 19, weight: .semibold))
                if let review {
                    Text("核对变更后一次应用，按 ⌘Z 可整组撤销。").foregroundStyle(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(review.details.indices, id: \.self) { index in
                                let line = review.details[index]
                                Text(line).textSelection(.enabled).frame(
                                    maxWidth: .infinity, alignment: .leading
                                )
                                .fontWeight(line.hasPrefix("DAY ") ? .semibold : .regular)
                                .foregroundStyle(line.hasPrefix("⚠︎") ? Color.orange : Color.primary)
                            }
                        }
                    }.frame(height: min(286, CGFloat(max(3, review.details.count)) * 40))
                } else {
                    inputs
                }
                if !issue.isEmpty {
                    Label(issue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Divider()
                HStack {
                    if review != nil && canGoBack {
                        Button("返回修改") {
                            review = nil
                            issue = ""
                        }
                    }
                    Spacer()
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(review != nil ? "确认应用" : "继续") { submit() }
                        .keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 470).onAppear { if !loaded { load() } }
        }
    }

    private var canGoBack: Bool {
        if case .review = content { return false }
        return true
    }

    @ViewBuilder private var inputs: some View {
        switch content {
        case .day(_, let before, let tail):
            if let next = a.screen.days.first(where: { $0.day?.id == before }) {
                Text("插入到 \(next.title) 之前，原拍摄日期保持不变。")
            }
            if !tail.isEmpty { Text("移动 \(tail.count) 条到新拍摄日，共用布置将按来源复制。") }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("名称")
                    TextField("自动使用 DAY 编号", text: $text).focused($writing)
                }
                GridRow {
                    Text("日期")
                    TextField("2027-01-12 或待定", text: $date)
                }
                GridRow {
                    Text("组名")
                    TextField("可选", text: $unit)
                }
                GridRow {
                    Text("开工时间")
                    TextField("08:30", text: $start).monospacedDigit()
                }
            }
            Text("填写开工时间后推算未锁定事项。保留人工时间与已完成记录。").foregroundStyle(.secondary)
        case .remove(let day):
            Text(
                "「\(day.label)」有 \(day.items.count) 次排拍、\(day.state.setups.count) 张布置和 \(day.state.notices.count) 版通告。"
            )
            if !day.items.isEmpty { destination(excluding: day.id) }
            Text("拍摄条随明细整体移动，通告历史单独保留。遇到锁定或已完成记录将停止删除。")
                .foregroundStyle(.secondary)
        case .work:
            HStack {
                Menu("类型") {
                    ForEach(["采访", "现场观察", "空镜", "布光", "午餐", "转场", "休息", "自由事项"], id: \.self) { label in
                        Button(label) { text = label }
                    }
                }.fixedSize()
                TextField("事项名称", text: $text).focused($writing)
            }
            destination()
            LabeledContent("预计耗时") { TextField("分钟 · 可留空", text: $minutes) }
            Toggle("仅内部使用，不进入通告", isOn: $internalOnly)
        case .split(let block):
            Text("选中要移至第二条的镜头。保留排拍编号、执行状态和机位灯光图。").foregroundStyle(.secondary)
            List(block.rows) { row in
                Toggle(a.studio.book.event(row), isOn: membership(row.id)).help(a.studio.book.event(row))
            }.frame(height: 144)
            if let estimate = block.strip.estimate {
                HStack {
                    Text("第一条")
                    TextField("分钟", text: $minutes).frame(width: 74).focused($writing)
                    Text("第二条 " + (Int(minutes).map { "\(estimate - $0) 分钟" } ?? "待分配"))
                    Spacer()
                    Text("合计 \(estimate) 分钟")
                }.monospacedDigit()
            } else {
                let first = block.rows.filter { !checked.contains($0.id) && $0.info.status != "取消" }
                let second = block.rows.filter { checked.contains($0.id) && $0.info.status != "取消" }
                Text("第一条 \(known(first))　第二条 \(known(second))").monospacedDigit()
            }
        case .edit(let blocks, let field):
            editor(blocks, field)
        case .review, .setup: EmptyView()
        }
    }

    private func known(_ rows: [Item]) -> String {
        let lengths = rows.compactMap(\.detailMinutes)
        let text = "\(lengths.reduce(0,+)) 分钟"
        return text + (rows.count > lengths.count ? " + \(rows.count - lengths.count) 待定" : "")
    }

    @ViewBuilder private func editor(_ blocks: [WorkBlock], _ field: StripField) -> some View {
        let rows = blocks.flatMap(\.rows)
        Text("已选 \(blocks.count) 条 · \(rows.count) 项执行明细").foregroundStyle(.secondary)
        switch field {
        case .place:
            Picker("项目地点", selection: $chosen) {
                Text("手填或待确认").tag(UUID?.none)
                ForEach(a.screen.resources.filter { $0.kind == "地点" }) { resource in
                    Text(resource.name + " · " + (resource.address ?? String(resource.id.uuidString.prefix(5))))
                        .tag(Optional(resource.id))
                }
            }
            if chosen == nil { TextField("手填拍摄地", text: $text).focused($writing) }
            Text("只修改所选执行记录，剧情场景与地址资料保留。").foregroundStyle(.secondary)
        case .people, .photographers:
            let type = field == .people ? "人物" : "成员"
            let resources = a.screen.resources.filter { $0.kind == type }
            Text("以选中\(type)替换所选记录的\(field.rawValue)，清空勾选可解除关联。")
            List(resources) { resource in
                Toggle(resource.name, isOn: membership(resource.id))
            }.frame(height: 142)
            TextField("新建\(type)并关联（可选）", text: $text).focused($writing)
        case .estimate:
            TextField("每条分钟数 · 留空改用执行明细", text: $minutes).focused($writing)
            Text("当前明细已知 \(known(rows.filter { $0.info.status != "取消" }))。设置后每条只计一次整条耗时，明细数值保留，不自动均分。")
                .foregroundStyle(.secondary)
        case .start:
            TextField("09:10 或 次日00:20", text: $text).focused($writing)
            Text("设置首项的手工时间锚点。留空恢复顺序推算，原手工区间保留其时长。").foregroundStyle(.secondary)
        case .note:
            TextField("内部备注", text: $text, axis: .vertical).lineLimit(3...8).focused($writing)
            Text("备注不会带入通告或排期表。").foregroundStyle(.secondary)
        case .camera, .title:
            TextField(field.rawValue, text: $text, axis: .vertical).lineLimit(1...5).focused($writing)
        }
        if rows.count > 1 {
            Text("混合值按此次填写统一替换，其他字段保持不变。").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func membership(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { checked.contains(id) },
            set: { on in
                if on { checked.insert(id) } else { checked.remove(id) }
                changed = true
            })
    }

    private func destination(excluding: UUID? = nil) -> some View {
        Picker("安排至", selection: $chosen) {
            Text("待排区").tag(UUID?.none)
            ForEach(a.screen.days.filter { $0.day?.id != excluding }) { section in
                Text(section.name + "　" + (section.day?.date ?? "")).tag(section.day?.id)
            }
        }
    }

    private func load() {
        loaded = true
        switch content {
        case .work(let day, let name):
            chosen = day
            text = name == "自由事项" ? "" : name
        case .day(let day, _, _):
            text = day?.title ?? ""
            start = day?.state.startTime ?? ""
            unit = day?.state.unit ?? ""
            date = day?.date ?? ""
        case .review(let input): review = input
        case .split(let block): checked = Set(block.rows.suffix(1).map(\.id))
        case .edit(let blocks, let field):
            let rows = blocks.flatMap(\.rows)
            switch field {
            case .title: text = a.screen.summary(blocks[0]).title
            case .camera: text = common(rows.map { $0.info.camera }) ?? ""
            case .note: text = common(rows.map(\.note)) ?? ""
            case .start: text = rows.first?.startMinute.map(ShootClock.format) ?? ""
            case .estimate: minutes = common(blocks.map { $0.minutes.map(String.init) ?? "" }) ?? ""
            case .place:
                chosen = common(rows.map { $0.info.location }) ?? nil
                if chosen == nil { text = common(rows.map(\.place)) ?? "" }
            case .people, .photographers:
                checked = Set(
                    common(rows.map { field == .people ? $0.info.personnel : $0.info.photographers }) ?? [])
            }
        case .remove, .setup: break
        }
        writing = review == nil
    }

    private func common<T: Hashable>(_ values: [T]) -> T? {
        Set(values).count == 1 ? values.first : nil
    }

    private func length() throws -> Int? {
        guard !minutes.isEmpty else { return nil }
        guard let n = ShootClock.duration(Int(minutes)) else { throw Problem("请输入 1–1440 的整数分钟数，或留空。") }
        return n
    }

    private func submit() {
        do {
            issue = ""
            if let review {
                try a.accept(review)
                dismiss()
                return
            }
            let result = try candidate()
            if result.requiresReview && result.old != result.next {
                review = result
            } else {
                try a.accept(result)
                dismiss()
            }
        } catch { issue = error.localizedDescription }
    }

    private func candidate() throws -> StripReview {
        let owner = a.owner
        switch content {
        case .day(let day, let before, let tail):
            if !start.isEmpty, ShootClock.parse(start) == nil { throw Problem("请按 08:30 格式输入开工时间。") }
            return try a.prepare(title, confirm: !tail.isEmpty, reveal: tail.first) { book in
                var d = day ?? Draft(kind: .plan, project: book.project(owner)?.name ?? "")
                d.state.owner = owner
                d.title = text.isEmpty ? String(format: "DAY %02d", book.days(owner).count + 1) : text
                d.date = date
                d.state.unit = unit
                d.state.startTime = start.isEmpty ? nil : start
                if let i = book.drafts.firstIndex(where: { $0.id == d.id }) {
                    book.drafts[i] = d
                } else {
                    book.registerDay(d)
                    book.drafts.append(d)
                    if let before { try book.reorderDay(d.id, before: before) }
                }
                if let lead = tail.first {
                    try book.moveStrips(owner, ids: Set(tail), to: d.id)
                    book.rememberStrip(owner, lead)
                }
                if !start.isEmpty || day?.state.startTime?.isEmpty == false { try book.calculateDay(d.id) }
            }
        case .remove(let day):
            return try a.prepare(
                title, details: ["删除「\(day.label)」并转移 \(day.items.count) 项安排，保留通告快照。"], confirm: true
            ) {
                try $0.removeDay(day.id, to: chosen)
            }
        case .work:
            let minutes = try length()
            let result = try a.prepare(title) { book in
                let id = try book.addWork(owner, title: text, minutes: minutes, to: chosen)
                if internalOnly {
                    try book.editStrips(owner, ids: [id]) { _, rows in rows[0].info.internalOnly = true }
                }
                var p = book.production(owner)
                p.focus = id
                p.query = ""
                if chosen == nil { p.filters?["strip.fold"] = nil }
                book.setProduction(p)
            }
            return StripReview(
                title: result.title, details: result.details, old: result.old, next: result.next,
                reveal: result.next.production(owner).focus, requiresReview: result.requiresReview)
        case .split(let block):
            let first = try length()
            let details = ["共 \(block.rows.count) 项，\(checked.count) 项拆到第二条。"]
            return try a.prepare(title, details: details, confirm: true) {
                try $0.splitStrip(owner, id: block.id, rows: checked, firstMinutes: first)
            }
        case .edit(let blocks, let field):
            return try edit(blocks, field)
        case .review(let input): return input
        case .setup: throw Problem("请从布置编辑器保存。")
        }
    }

    private func edit(_ blocks: [WorkBlock], _ field: StripField) throws -> StripReview {
        let owner = a.owner
        let ids = Set(blocks.map(\.id))
        let minutes = try length()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if field == .title && value.isEmpty { throw Problem("请填写拍摄内容。") }
        if field == .start && !value.isEmpty && ShootClock.parse(value) == nil {
            throw Problem("请按 09:10 或 次日00:20 格式输入。")
        }
        var details = ["\(field.rawValue) · 影响 \(blocks.count) 条、\(blocks.flatMap(\.rows).count) 项。"]
        if field == .estimate {
            for block in blocks {
                let detail = known(block.activeRows)
                let target = minutes.map { "整条 \($0) 分钟" } ?? "按明细合计"
                details.append(
                    "\(a.screen.summary(block).title) · \(a.screen.summary(block).duration) → \(target)，原明细 \(detail)"
                )
            }
        }
        if [.camera, .place, .note].contains(field) && value.isEmpty && chosen == nil {
            details.append("清空所选记录的“\(field.rawValue)”。")
        }
        let confirm = blocks.flatMap(\.rows).count > 1 || field == .estimate || field == .start
        return try a.prepare(title, details: details, confirm: confirm) { book in
            var people = checked.sorted(by: { $0.uuidString < $1.uuidString })
            if field == .people || field == .photographers {
                if !value.isEmpty {
                    let resource = Resource(kind: field == .people ? "人物" : "成员", name: value)
                    if let owner, let i = book.prefs.projects.firstIndex(where: { $0.id == owner }) {
                        book.prefs.projects[i].resources.append(resource)
                    } else if owner == nil {
                        var p = book.production(nil)
                        p.localResources = (p.localResources ?? []) + [resource]
                        book.setProduction(p)
                    } else {
                        throw Problem("项目不存在。")
                    }
                    people.append(resource.id)
                } else if !changed && checked.isEmpty {
                    throw Problem("请勾选人物、成员或输入名称。")
                }
            }
            let location = chosen.flatMap { id in book.resources(owner).first { $0.id == id } }
            try book.editStrips(owner, ids: ids) { strip, rows in
                switch field {
                case .title:
                    strip.title = value
                    if rows.count == 1 && rows[0].source == nil { rows[0].text = value }
                case .estimate: strip.estimate = minutes
                case .start:
                    if rows[0].info.calculated != true, let range = rows[0].manualRange {
                        rows[0].info.minutes = range.count
                    }
                    rows[0].time = value
                    rows[0].info.calculated = false
                case .place, .people, .photographers, .camera, .note:
                    for i in rows.indices {
                        switch field {
                        case .place:
                            rows[i].info.location = location?.id
                            rows[i].place = location?.name ?? value
                        case .people: rows[i].info.personnel = people
                        case .photographers: rows[i].info.photographers = people
                        case .camera: rows[i].info.camera = value
                        case .note: rows[i].note = text
                        default: break
                        }
                    }
                }
            }
        }
    }
}
