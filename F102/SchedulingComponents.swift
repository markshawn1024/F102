import SwiftUI

struct DayProjection {
    let timeline: DayTiming
    var blocks: [UUID: WorkBlock] = [:]
    var sources: [UUID: (draft: UUID, number: String, text: String)] = [:]
    var problems: [UUID: [String]] = [:]
    var setupNames: [UUID: String] = [:]
    init(_ book: Book, day: Draft) {
        let work = book.blocks(day.owner, day: day.id)
        timeline = DayTiming(blocks: work, start: day.state.startTime)
        for block in work { blocks[block.id] = block }
        for source in book.group(.shots, day.owner) {
            let labels = ShotLabels(source)
            for item in source.items { sources[item.id] = (source.id, labels[item.id], item.text) }
        }
        for (id, message) in book.issues(day) { problems[id, default: []].append(message) }
        for setup in day.state.setups { setupNames[setup.id] = setup.name }
    }
    func subject(_ row: Item) -> String {
        let source = row.source.flatMap { sources[$0] }
        let label = source?.text ?? (row.source == nil ? "" : row.info.snapshot)
        let content = [label, row.text].filter { !$0.isEmpty }.joined(separator: " · ")
        return content.isEmpty ? "未命名安排" : content
    }
    func length(_ row: Item) -> String {
        if row.info.status == "取消" { return "—" }
        if let block = blocks[row.stripID], let estimate = block.strip.estimate {
            if block.rows.count == 1 { return "\(estimate) 分" }
            return row.id == block.activeRows.first?.id ? "共 \(estimate) 分" : "待分配"
        }
        if let m = row.detailMinutes { return "\(m) 分" }
        return "待定"
    }
}

private struct DayGrid: View {
    let width: CGFloat
    var row: Item?
    var info: DayProjection?
    var time: (() -> Void)?
    var setup: (() -> Void)?
    var narrow: Bool { width < 615 }
    var tiny: Bool { width < 460 }
    var body: some View {
        HStack(spacing: narrow ? 6 : 8) {
            if let row, let info {
                Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .medium))
                    .frame(width: 16, height: 36).contentShape(Rectangle())
                    .foregroundStyle(.secondary).draggable(row.id.uuidString)
                    .accessibilityLabel("拖动执行明细").help("拖动调整执行顺序")
                Button {
                    time?()
                } label: {
                    let value =
                        row.time.isEmpty
                        ? (info.blocks[row.stripID]?.strip.estimate == nil ? "时段待定" : "随整条") : row.time
                    VStack(alignment: .leading, spacing: 2) {
                        Text(value).font(.system(size: 12, weight: .medium)).lineLimit(1).help(value)
                        HStack(spacing: 3) {
                            if row.info.locked { Image(systemName: "lock.fill").help("已锁定") }
                            Text(info.length(row))
                            if row.info.internalOnly == true { Text("内部") }
                        }.font(.caption).foregroundStyle(.secondary)
                    }.frame(width: narrow ? 91 : 112, alignment: .leading)
                }.buttonStyle(.plain).help("编辑时段与时长")
                let code =
                    row.source.flatMap { info.sources[$0]?.number }
                    ?? (info.blocks[row.stripID]?.strip.scene == nil ? "事项" : "整场")
                cell(code, width: narrow ? 42 : 58).fontWeight(.medium)
                let subject = info.subject(row)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if let problem = info.problems[row.id]?.first {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(problem)
                        }
                        Text(subject).lineLimit(1).help(subject)
                    }
                    let sub = [narrow ? row.place : "", tiny ? row.info.camera : ""].filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    if !sub.isEmpty {
                        Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(sub)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !narrow { cell(row.place, width: width > 820 ? 138 : 98) }
                if !tiny { cell(row.info.camera, width: narrow ? 41 : 55) }
                cell(row.info.status, width: 43).foregroundStyle(
                    row.info.status == "已完成" ? Color.green : Color.secondary)
                let title = row.info.setup.flatMap { info.setupNames[$0] }
                Button {
                    setup?()
                } label: {
                    Label(title ?? "机位灯光图", systemImage: title == nil ? "plus" : "square.3.layers.3d")
                        .labelStyle(.iconOnly).frame(width: 28, height: 28)
                        .foregroundStyle(title == nil ? Color.secondary : Color.accentColor)
                }.buttonStyle(.borderless).help(title ?? "机位灯光图")
            } else {
                Color.clear.frame(width: 16, height: 1)
                cell("时段 / 时长", width: narrow ? 91 : 112)
                cell("场镜号", width: narrow ? 42 : 58)
                Text(narrow ? "内容 / 地点" : "拍摄内容").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if !narrow { cell("拍摄地", width: width > 820 ? 138 : 98) }
                if !tiny { cell("机号", width: narrow ? 41 : 55) }
                cell("状态", width: 43)
                Text("布置").frame(width: 28)
            }
        }.monospacedDigit().padding(.horizontal, narrow ? 8 : 12)
    }
    func cell(_ text: String, width: CGFloat) -> some View {
        Text(text.isEmpty ? "—" : text).lineLimit(1).truncationMode(.middle).help(text)
            .frame(width: width, alignment: .leading)
    }
}
struct DayHeader: View {
    let width: CGFloat
    var body: some View {
        DayGrid(width: width).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .frame(height: 28).background(Color(nsColor: .windowBackgroundColor))
    }
}
struct DaySummaryRow: View {
    let row: Item
    let width: CGFloat
    let selected: Bool
    let details: DayProjection
    let openTime, setup: () -> Void
    @State private var hovering = false
    var body: some View {
        DayGrid(width: width, row: row, info: details, time: openTime, setup: setup)
            .font(.system(size: 13)).frame(height: 48)
            .foregroundStyle(row.info.status == "取消" ? Color.secondary : Color.primary)
            .strikethrough(row.info.status == "取消")
            .background(
                selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(hovering ? 0.045 : 0)
            )
            .overlay(alignment: .leading) {
                if selected { Rectangle().fill(Color.accentColor).frame(width: 3) }
            }
            .overlay(alignment: .bottom) { Divider() }
            .onHover { hovering = $0 }
    }
}

