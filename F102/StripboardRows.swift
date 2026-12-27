import SwiftUI

private struct StripGrid: View {
    let width: CGFloat
    var info: StripSummary?
    var subtitle = ""
    var expanded = false
    var toggle: (() -> Void)?
    var body: some View {
        let compact = width < 530
        HStack(spacing: compact ? 5 : 8) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary).help("拖动拍摄条")
                if let toggle {
                    Button(
                        expanded ? "收起明细" : "展开明细", systemImage: expanded ? "chevron.down" : "chevron.right",
                        action: toggle
                    )
                    .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 17, height: 26)
                    .foregroundStyle(.secondary).font(.system(size: 11, weight: .semibold)).help("展开或收起执行明细")
                }
            }.frame(width: 34, alignment: .leading).opacity(info == nil ? 0 : 1)
            cell("场号", info?.number, width: compact ? 35 : 44)
                .fontWeight(.semibold)
            cell("时空", info?.light, width: compact ? 48 : 60)
            if width >= 418 { cell("剧情场景", info?.set, width: compact ? 64 : 84) }
            if let info {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(info.title).lineLimit(1).help(info.title)
                        if info.isLocked {
                            Image(systemName: "lock.fill").help("时段锁定")
                        }
                        if !info.warning.isEmpty {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange).help(info.warning)
                        }
                    }.font(.system(size: 13, weight: .medium))
                    Text(subtitle).lineLimit(1).help(subtitle)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("拍摄内容").frame(maxWidth: .infinity, alignment: .leading)
            }
            if width >= 654 { cell("实际拍摄地", info?.location, width: width < 820 ? 102 : 128) }
            if width >= 820 { cell("人物", info?.people, width: 84) }
            if width >= 946 { cell("关联镜头", info?.shots, width: 110) }
            if width >= 1070 { cell("优先级", info?.priority, width: 57) }
            cell("预计耗时", info?.duration, width: compact ? 58 : 72, trailing: true).fontWeight(.medium)
        }
        .lineLimit(1).monospacedDigit()
        .padding(.horizontal, compact ? 8 : 14)
    }

    private func cell(_ label: String, _ value: String?, width: CGFloat, trailing: Bool = false) -> some View {
        let text = value.map { $0.isEmpty ? "—" : $0 } ?? label
        return Text(text).help(text).frame(width: width, alignment: trailing ? .trailing : .leading)
    }
}

struct StripColumns: View {
    let width: CGFloat
    var body: some View {
        StripGrid(width: width).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(
            height: 28)
    }
}

