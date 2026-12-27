import SwiftUI

private struct BreakdownProposal: Identifiable {
    let id = UUID()
    let review: StripReview
}

struct SceneDesk: View {
    let owner: UUID?
    let view: ProductionView
    var body: some View {
        BreakdownWorkspace(owner: owner, view: view)
            .id((owner?.uuidString ?? "-") + view.rawValue)
    }
}

private struct BreakdownWorkspace: View {
    @EnvironmentObject private var studio: Studio
    let owner: UUID?
    let view: ProductionView
    @State private var selection = Set<UUID>()
    @State private var anchor: UUID?
    @State private var shotSelection = Set<UUID>()
    @State private var expanded = Set<String>()
    @State private var showScope = false
    @State private var reveal: String?
    @State private var proposal: BreakdownProposal?
    @State private var activeDrop: String?
    @FocusState private var focused: Bool
    private var plan: ProductionPlan { studio.book.production(owner) }
    private var filter: BreakdownFilter { plan.breakdownFilter ?? BreakdownFilter() }
    private var scenes: Bool { view == .scenes }
    private var days: [Draft] { studio.book.days(owner) }
    private func update(_ action: (inout BreakdownFilter) -> Void) {
        var p = plan
        var f = p.breakdownFilter ?? BreakdownFilter()
        action(&f)
        p.breakdownFilter = f
        if p != plan { studio.book.setProduction(p) }
    }
    private func field<Value>(_ key: WritableKeyPath<BreakdownFilter, Value>) -> Binding<Value> {
        Binding(
            get: { filter[keyPath: key] },
            set: { newValue in
                selection.removeAll()
                anchor = nil
                shotSelection.removeAll()
                update { $0[keyPath: key] = newValue }
            })
    }
    private func selected(_ index: BreakdownIndex) -> [BreakdownScene] {
        if !scenes { return currentGroup(index)?.members ?? [] }
        if !shotSelection.isEmpty {
            return index.scenes.filter { row in row.shots.contains { shotSelection.contains($0.id) } }
        }
        if !selection.isEmpty { return index.scenes.filter { selection.contains($0.id) } }
        return currentScene(index).map { [$0] } ?? []
    }
    private func currentScene(_ index: BreakdownIndex) -> BreakdownScene? {
        index.scenes.first { $0.id == index.filter.sceneFocus } ?? index.scenes.first
    }
    private func currentGroup(_ index: BreakdownIndex) -> BreakdownGroup? {
        index.groups.first { $0.id == index.filter.setFocus } ?? index.groups.first
    }
    var body: some View {
        let index = BreakdownIndex(studio.book, owner: owner)
        WorkSplit(show: studio.showInspector) {
            GeometryReader { geo in
                let width = geo.size.width
                VStack(spacing: 0) {
                    filters(index, width: width)
                    Divider()
                    if index.boards.isEmpty || index.scenes.isEmpty {
                        placeholder(index)
                    } else {
                        grid(index, width: width)
                        Divider()
                        targets(index, width: width)
                    }
                }
            }
        } inspector: {
            if scenes, let row = currentScene(index) {
                BreakdownSceneInspector(index: index, row: row).id(row.id)
            } else if !scenes, let group = currentGroup(index) {
                BreakdownGroupInspector(index: index, group: group).id(group.id)
            } else {
                Text("选择一项查看详情").foregroundStyle(.secondary).padding(16)
            }
        }
        .sheet(isPresented: $showScope) { BreakdownScope(owner: owner, selected: Set(index.boards.map(\.id))) }
        .sheet(item: $proposal) { StripSheet(a: actions, content: .review($0.review)) }
    }

