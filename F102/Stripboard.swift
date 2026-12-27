import SwiftUI

struct ProductionDesk: View {
    @EnvironmentObject private var studio: Studio
    let owner: UUID?
    @StateObject private var ui = StripSelection()

    var body: some View {
        let mode = studio.book.production(owner).view
        VStack(spacing: 0) {
            WorkHeader(title: mode.rawValue + " · " + studio.book.name(owner)) {
                Picker(
                    "制片统筹视图",
                    selection: Binding(
                        get: { mode },
                        set: { value in
                            var p = studio.book.production(owner)
                            p.view = value
                            studio.book.setProduction(p)
                        })
                ) {
                    ForEach(ProductionView.allCases, id: \.self) { view in Text(view.rawValue).tag(view) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if mode == .strips {
                    Menu("新建", systemImage: "plus") {
                        Button("新建拍摄日") { ui.panel = StripPanel(content: .day(nil, before: nil, tail: [])) }
                        Divider()
                        ForEach(["自由事项", "采访", "现场观察", "空镜", "布光", "午餐", "休息", "转场"], id: \.self) { text in
                            Button(text) { ui.panel = StripPanel(content: .work(day: nil, title: text)) }
                        }
                    } primaryAction: {
                        ui.panel = StripPanel(content: .work(day: nil, title: "自由事项"))
                    }.fixedSize().buttonStyle(.borderedProminent).help("新建拍摄条或拍摄日")
                }
                ScopeButton(owner: owner)
                ProductionOutput(owner: owner, view: mode)
                InspectorButton()
            }
            if mode == .strips {
                let screen = ui.projection.display(studio.book, owner: owner)
                let actions = StripActions(studio: studio, screen: screen, ui: ui)
                WorkSplit(show: studio.showInspector) {
                    StripList(a: actions, ui: ui)
                } inspector: {
                    StripInspector(a: actions, ui: ui)
                }
                .sheet(item: $ui.panel) { panel in
                    StripSheet(a: actions, content: panel.content).id(panel.id)
                }
            } else {
                SceneDesk(owner: owner, view: mode)
            }
        }
    }
}

struct StripList: View {
    let a: StripActions
    @ObservedObject var ui: StripSelection
    @State private var viewport = ShotViewport()
    @FocusState private var focused: Bool
    @State private var scrolled: String?
    @State private var listener: Any?
    @State private var tableWidth: CGFloat = 0
    private var screen: StripScreen { a.screen }
    private var selected: Set<UUID> { ui.selected.intersection(screen.visible) }

    var body: some View {
        GeometryReader { frame in
            let width = tableWidth > 0 ? min(tableWidth, frame.size.width) : frame.size.width
            VStack(spacing: 0) {
                StripFilter(a: a, width: width)
                Divider()
                StripColumns(width: width).frame(width: width).frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(screen.sections) { section in
                                StripDayBar(a: a, section: section, width: width).id(section.id)
                                if section.day != nil || !screen.pendingFolded {
                                    if section.blocks.isEmpty {
                                        emptyRow(section)
                                    } else {
                                        ForEach(section.blocks, id: \.listAnchor) { block in
                                            strip(block, section: section, width: width).id(block.listAnchor)
                                        }
                                    }
                                }
                            }
                        }
                        .scrollTargetLayout()
                        .background {
                            GeometryReader { g in
                                Color.clear.onChange(of: g.size.width, initial: true) { _, next in
                                    if next > 0 { tableWidth = next }
                                }
                            }
                        }
                        .background(ShotScrollProbe(viewport: viewport).frame(width: 0, height: 0))
                    }
                    .scrollPosition(id: $scrolled, anchor: .top)
                    .modifier(
                        StripDrag(
                            viewport: viewport, selected: selected, sections: screen.sections,
                            enabled: !screen.bySet
                        ) { ids, day, before in
                            a.move(ids, day, before: before)
                        }
                    )
                    .focusable().focusEffectDisabled().focused($focused)
                    .onMoveCommand { direction in
                        guard direction == .up || direction == .down else { return }
                        let delta = direction == .up ? -1 : 1
                        let flags = NSEvent.modifierFlags
                        if flags.contains(.option) {
                            if !screen.bySet { a.step(a.selected, by: delta) }
                            return
                        }
                        let all = screen.visible
                        let index =
                            screen.plan.focus.flatMap { all.firstIndex(of: $0) } ?? (delta > 0 ? -1 : all.count)
                        let next = index + delta
                        if all.indices.contains(next) {
                            a.select(all[next], modifiers: flags)
                            if let anchor = screen.index[all[next]]?.listAnchor { proxy.scrollTo(anchor) }
                        }
                    }
                    .onKeyPress(.return) {
                        guard !a.selected.isEmpty else { return .ignored }
                        a.show(.edit(a.selected, a.selected.count == 1 ? .title : .estimate))
                        return .handled
                    }
                    .onKeyPress(.space) {
                        guard let id = screen.plan.focus else { return .ignored }
                        toggle(id)
                        return .handled
                    }
                    .onAppear {
                        if listener == nil {
                            // Capture the modifiers with the original click, before SwiftUI resolves
                            // the competing drag, double-click and menu gestures.
                            let selection = ui
                            let port = viewport
                            listener = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
                                [weak selection, weak port] event in
                                if event.window === port?.probe?.window {
                                    selection?.clickFlags = event.modifierFlags
                                }
                                return event
                            }
                        }
                        restoreSelection()
                        if let anchor = StripScrollMemory.shared.top[screen.plan.id],
                            StripScrollMemory.shared.focus[screen.plan.id] == screen.plan.focus,
                            screen.sections.contains(where: { $0.id == anchor })
                                || screen.visible.contains(where: { screen.index[$0]?.listAnchor == anchor })
                        {
                            proxy.scrollTo(anchor, anchor: .top)
                        } else if let focus = screen.plan.focus, let anchor = screen.index[focus]?.listAnchor {
                            proxy.scrollTo(anchor)
                        }
                    }
                    .onChange(of: ui.reveal) { _, id in
                        guard let id else { return }
                        if let anchor = screen.index[id]?.listAnchor { proxy.scrollTo(anchor) }
                        ui.reveal = nil
                    }
                    .onChange(of: screen.plan.focus) { _, focus in
                        if let focus, !ui.selected.contains(focus) { restoreSelection() }
                    }
                    .onChange(of: screen.visible) { _, visible in
                        ui.selected.formIntersection(visible)
                        if ui.selected.isEmpty { restoreSelection() }
                    }
                    .onChange(of: scrolled) { _, position in
                        // Keep the topmost row for return navigation without persisting each scroll event.
                        if let position { StripScrollMemory.shared.put(position, for: screen.plan.id) }
                    }
                    .onDisappear {
                        if let listener { NSEvent.removeMonitor(listener) }
                        listener = nil
                        StripScrollMemory.shared.focus[screen.plan.id] = screen.plan.focus
                    }
                }
                Divider()
                footer(width)
            }.background(Color(nsColor: .textBackgroundColor))
        }
    }

    private func restoreSelection() {
        if let focus = screen.plan.focus, screen.visible.contains(focus) {
            ui.anchor = focus
            ui.selected = [focus]
        } else {
            ui.selected = []
        }
    }

    private func toggle(_ id: UUID) {
        if !ui.expanded.insert(id).inserted { ui.expanded.remove(id) }
    }

    private func strip(_ block: WorkBlock, section: StripSection, width: CGFloat) -> some View {
        let info = screen.summary(block)
        let picked = ui.selected.contains(block.id)
        return VStack(spacing: 0) {
            StripLine(
                block: block, info: info, width: width, picked: picked,
                expanded: ui.expanded.contains(block.id)
            ) { toggle(block.id) }
            .contentShape(Rectangle())
            .onTapGesture {
                focused = true
                a.select(
                    block.id,
                    modifiers: ui.clickFlags ?? NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags)
            }
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    a.select(block.id)
                    a.show(.edit([block], .title))
                }
            )
            .contextMenu { StripMenu(a: a, blocks: picked ? a.selected : [block]) }
            .stripRegion(day: block.day, row: block.id)
            if ui.expanded.contains(block.id) {
                ForEach(block.rows) { row in
                    let source = row.source.flatMap { screen.sources[$0] }
                    let event = [source?.number ?? "", source?.row.text ?? "", row.text].filter { !$0.isEmpty }
                        .joined(separator: "　")
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
                        if let source {
                            Button(event) { a.studio.jump(source.draft, source.row.id) }.buttonStyle(.link)
                                .help(source.name + " · " + event)
                        } else {
                            Text(event).help(event)
                        }
                        Spacer(minLength: 0)
                        Text(row.info.status).foregroundStyle(.secondary)
                        Text(row.time.isEmpty ? "时段待定" : row.time).monospacedDigit().help(row.time)
                        Text(row.detailMinutes.map { "\($0) 分" } ?? "待分配").frame(
                            width: 60, alignment: .trailing)
                        if let day = section.day {
                            Button("定位排拍", systemImage: "arrow.up.right") { a.go(day, item: row.id) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("在拍摄计划中查看")
                        }
                    }.font(.system(size: 12)).lineLimit(1).frame(height: 32)
                        .padding(.leading, 36).padding(.trailing, 16)
                        .stripRegion(day: block.day, row: block.id)
                }
                Divider()
            }
        }
    }

    private func emptyRow(_ section: StripSection) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down")
            Text(screen.plan.query.isEmpty ? "拖到这里，或新建采访、布光等事项" : "没有匹配的拍摄条")
            Spacer(minLength: 0)
            if screen.plan.query.isEmpty {
                Button("添加事项") { a.show(.work(day: section.day?.id, title: "自由事项")) }.buttonStyle(.link)
            } else {
                Button("清除筛选") { a.update { $0.query = "" } }.buttonStyle(.link)
            }
        }.font(.system(size: 12)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 56).stripRegion(day: section.day?.id)
    }

    private func footer(_ width: CGFloat) -> some View {
        HStack(spacing: 8) {
            if screen.bySet {
                Text("按景查看 · 拖动已暂停")
                Button("恢复执行顺序") { a.update { $0.filters?["strip.sort"] = nil } }.buttonStyle(.link)
            } else {
                if selected.count > 1 { Text("已选 \(selected.count) 条").foregroundStyle(Color.accentColor) }
                Text("覆盖 \(screen.covered)/\(screen.total) 镜 · 排拍 \(screen.takes) 次")
                if width >= 620 || selected.count < 2 {
                    Text("未建条 \(screen.absent) · 待排 \(screen.pending) · 完成 \(screen.completed) 镜")
                }
            }
            Spacer(minLength: 0)
            if width > 780 && !screen.bySet { Text("⇧ 连选　⌘ 多选　⌥↑↓ 调序") }
        }.font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            .padding(.horizontal, 16).frame(height: 30).background(Color(nsColor: .windowBackgroundColor))
            .help("按制作用稿中未删减的镜头去重，取消与待排不计覆盖。排拍次数统计已排的有效镜头记录。")
    }
}

