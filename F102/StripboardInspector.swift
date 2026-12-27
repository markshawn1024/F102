import SwiftUI

struct StripInspector: View {
    let a: StripActions
    @ObservedObject var ui: StripSelection

    var body: some View {
        let blocks = a.selected
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(blocks.isEmpty ? "排期概览" : "拍摄条").font(.system(size: 14, weight: .semibold))
                Spacer()
                if !blocks.isEmpty {
                    Text("\(blocks.count) 条 · \(blocks.flatMap(\.rows).count) 项").font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Menu("更多操作", systemImage: "ellipsis.circle") { StripMenu(a: a, blocks: blocks) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().labelStyle(.iconOnly)
                        .help("调序、分日、拆条、合并和补拍")
                }
            }.padding(.horizontal, 16).frame(height: 42)
            Divider()
            ScrollView {
                if blocks.isEmpty {
                    overview
                } else {
                    StripProperties(a: a, blocks: blocks).id(blocks.map(\.id))
                }
            }
        }
    }

    private var overview: some View {
        let screen = a.screen
        return VStack(alignment: .leading, spacing: 14) {
            Text(a.studio.book.name(a.owner)).font(.system(size: 16, weight: .semibold))
            Text("制作用稿 \(a.studio.book.boards(a.owner).count) 份 · \(screen.days.count) 个拍摄日")
                .foregroundStyle(.secondary)
            ProgressView(value: Double(screen.covered), total: Double(max(1, screen.total)))
            LabeledContent("已覆盖镜头", value: "\(screen.covered) / \(screen.total)")
            LabeledContent("尚未建条", value: "\(screen.absent) 镜")
            LabeledContent("已建条待排", value: "\(screen.pending) 镜")
            LabeledContent("已完成", value: "\(screen.completed) 镜")
            Divider()
            ForEach(screen.days) { section in
                if let day = section.day {
                    Button {
                        a.go(day)
                    } label: {
                        HStack {
                            Text(section.name).lineLimit(1)
                            Spacer()
                            Text("\(section.timing.minutes) 分钟")
                            Image(systemName: "chevron.right").font(.system(size: 11))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(section.name + " · " + day.date)
                }
            }
            Divider()
            Text("在顺场表或分景表选择场镜，或用上方「新建」直接安排采访、布光等事项。")
            Text("选中拍摄条调整属性。拖到日头可移至当日末尾，拖回待排区可保留排拍记录。")
                .foregroundStyle(.secondary)
            Button("打开顺场表") { a.update { $0.view = .scenes } }
        }.font(.system(size: 13)).monospacedDigit().padding(16)
    }
}

private struct StripProperties: View {
    let a: StripActions
    let blocks: [WorkBlock]
    private var rows: [Item] { blocks.flatMap(\.rows) }
    private var section: StripSection? {
        guard Set(blocks.map(\.day)).count == 1 else { return nil }
        return a.screen.sections.first { $0.day?.id == blocks[0].day }
    }
    private var day: Draft? { section?.day }
    private var setups: [Setup] { day?.state.setups ?? a.screen.plan.setups }
    private var locked: Bool { rows.contains { $0.info.locked } }
    private var names: [UUID: String] {
        Dictionary(a.screen.resources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading
            if let day {
                Button("打开拍摄计划", systemImage: "calendar") { a.go(day, item: rows.first?.id) }
                    .buttonStyle(.link)
            }
            Divider()
            placement
            Divider()
            timing
            Divider()
            resources
            Divider()
            sources
        }.padding(.horizontal, 16).padding(.vertical, 12)
            .font(.system(size: 13)).monospacedDigit()
    }

    @ViewBuilder private var heading: some View {
        let info = a.screen.summary(blocks[0])
        if blocks.count == 1 {
            HStack(alignment: .top, spacing: 8) {
                Text(info.title).font(.system(size: 16, weight: .semibold)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("编辑标题", systemImage: "pencil") { a.show(.edit(blocks, .title)) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("编辑拍摄内容")
            }
            let scene = info.number.isEmpty ? "" : "第 \(info.number) 场"
            VStack(alignment: .leading, spacing: 3) {
                if !scene.isEmpty {
                    Text([scene, info.light, info.set].filter { !$0.isEmpty }.joined(separator: " · "))
                }
                Text(info.shots.isEmpty ? (scene.isEmpty ? "自由事项" : "镜头待细化") : info.shots)
            }.font(.system(size: 12)).foregroundStyle(.secondary)
            if info.warning == "可补入镜头", let scene = blocks[0].strip.scene {
                Button("在顺场表核对新增镜头") {
                    a.update {
                        var filter = BreakdownFilter()
                        filter.sceneFocus = scene
                        $0.breakdownFilter = filter
                        $0.view = .scenes
                    }
                }.buttonStyle(.link)
            }
        } else {
            Text("批量修改 \(blocks.count) 条").font(.system(size: 16, weight: .semibold))
            Text("混合值表示各条内容不同，只改动你指定的字段。").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        let warnings = Set(blocks.map { a.screen.summary($0).warning }.filter { !$0.isEmpty })
        if !warnings.isEmpty {
            Label(
                warnings.sorted().joined(separator: "、") + " · 请核对安排", systemImage: "exclamationmark.triangle"
            )
            .foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var placement: some View {
        HStack(spacing: 8) {
            Text("安排至").foregroundStyle(.secondary)
            Menu(section?.name ?? "混合值") { StripDestinations(a: a, blocks: blocks) }
                .lineLimit(1).help("移到所选拍摄日末尾，保留排拍编号")
        }
        HStack(spacing: 6) {
            Button("上移", systemImage: "arrow.up") { a.step(blocks, by: -1) }
                .labelStyle(.iconOnly).disabled(a.screen.bySet).help("上移  ⌥↑")
            Button("下移", systemImage: "arrow.down") { a.step(blocks, by: 1) }
                .labelStyle(.iconOnly).disabled(a.screen.bySet).help("下移  ⌥↓")
            if blocks.count == 1 {
                Button("拆条") { a.show(.split(blocks[0])) }.disabled(rows.count <= 1).help("按镜头拆分拍摄条")
            } else {
                Button("合并") { a.merge(blocks) }.disabled(a.screen.bySet).help("合并同日同场相邻条")
            }
            Spacer(minLength: 0)
            Menu("补拍") { StripDestinations(a: a, blocks: blocks, repeatShoot: true) }.fixedSize().help("另排补拍")
        }.controlSize(.small)
        HStack {
            Text("执行状态").foregroundStyle(.secondary)
            Menu(mixed(rows.map { $0.info.status })) { StripStatuses(a: a, blocks: blocks) }
        }
    }

    @ViewBuilder private var timing: some View {
        let duration = blocks.map { $0.minutes.map { "\($0) 分钟" } ?? "待定" }
        let time = blocks.map { $0.rows.first?.time ?? "" }
        let allLocked = rows.allSatisfy { $0.info.locked }
        field(.estimate, mixed(duration)).disabled(locked)
        field(.start, mixed(time)).disabled(locked || blocks.count > 1)
        if blocks.count == 1, let minutes = blocks[0].strip.estimate {
            let known = rows.compactMap(\.detailMinutes)
            let note = known.isEmpty ? "明细待分配" : "明细已填 \(known.reduce(0,+)) 分钟，未叠加"
            Text("按整条 \(minutes) 分钟计入 · " + note).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Button {
            a.edit(blocks, allLocked ? "解除时段锁" : "锁定时段") { _, rows in
                for i in rows.indices { rows[i].info.locked = !allLocked }
            }
        } label: {
            Label(
                allLocked ? "已锁定时段 · 解锁" : (locked ? "部分锁定 · 锁定全部" : "锁定时段"),
                systemImage: locked ? "lock.fill" : "lock.open")
        }.buttonStyle(.link)
        let messages = Array(Set(rows.flatMap { a.screen.issues[$0.id] ?? [] })).sorted()
        if !messages.isEmpty {
            Text(messages.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var resources: some View {
        let names = self.names
        field(
            .place,
            mixed(
                rows.map { item in
                    item.info.location.flatMap { names[$0] } ?? item.place
                }))
        field(.people, mixed(rows.map { $0.info.personnel.compactMap { names[$0] }.joined(separator: "、") }))
        field(
            .photographers,
            mixed(rows.map { $0.info.photographers.compactMap { names[$0] }.joined(separator: "、") }))
        field(.camera, mixed(rows.map { $0.info.camera }))
        HStack {
            Text("Setup").foregroundStyle(.secondary)
            Menu(section == nil ? "多个拍摄日" : setupLabel) {
                if let day, let row = rows.first {
                    Button("打开机位灯光图…") { a.show(.setup(day, row)) }
                    Divider()
                }
                ForEach(setups) { setup in
                    Button("关联 " + setup.name) {
                        a.edit(blocks, "关联 " + setup.name) { _, rows in
                            for i in rows.indices { rows[i].info.setup = setup.id }
                        }
                    }
                }
                Button("解除关联") {
                    a.edit(blocks, "解除布置关联", confirm: true) { _, rows in
                        for i in rows.indices { rows[i].info.setup = nil }
                    }
                }.disabled(rows.allSatisfy { $0.info.setup == nil })
            }.disabled(section == nil).lineLimit(1).help("查看或更换当前安排使用的布置")
        }
        HStack {
            Text("优先级").foregroundStyle(.secondary)
            Menu(mixed(blocks.map { a.screen.summary($0).priority })) {
                ForEach(Vocabulary.defaults["优先级"] ?? [], id: \.self) { priority in
                    Button(priority) { a.edit(blocks, "修改优先级") { strip, _ in strip.priority = priority } }
                }
                Button("沿用镜头") { a.edit(blocks, "沿用镜头优先级") { strip, _ in strip.priority = "" } }
            }
        }
        field(.note, mixed(rows.map(\.note)))
        let allInternal = rows.allSatisfy { $0.info.internalOnly == true }
        Button {
            a.edit(blocks, allInternal ? "纳入通告" : "标为内部事项", confirm: true) { _, rows in
                for i in rows.indices { rows[i].info.internalOnly = !allInternal }
            }
        } label: {
            Label(
                allInternal
                    ? "内部事项 · 纳入通告"
                    : (rows.contains { $0.info.internalOnly == true } ? "部分内部 · 全部设为内部" : "设为内部事项"),
                systemImage: allInternal ? "eye.slash" : "eye")
        }.buttonStyle(.link).help("内部事项保留在拍摄计划中，生成通告时不列出。")
    }

    @ViewBuilder private var sources: some View {
        Text("关联镜头与执行明细").font(.headline)
        ForEach(rows) { row in
            if let source = row.source.flatMap({ a.screen.sources[$0] }) {
                Button {
                    a.studio.jump(source.draft, source.row.id)
                } label: {
                    Label(source.number + "　" + source.row.text, systemImage: "photo")
                        .multilineTextAlignment(.leading)
                }.buttonStyle(.link).help(source.name)
                Text(source.name + " · " + row.info.status).foregroundStyle(.secondary).font(.system(size: 11))
            } else {
                Text(row.info.snapshot.isEmpty ? row.text : row.info.snapshot).textSelection(.enabled)
            }
        }
    }

    private var setupLabel: String {
        mixed(
            rows.map { row in
                guard let id = row.info.setup else { return "" }
                return setups.first { $0.id == id }?.name ?? "待核对"
            })
    }

    private func mixed(_ values: [String]) -> String {
        guard Set(values).count <= 1 else { return "混合值" }
        return values.first.flatMap { $0.isEmpty ? nil : $0 } ?? "未指定"
    }

    private func field(_ type: StripField, _ value: String) -> some View {
        Button {
            a.show(.edit(blocks, type))
        } label: {
            HStack(spacing: 6) {
                Text(type.rawValue).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
                Text(value).lineLimit(2).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.tertiary)
            }.frame(minHeight: 19).contentShape(Rectangle())
        }.buttonStyle(.plain).help(type.rawValue + " · " + value)
    }
}