struct StripLine: View {
    let block: WorkBlock
    let info: StripSummary
    let width: CGFloat
    let picked: Bool
    let expanded: Bool
    let toggle: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let time = block.rows.first?.time ?? ""
        let shots = info.shots.isEmpty ? (block.strip.scene == nil ? "自由事项" : "整场待细化") : info.shots
        let text = [
            info.warning, info.status != "待拍" ? info.status : "", info.isInternal ? "内部" : "",
            time, width >= 946 && !info.shots.isEmpty ? "" : shots,
            (540..<654).contains(width) ? info.location : "",
            width < 1070 ? info.priority : "",
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let tint = info.tint.opacity(scheme == .dark ? 0.19 : 0.105)
        let cancelled = info.status == "取消"
        StripGrid(
            width: width, info: info, subtitle: text.isEmpty ? "时段待定" : text, expanded: expanded, toggle: toggle
        )
        .font(.system(size: 13))
        .foregroundStyle(cancelled ? Color.secondary : Color.primary)
        .strikethrough(cancelled)
        .frame(height: 48)
        .background(tint)
        .background(Color.primary.opacity(hovering ? 0.045 : 0))
        .overlay(alignment: .bottom) { Divider() }
        .overlay {
            if picked {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: contrast == .increased ? 2.5 : 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(picked ? Color.accentColor : info.tint.opacity(0.66))
                .frame(width: picked ? 4 : 2)
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

struct StripDayBar: View {
    let a: StripActions
    let section: StripSection
    let width: CGFloat
    private var days: [StripSection] { a.screen.days }
    private var count: String {
        a.screen.plan.query.isEmpty
            ? "\(section.all.count) 条" : "\(section.blocks.count)/\(section.all.count) 条"
    }
    private var timing: String {
        let t = section.timing
        var result = "\(t.minutes) 分钟"
        if t.unknown > 0 { result += " · \(t.unknown) 待定" }
        if width >= 590 && !t.end.isEmpty { result += " · 至 \(t.end)" }
        return result
    }
    var body: some View {
        HStack(spacing: width < 530 ? 6 : 10) {
            if let day = section.day {
                Button {
                    a.go(day)
                } label: {
                    HStack(spacing: 5) {
                        Text(section.title).font(.system(size: 13, weight: .bold))
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                    }
                }.buttonStyle(.plain).fixedSize().help("打开 \(section.name) 的拍摄计划")
                let date = day.date.isEmpty ? "日期待定" : day.date
                let extra = String(section.name.dropFirst(section.title.count))
                Text(date + extra).lineLimit(1).help(date + extra).layoutPriority(-1)
                Spacer(minLength: 0)
                if section.conflicts > 0 {
                    Button {
                        a.go(day)
                    } label: {
                        Label("\(section.conflicts)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }.buttonStyle(.plain).fixedSize().help("\(section.conflicts) 项冲突，打开单日计划核对")
                }
                if section.difference > 0 {
                    Button {
                        a.go(day, notice: true)
                    } label: {
                        Label("\(section.difference)", systemImage: "doc.badge.clock").foregroundStyle(
                            Color.accentColor)
                    }.buttonStyle(.plain).fixedSize().help("通告有 \(section.difference) 项更新，点击核对")
                }
            } else {
                Button {
                    a.update { p in
                        var filters = p.filters ?? [:]
                        filters["strip.fold"] = a.screen.pendingFolded ? nil : "1"
                        p.filters = filters
                    }
                } label: {
                    Label("待排区", systemImage: a.screen.pendingFolded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                }.buttonStyle(.plain).fixedSize().help("收起或展开待排区，拖放到这里退回待排")
                if width >= 560 { Text("未分配拍摄日").foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
            Text(count).foregroundStyle(.secondary).fixedSize()
            Text(timing).fontWeight(.semibold).fixedSize()
                .help("有效工作总计 \(section.timing.minutes) 分钟，已知时段去重占用 \(section.timing.occupied) 分钟。筛选不改变日合计。")
            Menu {
                Button("添加自由事项") { a.show(.work(day: section.day?.id, title: "自由事项")) }
                if let day = section.day { dayMenu(day) }
            } label: {
                Label("拍摄日操作", systemImage: "ellipsis.circle")
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().labelStyle(.iconOnly)
                .help(section.day == nil ? "添加待排事项" : "日程、时间推算和日序")
        }
        .font(.system(size: 12)).monospacedDigit().lineLimit(1)
        .padding(.horizontal, width < 530 ? 9 : 14).frame(height: 40)
        .background(Color.primary.opacity(0.068))
        .overlay(alignment: .bottom) { Divider() }
        .stripRegion(day: section.day?.id)
        .contextMenu { if let day = section.day { dayMenu(day) } }
    }

    @ViewBuilder private func dayMenu(_ day: Draft) -> some View {
        Button("打开拍摄计划") { a.go(day) }
        Button("打开通告单") { a.go(day, notice: true) }
        Button("编辑日期、组名与开工时间…") { a.show(.day(day, before: nil, tail: [])) }
        Button("按顺序推算…") {
            a.request("按顺序推算", details: ["以开工时间或手工时段为锚点，保留锁定与已完成的记录。"], confirm: true) {
                try $0.calculateDay(day.id)
            }
        }
        Divider()
        Button("在此之前插入拍摄日…") { a.show(.day(nil, before: day.id, tail: [])) }
        Button("提前一天 · 日期不变") { a.adjustDay(section, by: -1) }.disabled(days.first?.id == section.id)
        Button("延后一天 · 日期不变") { a.adjustDay(section, by: 1) }.disabled(days.last?.id == section.id)
        Divider()
        Button("删除此拍摄日…", role: .destructive) { a.show(.remove(day)) }
    }
}

struct StripDestinations: View {
    let a: StripActions
    let blocks: [WorkBlock]
    var repeatShoot = false
    private var ids: Set<UUID> { Set(blocks.map(\.id)) }
    var body: some View {
        ForEach(a.screen.days) { section in
            Button([section.name, section.day?.date ?? ""].filter { !$0.isEmpty }.joined(separator: "　")) {
                if repeatShoot {
                    a.repeatShoot(ids, section.day?.id)
                } else {
                    a.move(ids, section.day?.id, reveal: true)
                }
            }
        }
        Divider()
        Button(repeatShoot ? "新建待排补拍" : "退回待排") {
            if repeatShoot { a.repeatShoot(ids, nil) } else { a.move(ids, nil, reveal: true) }
        }.disabled(!repeatShoot && blocks.allSatisfy { $0.day == nil })
        if !repeatShoot {
            Button("新建拍摄日…") { a.show(.day(nil, before: nil, tail: blocks.map(\.id))) }
        }
    }
}

struct StripMenu: View {
    let a: StripActions
    let blocks: [WorkBlock]
    var body: some View {
        if let first = blocks.first {
            if blocks.count == 1 {
                Button("编辑拍摄内容…") { a.show(.edit(blocks, .title)) }
                if let day = a.screen.days.first(where: { $0.day?.id == first.day })?.day {
                    Button("打开拍摄计划") { a.go(day, item: first.rows.first?.id) }
                }
            }
            Button("设置预计耗时…") { a.show(.edit(blocks, .estimate)) }
            Menu("安排至") { StripDestinations(a: a, blocks: blocks) }
            Menu("另排补拍") { StripDestinations(a: a, blocks: blocks, repeatShoot: true) }
            Divider()
            Button("上移") { a.step(blocks, by: -1) }.disabled(a.screen.bySet)
            Button("下移") { a.step(blocks, by: 1) }.disabled(a.screen.bySet)
            if blocks.count == 1 {
                Button("将部分镜头拆成新条…") { a.show(.split(first)) }.disabled(first.rows.count < 2)
                if first.day != nil {
                    Button("从此条分日…") { a.insertDay(first) }.disabled(a.screen.bySet)
                }
            } else {
                Button("合并所选拍摄条…") { a.merge(blocks) }.disabled(a.screen.bySet)
            }
            Divider()
            Menu("执行状态") { StripStatuses(a: a, blocks: blocks) }
        }
    }
}

struct StripStatuses: View {
    let a: StripActions
    let blocks: [WorkBlock]
    var body: some View {
        ForEach(Vocabulary.defaults["执行状态"] ?? [], id: \.self) { status in
            Button(status) {
                a.edit(blocks, "标记为\(status)", confirm: status == "取消" || blocks.contains { $0.completed }) {
                    _, rows in
                    for i in rows.indices { rows[i].info.status = status }
                }
            }
        }
    }
}