    private func placeholder(_ index: BreakdownIndex) -> some View {
        let none = studio.book.group(.shots, owner).isEmpty
        return ContentUnavailableView {
            Label(
                index.filter.active
                    ? "没有符合条件的场次" : none ? "从第一场开始" : index.boards.isEmpty ? "选择制作用稿" : "分镜还没有场次",
                systemImage: "list.bullet.rectangle")
        } description: {
            Text(
                none
                    ? "可先建立空场，补充人物、器材和用时，稍后再添加镜头。"
                    : index.boards.isEmpty ? "同项目的修订稿需要手工选择。排期板仍可独立使用。" : "可以先添加场次或调整筛选。")
        } actions: {
            if index.filter.active {
                Button("清除筛选") { reset() }
            } else if index.boards.isEmpty && !none {
                Button("选择制作用稿…") { showScope = true }
            } else {
                Button(none ? "新建分镜与场次" : "新建场次") { insert(index.boards.first, after: nil) }
            }
        }
    }

    private func reset() {
        update { filter in
            filter = BreakdownFilter(byLocation: filter.byLocation)
        }
        selection.removeAll()
        shotSelection.removeAll()
    }

    private func filters(_ index: BreakdownIndex, width: CGFloat) -> some View {
        let problems = BreakdownNumbers(index.boards).conflicts
        return HStack(spacing: 8) {
            if !scenes && width >= 465 {
                Picker("分组", selection: field(\.byLocation)) {
                    Text("剧本场景").tag(false)
                    Text("实际拍摄地").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            } else if !scenes {
                Picker("分组", selection: field(\.byLocation)) {
                    Text("剧本场景").tag(false)
                    Text("实际拍摄地").tag(true)
                }.labelsHidden().fixedSize()
            }
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(scenes ? "搜索场镜号、景、人物" : "搜索", text: field(\.search)).textFieldStyle(.plain)
                if !filter.search.isEmpty {
                    Button("清空搜索", systemImage: "xmark.circle.fill") { update { $0.search = "" } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("清空搜索")
                }
            }.padding(.horizontal, 8).frame(height: 27)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
            Menu {
                Picker("人物", selection: field(\.person)) {
                    Text("全部人物").tag("")
                    ForEach(index.people, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                Picker("剧本场景", selection: field(\.set)) {
                    Text("全部场景").tag(UUID?.none)
                    ForEach(index.sets) { r in Text(index.resourceNames[r.id] ?? r.name).tag(Optional(r.id)) }
                }.pickerStyle(.menu)
                Picker("故事时段", selection: field(\.period)) {
                    Text("全部时段").tag("")
                    ForEach(index.periods, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                Picker("实际拍摄地", selection: field(\.location)) {
                    Text("全部地点").tag(UUID?.none)
                    ForEach(index.locations) { r in
                        Text(index.resourceNames[r.id] ?? r.name).tag(Optional(r.id))
                    }
                }.pickerStyle(.menu)
                Picker("排期进度", selection: field(\.progress)) {
                    Text("全部进度").tag("")
                    ForEach(index.progress, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                Divider()
                Button("清除筛选") { reset() }.disabled(!filter.active)
            } label: {
                Label(
                    "筛选",
                    systemImage: filter.active
                        ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }.labelStyle(.iconOnly).fixedSize().help(filter.active ? index.criteria : "按人物、景、时段、地点、进度筛选")
            if !problems.isEmpty {
                Button("核对重号", systemImage: "exclamationmark.triangle") { showScope = true }
                    .labelStyle(.iconOnly).foregroundStyle(.orange).help(problems.joined(separator: "\n"))
            }
            if scenes {
                Menu("新建场次", systemImage: "plus") {
                    ForEach(index.boards) { draft in
                        Button("追加到 " + (index.sourceNames[draft.id] ?? draft.label)) {
                            insert(draft, after: draft.state.scenes.last?.id)
                        }
                    }
                    Button("新建分镜与场次") { insert(nil, after: nil) }
                } primaryAction: {
                    if let selected = currentScene(index) {
                        insert(selected.board, after: selected.scene?.id)
                    } else if index.boards.count > 1
                        || index.boards.isEmpty && !studio.book.group(.shots, owner).isEmpty
                    {
                        showScope = true
                    } else {
                        insert(index.boards.first, after: nil)
                    }
                }.fixedSize().help("在当前场后插入场次")
            }
            let rows = selected(index)
            Menu("安排至") {
                destinationMenu(rows, shots: shotSelection)
            }.fixedSize().buttonStyle(.borderedProminent).disabled(rows.isEmpty)
                .help("将所选内容加入待排区、拍摄日，或另排补拍")
        }.padding(.horizontal, width < 550 ? 10 : 16).frame(height: 44)
    }

    private func insert(_ board: Draft?, after: UUID?) {
        var inserted: UUID?
        if studio.perform({ book in
            var p = book.production(owner)
            let target: UUID
            if let board {
                target = board.id
            } else {
                var new = Draft(kind: .shots, title: "新建分镜", project: book.project(owner)?.name ?? "")
                new.state.owner = owner
                target = new.id
                p.boards = book.boards(owner).map(\.id) + [new.id]
                book.drafts.insert(new, at: 0)
            }
            guard let d = book.drafts.firstIndex(where: { $0.id == target && $0.owner == owner }) else {
                throw Problem("用稿已移除，请重新选择。")
            }
            inserted = book.drafts[d].insertScene(after: after)
            p.view = .scenes
            p.breakdownFilter = BreakdownFilter(sceneFocus: inserted)
            book.setProduction(p)
        }) {
            selection.removeAll()
            shotSelection.removeAll()
            studio.showInspector = true
            reveal = inserted?.uuidString
        }
    }

    private func grid(_ index: BreakdownIndex, width: CGFloat) -> some View {
        let wide = width >= 670
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                BreakdownColumns(scenes: scenes, byLocation: filter.byLocation, wide: wide)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if scenes {
                            ForEach(index.scenes) { row in
                                sceneLine(row, index: index, wide: wide).id(row.id.uuidString)
                            }
                        } else {
                            ForEach(index.groups) { group in
                                groupLine(group, index: index, wide: wide).id(group.id)
                            }
                        }
                    }
                }
                .focusable().focusEffectDisabled().focused($focused)
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down else { return }
                    let delta = direction == .up ? -1 : 1
                    if scenes {
                        let current = index.scenes.firstIndex { $0.id == currentScene(index)?.id } ?? -1
                        let next = current + delta
                        if index.scenes.indices.contains(next) {
                            selectScene(index.scenes[next], index)
                            proxy.scrollTo(index.scenes[next].id.uuidString)
                        }
                    } else {
                        let current = index.groups.firstIndex { $0.id == currentGroup(index)?.id } ?? -1
                        let next = current + delta
                        if index.groups.indices.contains(next) {
                            update { $0.setFocus = index.groups[next].id }
                            proxy.scrollTo(index.groups[next].id)
                        }
                    }
                }
                .onKeyPress(.return) {
                    studio.showInspector = true
                    return .handled
                }
                .onKeyPress(.space) {
                    guard let key = scenes ? currentScene(index)?.id.uuidString : currentGroup(index)?.id else {
                        return .ignored
                    }
                    toggle(key)
                    return .handled
                }
                .onAppear {
                    if let id = scenes ? filter.sceneFocus?.uuidString : filter.setFocus { proxy.scrollTo(id) }
                }
                .onChange(of: reveal) { _, value in
                    if let value { proxy.scrollTo(value) }
                }
            }
        }
    }
    private func toggle(_ item: String) {
        if !expanded.insert(item).inserted { expanded.remove(item) }
    }
    private func selectScene(_ row: BreakdownScene, _ index: BreakdownIndex) {
        focused = true
        shotSelection.removeAll()
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift),
            let from = index.scenes.firstIndex(where: { $0.id == (anchor ?? currentScene(index)?.id) }),
            let to = index.scenes.firstIndex(where: { $0.id == row.id })
        {
            selection = Set(index.scenes[min(from, to)...max(from, to)].map(\.id))
        } else if flags.contains(.command) {
            anchor = row.id
            if selection.isEmpty, let previous = currentScene(index) { selection.insert(previous.id) }
            if !selection.insert(row.id).inserted && selection.count > 1 { selection.remove(row.id) }
        } else {
            anchor = row.id
            selection = [row.id]
        }
        let focus = selection.contains(row.id) ? row.id : selection.first
        update { $0.sceneFocus = focus }
    }
    private func token(_ kind: String, _ value: String) -> String {
        plan.id.uuidString + "|" + kind + "|" + value
    }
    private func sceneLine(_ row: BreakdownScene, index: BreakdownIndex, wide: Bool) -> some View {
        let key = row.id.uuidString
        let selected = selection.isEmpty ? row.id == currentScene(index)?.id : selection.contains(row.id)
        let source = index.boards.count > 1 ? index.sourceNames[row.board.id] : nil
        return VStack(spacing: 0) {
            BreakdownSceneLine(
                row: row, source: source, wide: wide, selected: selected, expanded: expanded.contains(key)
            ) {
                toggle(key)
            }
            .onTapGesture(count: 2) {
                selectScene(row, index)
                studio.showInspector = true
            }
            .onTapGesture { selectScene(row, index) }
            .draggable(token("scene", key))
            .contextMenu {
                destinationMenu(selected ? self.selected(index) : [row], shots: selected ? shotSelection : [])
                Divider()
                Button("展开镜头与排拍") { toggle(key) }
                Button("在此场之后插入") { insert(row.board, after: row.scene?.id) }
                Button("查看分镜") { studio.jump(row.board.id, row.shots.first?.id) }
            }
            if expanded.contains(key) { shots(row) }
            Divider()
        }
    }
    private func shots(_ row: BreakdownScene) -> some View {
        let takes = Dictionary(grouping: row.takes, by: \.row.source)
        return VStack(alignment: .leading, spacing: 8) {
            if row.shots.isEmpty { Text("暂无镜头，可先安排整场。").foregroundStyle(.secondary) }
            ForEach(takes[nil] ?? []) { take in BreakdownTakeLink(row: row, take: take) }
            ForEach(row.shots) { shot in
                let assigned = takes[shot.id] ?? []
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Toggle(
                            "选择镜头 " + row.labels[shot.id],
                            isOn: Binding(
                                get: { shotSelection.contains(shot.id) },
                                set: { on in
                                    selection.removeAll()
                                    update { $0.sceneFocus = row.id }
                                    if on {
                                        shotSelection.insert(shot.id)
                                    } else {
                                        shotSelection.remove(shot.id)
                                    }
                                })
                        ).labelsHidden().toggleStyle(.checkbox).disabled(
                            row.omitted || shot.info.omitted == true)
                        Text(row.labels[shot.id]).fontWeight(.medium).monospacedDigit().lineLimit(1).help(
                            row.labels[shot.id])
                        Text(shot.text).lineLimit(2).help(shot.text)
                        Spacer(minLength: 4)
                        if shot.info.omitted == true {
                            Text("已删减").foregroundStyle(.secondary)
                        } else if assigned.allSatisfy({ !$0.active }) {
                            Text("尚未建条").foregroundStyle(.secondary)
                        }
                        if let origin = shot.info.origin,
                            studio.book.drafts.contains(where: { $0.id == origin.draft && $0.owner == owner })
                        {
                            Button("原稿") { studio.jump(origin.draft, origin.blocks.first) }.buttonStyle(.link)
                        }
                        Button("分镜") { studio.jump(row.board.id, shot.id) }.buttonStyle(.link)
                    }.contentShape(Rectangle()).draggable(token("shot", shot.id.uuidString))
                    ForEach(assigned) { take in BreakdownTakeLink(row: row, take: take).padding(.leading, 22) }
                }.contextMenu { destinationMenu([row], shots: [shot.id]) }
            }
        }.padding(.horizontal, 22).padding(.vertical, 10).font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.23))
    }
    private func groupLine(_ group: BreakdownGroup, index: BreakdownIndex, wide: Bool) -> some View {
        let isOpen = expanded.contains(group.id)
        return VStack(spacing: 0) {
            BreakdownGroupLine(
                group: group, wide: wide, selected: group.id == currentGroup(index)?.id,
                expanded: isOpen
            ) { toggle(group.id) }
            .onTapGesture(count: 2) {
                update { $0.setFocus = group.id }
                studio.showInspector = true
            }
            .onTapGesture {
                focused = true
                update { $0.setFocus = group.id }
            }
            .draggable(token("group", group.id))
            .contextMenu { destinationMenu(group.members, shots: []) }
            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(group.members) { row in
                        HStack {
                            Button(row.number + "　" + row.title) {
                                var p = plan
                                var f = filter
                                f.sceneFocus = row.id
                                p.view = .scenes
                                p.breakdownFilter = f
                                studio.book.setProduction(p)
                            }.buttonStyle(.link)
                            Spacer()
                            Text(row.coverage).foregroundStyle(.secondary)
                        }
                        ForEach(row.takes) { take in BreakdownTakeLink(row: row, take: take) }
                    }
                }.font(.system(size: 12)).padding(.vertical, 10).padding(.horizontal, 22)
                    .background(.quaternary.opacity(0.23))
            }
            Divider()
        }
    }

    @ViewBuilder private func destinationMenu(_ rows: [BreakdownScene], shots: Set<UUID>) -> some View {
        if rows.count == 1, let row = rows.first, !row.omitted {
            let placeholders = row.takes.filter {
                $0.active && $0.row.source == nil && $0.block.rows.count == 1 && !$0.block.completed
                    && !$0.block.locked
            }
            let used = row.covered.union(row.pendingShots)
            let additions = row.liveShots.filter {
                !used.contains($0.id) && (shots.isEmpty || shots.contains($0.id))
            }
            if !additions.isEmpty && !placeholders.isEmpty {
                ForEach(placeholders) { take in
                    Button("补入原整场条 · " + take.dayTitle + " · \(additions.count) 镜…") {
                        expand(row: row, take: take, shots: additions)
                    }
                }
                Divider()
            }
        }
        Button("加入待排区") { arrange(rows, shots: shots, day: nil) }
        ForEach(days) { day in Button(dayName(day)) { arrange(rows, shots: shots, day: day.id) } }
        Divider()
        Menu("另排补拍") {
            Button("加入待排区") { arrange(rows, shots: shots, day: nil, repeatShoot: true) }
            ForEach(days) { day in
                Button(dayName(day)) { arrange(rows, shots: shots, day: day.id, repeatShoot: true) }
            }
        }
    }
    private func dayName(_ d: Draft) -> String {
        let n = (days.firstIndex(where: { $0.id == d.id }) ?? 0) + 1
        let title = String(format: "DAY %02d", n)
        return [title, d.label == title ? "" : d.label, d.date, d.state.unit ?? ""].filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
    private func targets(_ index: BreakdownIndex, width: CGFloat) -> some View {
        let visible = width >= 715 ? 4 : 2
        return HStack(spacing: 8) {
            let count = scenes ? selected(index).count : currentGroup(index)?.sceneCount ?? 0
            Text(
                shotSelection.isEmpty
                    ? "已选 \(count) " + (scenes && currentScene(index)?.scene == nil ? "组" : "场")
                    : "已选 \(shotSelection.count) 镜"
            )
            .monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text("拖入排期板").foregroundStyle(.secondary)
            target(nil, index: index)
            ForEach(Array(days.prefix(visible))) { d in target(d, index: index) }
        }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 46)
            .background(Color(nsColor: .windowBackgroundColor))
    }
    private func target(_ day: Draft?, index: BreakdownIndex) -> some View {
        let key = day?.id.uuidString ?? "-"
        let name = day.map { String(format: "DAY %02d", (days.firstIndex(of: $0) ?? 0) + 1) } ?? "待排区"
        return Button {
            arrange(selected(index), shots: shotSelection, day: day?.id)
        } label: {
            Text(name).fontWeight(.medium).monospacedDigit().padding(.horizontal, 10).frame(height: 28)
                .background(
                    Color.accentColor.opacity(activeDrop == key ? 0.24 : 0.06),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6).stroke(
                        Color.accentColor.opacity(activeDrop == key ? 1 : 0.35),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 2])))
        }.buttonStyle(.plain).help("点击或拖入 · " + (day.map(dayName) ?? "待排区"))
            .dropDestination(for: String.self) { values, _ in
                guard let text = values.first else { return false }
                let fields = text.split(separator: "|").map(String.init)
                guard fields.count == 3, fields[0] == plan.id.uuidString else { return false }
                switch fields[1] {
                case "scene":
                    guard let row = index.scenes.first(where: { $0.id.uuidString == fields[2] }) else {
                        return false
                    }
                    let multi = selection.contains(row.id)
                    arrange(multi ? selected(index) : [row], shots: [], day: day?.id)
                case "shot":
                    guard let shot = UUID(uuidString: fields[2]),
                        let row = index.scenes.first(where: { $0.shots.contains(where: { $0.id == shot }) })
                    else { return false }
                    let multi = shotSelection.contains(shot)
                    arrange(
                        multi ? selected(index) : [row], shots: multi ? shotSelection : [shot], day: day?.id)
                case "group":
                    guard let row = index.groups.first(where: { $0.id == fields[2] }) else { return false }
                    arrange(row.members, shots: [], day: day?.id)
                default: return false
                }
                return true
            } isTargeted: { hover in
                if hover { activeDrop = key } else if activeDrop == key { activeDrop = nil }
            }
    }

    private var actions: StripActions {
        StripActions(studio: studio, screen: StripScreen(book: studio.book, owner: owner), ui: StripSelection())
    }

    private func expand(row: BreakdownScene, take: BreakdownTake, shots: [Item]) {
        let names = shots.map { row.labels[$0.id] }.joined(separator: "、")
        do {
            let review = try actions.prepare(
                "补入原整场条",
                details: [
                    take.dayTitle + " · " + row.title, "补入 " + names,
                    "保留首条排拍编号、原工时和机位灯光图。明细耗时待分配，通告更新需另行核对。",
                ], confirm: true
            ) { book in
                try book.expandScene(owner, block: take.block.id, shots: shots.map(\.id))
                var p = book.production(owner)
                p.view = .strips
                p.focus = take.block.id
                p.query = ""
                p.filters = nil
                book.setProduction(p)
            }
            proposal = BreakdownProposal(review: review)
        } catch { studio.error = error.localizedDescription }
    }

    private func arrange(_ rows: [BreakdownScene], shots: Set<UUID>, day: UUID?, repeatShoot: Bool = false) {
        let target = days.first(where: { $0.id == day }).map(dayName) ?? "待排区"
        let title = (repeatShoot ? "另排补拍至 " : "安排至 ") + target
        do {
            let a = actions
            let summary = rows.map { row -> String in
                let names = row.liveShots.filter { shots.isEmpty || shots.contains($0.id) }
                let codes = names.map { row.labels[$0.id] }.joined(separator: "、")
                return row.number + "　" + row.title + "　" + codes
            }
            let caption = repeatShoot ? "新建独立待拍记录，保留原排拍。" : "跳过已排镜头，已有待排记录随条移动。"
            let review = try a.prepare(
                title, details: [caption] + summary, confirm: repeatShoot || rows.count > 1
            ) { book in
                let ids = try book.scheduleBreakdown(
                    owner, rows: rows, selectedShots: shots, day: day, repeatShoot: repeatShoot)
                var p = book.production(owner)
                p.view = .strips
                p.focus = ids.first
                p.query = ""
                p.filters = nil
                book.setProduction(p)
            }
            if review.requiresReview {
                proposal = BreakdownProposal(review: review)
            } else {
                try a.accept(review)
            }
        } catch { studio.error = error.localizedDescription }
    }
}