struct DayInspector: View {
    @EnvironmentObject private var studio: Studio
    @Binding var draft: Draft
    @Binding var item: Item
    let projection: DayProjection
    let time, setup, board, checks: () -> Void
    let repeatOn: (UUID?) -> Void
    let remove: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("执行详情").font(.headline)
                    Spacer()
                    Button("排期板", systemImage: "arrow.up.right") { board() }.buttonStyle(.link)
                }
                if let id = item.source, let source = projection.sources[id] {
                    Button(source.number + " · " + source.text) { studio.jump(source.draft, id) }
                        .buttonStyle(.link).multilineTextAlignment(.leading).fixedSize(
                            horizontal: false, vertical: true)
                }
                TextField(item.source == nil ? "事项" : "补充说明", text: $item.text, axis: .vertical).lineLimit(
                    1...5)
                HStack {
                    Text("时段").foregroundStyle(.secondary)
                    Spacer()
                    Button(item.time.isEmpty ? "待定" : item.time) { time() }.buttonStyle(.link).monospacedDigit()
                }
                HStack {
                    Text("耗时").foregroundStyle(.secondary)
                    Spacer()
                    Button(projection.length(item)) { time() }.buttonStyle(.link).monospacedDigit()
                    Button(
                        item.info.locked ? "解锁" : "锁定",
                        systemImage: item.info.locked ? "lock.fill" : "lock.open"
                    ) {
                        item.info.locked.toggle()
                    }.labelStyle(.iconOnly).buttonStyle(.borderless).help("锁定或解锁此时段")
                }
                if let problem = projection.problems[item.id]?.first {
                    Button(problem, systemImage: "exclamationmark.triangle") { checks() }
                        .buttonStyle(.link).foregroundStyle(.orange).font(.callout)
                }
                Divider()
                HStack {
                    Text("状态").foregroundStyle(.secondary)
                    ChoiceCell(key: "执行状态", value: $item.info.status)
                    Text("机号").foregroundStyle(.secondary)
                    ChoiceCell(key: "机号", value: $item.info.camera)
                }
                TextField(
                    "实际拍摄地",
                    text: Binding(
                        get: { item.place },
                        set: { value in
                            var updated = item
                            updated.info.location = nil
                            updated.place = value
                            item = updated
                        }), axis: .vertical)
                if draft.owner != nil {
                    HStack {
                        Text("地点").foregroundStyle(.secondary)
                        ResourcePicker(
                            owner: draft.owner, kind: "地点",
                            ids: Binding(
                                get: { [item.info.location].compactMap { $0 } },
                                set: { ids in
                                    var updated = item
                                    updated.info.location = ids.first
                                    updated.place =
                                        studio.book.resources(draft.owner).first { $0.id == ids.first }?.name
                                        ?? ""
                                    item = updated
                                }), single: true)
                    }
                    HStack {
                        Text("人物").foregroundStyle(.secondary)
                        ResourcePicker(owner: draft.owner, kind: "人物", ids: $item.info.personnel)
                    }
                    HStack {
                        Text("摄影师").foregroundStyle(.secondary)
                        ResourcePicker(owner: draft.owner, kind: "成员", ids: $item.info.photographers)
                    }
                }
                Button(
                    item.info.setup.flatMap { projection.setupNames[$0] } ?? "机位灯光图",
                    systemImage: "square.3.layers.3d"
                ) { setup() }
                Divider()
                TextField("内部备注 · 不进入通告", text: $item.note, axis: .vertical).lineLimit(2...12)
                Toggle(
                    "内部事项 · 不进入通告",
                    isOn: Binding(get: { item.info.internalOnly == true }, set: { item.info.internalOnly = $0 })
                )
                Menu("另排本项补拍") {
                    ForEach(studio.book.days(draft.owner)) { d in
                        Button(studio.book.dayDisplay(d)) { repeatOn(d.id) }
                    }
                    Button("新建拍摄日") { repeatOn(nil) }
                }
                Button("移除安排", role: .destructive) { remove() }.disabled(
                    item.info.locked || item.info.status == "已完成")
            }.frame(maxWidth: .infinity, alignment: .leading).textFieldStyle(.roundedBorder).padding(16)
        }
    }
}