@MainActor private final class StripScrollMemory {
    static let shared = StripScrollMemory()
    var top: [UUID: String] = [:]
    var focus: [UUID: UUID] = [:]
    func put(_ position: String, for owner: UUID) { top[owner] = position }
}

private struct StripFilter: View {
    let a: StripActions
    let width: CGFloat
    var screen: StripScreen { a.screen }
    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(
                    "场号、人物、时段或地点",
                    text: Binding(
                        get: { screen.plan.query },
                        set: { term in
                            a.update { $0.query = term }
                        })
                ).textFieldStyle(.plain)
                if !screen.plan.query.isEmpty {
                    Button("清除筛选", systemImage: "xmark.circle.fill") { a.update { $0.query = "" } }
                        .labelStyle(.iconOnly).buttonStyle(.plain).help("清除筛选")
                }
            }.padding(.horizontal, 8).frame(maxWidth: 252, minHeight: 26)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
            Menu("筛选", systemImage: "line.3.horizontal.decrease.circle") {
                Button("显示全部") { a.update { $0.query = "" } }
                Divider()
                filter("场号", values: \.number)
                filter("剧情场景", values: \.set)
                filter("人物", values: \.people)
                filter("时段", values: \.light)
                filter("拍摄地", values: \.location)
                filter("状态", values: \.status)
            }.labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize().help("按场、景、人物、故事时段、实际拍摄地或状态筛选")
            Menu {
                Button("执行顺序") { a.update { $0.filters?["strip.sort"] = nil } }
                Button("按景查看") {
                    a.update {
                        var filters = $0.filters ?? [:]
                        filters["strip.sort"] = "set"
                        $0.filters = filters
                    }
                }
            } label: {
                Label(screen.bySet ? "按景查看" : "执行顺序", systemImage: "arrow.up.arrow.down")
            }.menuStyle(.borderlessButton).fixedSize().help("临时按景查看不改变执行顺序")
            Spacer(minLength: 0)
            if width >= 452 {
                Text("待排 \(screen.waiting) 条").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
            }
            Button("拍摄日", systemImage: "calendar.badge.plus") { a.show(.day(nil, before: nil, tail: [])) }
                .fixedSize().help("新建拍摄日")
        }.padding(.horizontal, 12).frame(height: 42)
    }

    private func filter(_ label: String, values: KeyPath<StripSummary, String>) -> some View {
        let values = Set(screen.cards.values.flatMap { $0[keyPath: values].components(separatedBy: "、") })
            .filter { !$0.isEmpty }.sorted()
        return Menu(label) {
            ForEach(values, id: \.self) { value in
                Button(value) { a.update { $0.query = label + "：" + value } }
            }
        }.disabled(values.isEmpty)
    }
}