struct DayShelf: View {
    @EnvironmentObject private var studio: Studio
    let day: Draft, boards: [Draft]
    let close: () -> Void
    let append: ([UUID]) -> Void
    @State private var search = ""
    @State private var checked = Set<UUID>()
    @State private var unplanned = false
    @State private var board: UUID?
    @State private var scene: UUID?
    var body: some View {
        let used = Dictionary(
            grouping: studio.book.days(day.owner).flatMap(\.items).filter { $0.info.status != "取消" },
            by: \.source)
        let visible = boards.filter { board == nil || $0.id == board }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("镜头库").font(.headline)
                Spacer()
                Button("执行详情") { close() }.buttonStyle(.link)
            }
            if boards.isEmpty {
                Text("制片统筹中尚未选定制作用稿。可先安排自由事项。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextField("搜索场镜号或描述", text: $search).textFieldStyle(.roundedBorder)
            Picker("来源稿", selection: $board) {
                Text("全部分镜").tag(UUID?.none)
                ForEach(boards) { d in Text(d.label).tag(Optional(d.id)) }
            }.labelsHidden().onChange(of: board) { _, _ in
                scene = nil
                checked = []
            }
            Picker("场次", selection: $scene) {
                Text("全部场次").tag(UUID?.none)
                ForEach(visible.flatMap { $0.state.scenes }.filter { $0.omitted != true }) { s in
                    Text(s.name).tag(Optional(s.id))
                }
            }.labelsHidden()
            HStack {
                Toggle("仅未排", isOn: $unplanned)
                Spacer()
                Button("追加 \(checked.count) 镜") {
                    append(visible.flatMap(\.availableShots).map(\.id).filter(checked.contains))
                    checked = []
                }.disabled(checked.isEmpty)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(visible) { d in
                        let labels = ShotLabels(d)
                        Text(d.label).font(.caption.bold()).foregroundStyle(.secondary)
                        ForEach(
                            d.availableShots.filter { item in
                                (scene == nil || item.info.scene == scene)
                                    && (!unplanned || used[item.id] == nil)
                                    && (search.isEmpty
                                        || (labels[item.id] + " " + item.text).localizedCaseInsensitiveContains(
                                            search))
                            }
                        ) { item in
                            HStack {
                                Toggle(
                                    "选择",
                                    isOn: Binding(
                                        get: { checked.contains(item.id) },
                                        set: {
                                            if $0 { checked.insert(item.id) } else { checked.remove(item.id) }
                                        })
                                ).labelsHidden()
                                Thumb(file: item.image).frame(width: 45, height: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(labels[item.id] + " · \(used[item.id]?.count ?? 0) 次").font(
                                        .callout.monospacedDigit())
                                    Text(item.text).lineLimit(2).help(item.text).font(.caption)
                                }
                                Spacer(minLength: 0)
                                Button("追加", systemImage: "plus") { append([item.id]) }.labelStyle(.iconOnly)
                                    .help("追加到当天")
                            }.contentShape(Rectangle()).draggable(item.id.uuidString)
                            Divider()
                        }
                    }
                }
            }
        }.padding(12)
    }
}
