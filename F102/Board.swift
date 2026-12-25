import SwiftUI

struct ResourcePicker: View {
    @EnvironmentObject var studio: Studio
    var owner: UUID?
    var kind: String
    @Binding var ids: [UUID]
    var single = false
    @State var query = ""
    @State var show = false
    var resources: [Resource] { studio.book.project(owner)?.resources.filter { $0.kind == kind } ?? [] }
    var body: some View {
        Button(
            ids.isEmpty
                ? "选择" + kind : resources.filter { ids.contains($0.id) }.map(\.name).joined(separator: "、")
        ) { show = true }.disabled(owner == nil).lineLimit(1)
            .popover(isPresented: $show) {
                VStack {
                    TextField("搜索或新建" + kind, text: $query)
                    List(resources.filter { query.isEmpty || $0.name.contains(query) }) { r in
                        Button((ids.contains(r.id) ? "✓ " : "") + r.name) { pick(r.id) }.buttonStyle(.plain)
                    }
                    HStack {
                        Button("新建") {
                            if let i = studio.book.prefs.projects.firstIndex(where: { $0.id == owner }) {
                                let r = Resource(kind: kind, name: query)
                                studio.book.prefs.projects[i].resources.append(r)
                                pick(r.id)
                                query = ""
                            }
                        }.disabled(query.isEmpty)
                        Button("清空") { ids = [] }
                        Button("完成") { show = false }
                    }
                }.padding().frame(width: 265, height: 260)
            }
    }
    func pick(_ id: UUID) {
        if single {
            ids = [id]
            show = false
        } else if ids.contains(id) {
            ids.removeAll { $0 == id }
        } else {
            ids.append(id)
        }
    }
}
struct Board: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var picked = Set<UUID>()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewport = ShotViewport()
    @State private var reveal: UUID?
    @FocusState var rowFocus: UUID?
    @State var sceneEdit: SequenceScene?
    @State var history: Item?
    @State var deletion = false
    @State var scheduling = false
    @State var existing: UUID?
    @State var camera = ""
    @State var filter = ""
    @State var fields = false
    @State var columns = false
    @State var analysis = false
    @State var task: RequestPlan?
    var rows: [Item] {
        draft.items.filter { item in
            if filter == "待生成画面" { return item.hasDescription && item.image.isEmpty }
            if filter == "有多个版本" { return item.versions.count > 1 }
            if filter == "未排期" || filter == "已排期" {
                return studio.book.uses(item.id).isEmpty == (filter == "未排期")
            }
            return filter.isEmpty || item["优先级"] == filter || Vocabulary.tags(item["类型"]).contains(filter)
                || item.info.scene?.uuidString == filter
        }
    }
    var visible: [Item] {
        let folded = Set(draft.state.scenes.filter(\.collapsed).map(\.id))
        return rows.filter { $0.info.scene.map(folded.contains) != true }
    }
    var active: [Item] { visible.filter { picked.contains($0.id) } }
    var project: Project? { studio.book.project(draft.owner) }
    var days: [Draft] { studio.book.group(.plan, draft.owner) }
    var body: some View {
        let labels = ShotLabels(draft)
        VStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                actions.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal) { actions }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if !active.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        selectionActions.fixedSize(horizontal: true, vertical: false)
                        ScrollView(.horizontal) { selectionActions }
                    }
                } else {
                    Text("拖动镜号、画面或空白处排序 · ⇧ 连选 · ⌘ 多选").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 26)
            ScrollViewReader { proxy in
                ScrollView(draft.state.secondary ? .vertical : [.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        if !draft.state.secondary {
                            HStack(spacing: 8) {
                                ForEach(draft.state.layout.columns, id: \.self) { key in
                                    Text(key).frame(width: width(key), alignment: .leading)
                                }
                            }.font(.caption.bold()).foregroundStyle(.secondary).padding(.horizontal, 10)
                        }
                        ForEach(draft.state.scenes) { s in
                            sceneHeader(s)
                            if !s.collapsed { section(s.id, labels: labels) }
                        }
                        if !draft.state.scenes.isEmpty {
                            Text("独立镜头").font(.headline).padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading).shotRegion(.header(nil))
                        }
                        section(nil, labels: labels)
                        if rows.isEmpty { Text("新建镜头或拖入图片，每张图创建一镜").foregroundStyle(.secondary).padding() }
                    }.padding(5).background(ShotScrollProbe(viewport: viewport).frame(width: 0, height: 0))
                }
                .modifier(
                    ShotReorderGesture(
                        viewport: viewport, cards: draft.state.secondary, selection: Set(active.map(\.id)),
                        move: reorder)
                )
                .onAppear {
                    if let id = draft.state.focus, visible.contains(where: { $0.id == id }) {
                        picked = [id]
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: draft.state.focus) { _, id in
                    if let id, !picked.contains(id) { picked = [id] }
                    if id == nil { picked = [] }
                }
                .onChange(of: reveal) { _, id in
                    if let id { proxy.scrollTo(id) }
                    reveal = nil
                }
                .onChange(of: draft.state.secondary) { _, _ in
                    if let id = draft.state.focus, picked.contains(id) { proxy.scrollTo(id) }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    append(urls)
                    return true
                }
            }
        }
        .onChange(of: visible.map(\.id)) { _, ids in picked.formIntersection(ids) }
        .sheet(item: $sceneEdit) { s in SceneForm(scene: s, draft: $draft) }
        .sheet(isPresented: $scheduling) { schedulePanel }
        .sheet(isPresented: $fields) { ParameterEditor(draft: $draft, ids: picked) }
        .sheet(isPresented: $columns) { LayoutEditor(layout: $draft.state.layout) }
        .sheet(item: $history) { item in PictureVersions(draft: $draft, item: item) }
        .sheet(item: $task) { p in Review(plan: p) { rows in try adopt(p, rows) } }
        .sheet(isPresented: $analysis) { distribution }
        .confirmationDialog(
            "删除 \(active.count) 镜？\(active.reduce(0){$0+studio.book.uses($1.id).count}) 条排拍转自由事项。",
            isPresented: $deletion, titleVisibility: .visible
        ) {
            Button("删除并保留安排", role: .destructive) {
                studio.checkpoint()
                studio.book.removeShots(Set(active.map(\.id)))
                picked = []
            }
            Button("取消", role: .cancel) {}
        }
    }
    var actions: some View {
        HStack {
            Picker("视图", selection: $draft.state.secondary) {
                Text("分镜表").tag(false)
                Text("故事板").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 160)
            Menu("新建镜头") {
                Button("新建空白镜头") { add(nil) }
                Button("继承上一镜参数") { add((active.last ?? draft.items.last)?.duplicate(true)) }
                Button("复制镜头") { duplicate() }.keyboardShortcut("d").disabled(active.isEmpty)
                Button("从图片新建") { append(chooseImages()) }
            } primaryAction: {
                add(nil)
            }
            Button("新建场次") { sceneEdit = SequenceScene() }
            Menu(filter.isEmpty ? "筛选" : "已筛选") {
                Button("全部") { filter = "" }
                Button("待生成画面") { filter = "待生成画面" }
                Button("有多个版本") { filter = "有多个版本" }
                ForEach(draft.state.scenes) { s in Button(s.name) { filter = s.id.uuidString } }
                ForEach(
                    ["未排期", "已排期"] + (Vocabulary.defaults["优先级"] ?? []) + (Vocabulary.defaults["类型"] ?? []),
                    id: \.self
                ) { f in Button(f) { filter = f } }
            }.fixedSize()
            if !filter.isEmpty {
                Button {
                    filter = ""
                } label: {
                    Label("\(rows.count) 镜", systemImage: "xmark.circle")
                }.buttonStyle(.borderless).help("清除筛选")
            }
            Menu("更多") {
                Button("列与视图") { columns = true }
                Button("镜头分布") { analysis = true }
                Button("全选当前范围") { picked = Set(visible.map(\.id)) }
                Button("清除选择") {
                    picked = []
                    focus(nil)
                }
                Button("批量修改与参数预设") { fields = true }.disabled(active.isEmpty)
            }.fixedSize()
            Spacer()
            if !draft.items.isEmpty {
                let filled = draft.items.filter(\.hasDescription)
                Text("画面 \(filled.filter { !$0.image.isEmpty }.count)/\(filled.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .help("有文字描述的镜头中，已采用画面的数量")
            }
        }.controlSize(.regular)
    }
    var selectionActions: some View {
        HStack {
            Text("已选 \(active.count) 镜").foregroundStyle(.secondary)
            ai
            Button("参数与预设") { fields = true }
            Menu("移到场次") {
                Button("移出场次") { assign(nil) }
                ForEach(draft.state.scenes) { s in Button(s.name) { assign(s.id) } }
            }.fixedSize()
            Button("加入拍摄计划") { scheduling = true }.buttonStyle(.borderedProminent)
            Button("删除", systemImage: "trash") { deletion = true }.labelStyle(.iconOnly)
            Spacer()
        }.controlSize(.small)
    }
    func sceneHeader(_ s: SequenceScene) -> some View {
        HStack {
            Button(s.collapsed ? "展开" : "折叠", systemImage: s.collapsed ? "chevron.right" : "chevron.down") {
                if let i = draft.state.scenes.firstIndex(of: s) { draft.state.scenes[i].collapsed.toggle() }
            }.labelStyle(.iconOnly)
            Text(
                ["第 " + draft.sceneNumber(s.id) + " 场", s.name, s.period, s.interior].filter { !$0.isEmpty }
                    .joined(separator: " · ")
            ).font(.headline).lineLimit(1)
            Button("编辑") { sceneEdit = s }
            Button("插入镜头") { add(Item(detail: Details(scene: s.id))) }
            Button("↑") { shift(s, -1) }
            Button("↓") { shift(s, 1) }
        }.padding(.vertical, 5).buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading).shotRegion(.header(s.id))
    }
    func section(_ id: UUID?, labels: ShotLabels) -> some View {
        let cards = draft.state.secondary
        return LazyVGrid(
            columns: cards
                ? [GridItem(.adaptive(minimum: 260), alignment: .top)]
                : [GridItem(.flexible(), alignment: .leading)],
            spacing: 7
        ) {
            ForEach(rows.filter { $0.info.scene == id }) { shot in
                row(shot, cards, labels).id(shot.id)
            }
        }
    }
    func row(_ shot: Item, _ cards: Bool, _ labels: ShotLabels) -> some View {
        let layout =
            cards
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        let keys = cards ? ["镜号", "画面", "描述", "备注"] : draft.state.layout.columns
        return VStack(alignment: .leading, spacing: 5) {
            layout {
                ForEach(keys, id: \.self) { key in
                    cell(key, shot, cards, labels).frame(width: cards ? nil : width(key), alignment: .leading)
                }
            }
            if cards {
                HStack(spacing: 8) {
                    ForEach(["景别", "焦段", "运镜"], id: \.self) { key in
                        cell(key, shot, false, labels)
                    }
                }.font(.caption).controlSize(.small)
                Divider()
            }
            links(shot)
        }.padding(9).background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).stroke(
                    picked.contains(shot.id) ? Color.accentColor : .clear, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .shotRegion(.row(shot.id))
            .simultaneousGesture(TapGesture().onEnded { select(shot) })
            .contextMenu {
                Button("选中此镜") {
                    picked = [shot.id]
                    focus(shot.id)
                }
                Button("复制镜头") {
                    picked = [shot.id]
                    duplicate()
                }
                Button("向上移动") { moveShot(shot, -1) }
                Button("向下移动") { moveShot(shot, 1) }
                Button("加入拍摄计划") {
                    picked = [shot.id]
                    scheduling = true
                }
            }
    }
    func width(_ key: String) -> CGFloat {
        draft.state.layout.widths[key] ?? ["镜号": 65, "画面": 108, "描述": 181, "备注": 120][key] ?? 84
    }
    @ViewBuilder func cell(_ key: String, _ shot: Item, _ cards: Bool, _ labels: ShotLabels) -> some View {
        let value = Binding<String>(
            get: { draft.items.first { $0.id == shot.id }?[key] ?? "" },
            set: { v in
                if let i = draft.items.firstIndex(where: { $0.id == shot.id }) {
                    if key != "描述" && key != "备注" { studio.checkpoint() }
                    draft.items[i][key] = v
                }
            })
        switch key {
        case "镜号":
            HStack {
                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                Text(labels[shot.id]).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
                if cards {
                    if !shot["成片时长"].isEmpty {
                        Text(shot["成片时长"]).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !shot.image.isEmpty {
                        Text(shot.imageStatus).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                if labels.conflicts.contains(labels[shot.id]) {
                    Image(systemName: "exclamationmark.triangle").help("镜号冲突")
                }
            }.frame(maxWidth: .infinity, minHeight: cards ? 22 : 44, alignment: .leading)
                .contentShape(Rectangle()).help("拖动排序，松开插入，Esc 取消")
                .focusable().focused($rowFocus, equals: shot.id).focusEffectDisabled(picked.contains(shot.id))
                .onKeyPress(.return) {
                    select(shot)
                    return .handled
                }
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down,
                        let current = visible.firstIndex(where: { $0.id == shot.id })
                    else {
                        return
                    }
                    let n = current + (direction == .up ? -1 : 1)
                    if visible.indices.contains(n) {
                        let next = visible[n]
                        select(next)
                        rowFocus = next.id
                        reveal = next.id
                    }
                }
        case "画面":
            Button {
                history = shot
            } label: {
                if cards {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(.quaternary.opacity(0.5))
                        if shot.image.isEmpty {
                            Label(
                                shot.alternatives.isEmpty ? "添加画面" : "从画面历史选用", systemImage: "photo.badge.plus"
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        } else {
                            Thumb(file: shot.image, limit: 960)
                        }
                    }.aspectRatio(16.0 / 9.0, contentMode: .fit).contentShape(Rectangle())
                } else {
                    Thumb(file: shot.image).frame(height: 64)
                }
            }.buttonStyle(.plain).help("查看大图、切换版本或手动导入")
                .accessibilityLabel("第" + labels[shot.id] + "镜画面与历史")
        case "描述", "备注":
            TextField(key, text: value, axis: .vertical).lineLimit(1...5).textFieldStyle(.plain)
                .shotRegion(.editor)
        default:
            VStack(alignment: .leading) {
                ChoiceCell(key: key, value: value, preferred: preferred(key), motion: shot.motion)
                if key == "运镜" && !shot.motion.isEmpty && shot.motion != "固定" {
                    ForEach(["方向", "速度"], id: \.self) { field in
                        ChoiceCell(
                            key: field,
                            value: Binding(
                                get: { shot[field] },
                                set: { v in
                                    studio.checkpoint()
                                    draft.bulk([shot.id], [field: v])
                                }), motion: shot.motion
                        ).font(.caption)
                    }
                }
            }.shotRegion(.editor)
        }
    }
    func preferred(_ key: String) -> [String] {
        if key == "设备" { return project?.resources.filter { $0.kind == "设备" }.map(\.name) ?? [] }
        if key == "焦段" {
            let lens = project?.fields["可用焦段"] ?? ""
            let spans = lens.matches(of: /([0-9]+)\s*[-–—至]\s*([0-9]+)/)
            return (Vocabulary.defaults["焦段"] ?? []).filter { v in
                let value = Int(v.prefix(while: { $0.isNumber })) ?? 0
                return spans.contains { (Int($0.1) ?? 0) <= value && value <= (Int($0.2) ?? 0) }
            } + lens.matches(of: /[0-9]+/).map { String($0.output) + " mm" }
        }
        return []
    }
    func links(_ shot: Item) -> some View {
        let uses = studio.book.uses(shot.id)
        return HStack {
            if let o = shot.info.origin {
                Menu("原文") {
                    Text(o.quote)
                    if let source = studio.book.group(.text, draft.owner).first(where: { $0.id == o.draft }),
                        let block = source.items.first(where: { o.blocks.contains($0.id) })
                    {
                        Button("定位段落") { studio.jump(o.draft, block.id) }
                    } else {
                        Text("原段落已移出或删除，保留原文快照")
                    }
                }.fixedSize()
            }
            if uses.isEmpty {
                Text("未排期").foregroundStyle(.secondary)
            } else {
                Menu("\(uses[0].0.label) · \(uses.count) 次") {
                    ForEach(uses, id: \.1.id) { pair in
                        Button(pair.0.label + " " + pair.1.time + " " + pair.1.info.status) {
                            studio.jump(pair.0.id, pair.1.id)
                        }
                    }
                }.fixedSize()
            }
            Button(shot.versions.count > 1 ? "对比 \(shot.versions.count) 版" : "画面与参考") { history = shot }
            if shot.hasDescription {
                Menu("生成", systemImage: "sparkles") {
                    Button("黑白线稿") { task = RequestPlan.drawing(draft, [shot], studio, detailed: false) }
                    Button("电影感精绘") { task = RequestPlan.drawing(draft, [shot], studio, detailed: true) }
                    Button("线稿与精绘对比") { task = RequestPlan.comparison(draft, shot, studio) }
                }.fixedSize()
            }
            if !shot["优先级"].isEmpty { Text(shot["优先级"]).foregroundStyle(Vocabulary.tone(shot["优先级"])) }
        }.font(.caption).controlSize(.mini).buttonStyle(.borderless).shotRegion(.editor)
    }
    // A selection is navigation. It must not consume an undo step or discard a pending redo.
    func focus(_ id: UUID?) {
        if let i = studio.book.current, studio.book.drafts[i].id == draft.id, draft.state.focus != id {
            studio.book.drafts[i].state.focus = id
        }
    }
    func select(_ item: Item) {
        let shots = visible
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        if flags.contains(.shift),
            let i = shots.firstIndex(where: { $0.id == draft.state.focus }),
            let j = shots.firstIndex(where: { $0.id == item.id })
        {
            picked = Set(shots[min(i, j)...max(i, j)].map(\.id))
        } else if flags.contains(.command) {
            if !picked.insert(item.id).inserted { picked.remove(item.id) }
        } else {
            picked = [item.id]
        }
        focus(picked.contains(item.id) ? item.id : active.last?.id)
    }
    func reorder(_ ids: Set<UUID>, _ insertion: ShotInsertion, _ source: UUID) {
        guard var next = draft.reordering(ids, to: insertion) else { return }
        next.state.focus = source
        studio.checkpoint()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
            draft = next
            picked = ids
        }
    }
    func moveShot(_ item: Item, _ step: Int) {
        let shots = visible.filter { $0.info.scene == item.info.scene }
        guard let i = shots.firstIndex(where: { $0.id == item.id }), shots.indices.contains(i + step)
        else { return }
        let target = shots[i + step].id
        reorder([item.id], step < 0 ? .before(target) : .after(target), item.id)
        reveal = item.id
    }
    func add(_ value: Item?) {
        studio.checkpoint()
        let item = value ?? Item(detail: Details(scene: active.last?.info.scene))
        draft.items.append(item)
        draft.orderScenes()
        picked = [item.id]
        draft.state.focus = item.id
        if let i = draft.state.scenes.firstIndex(where: { $0.id == item.info.scene && $0.collapsed }) {
            draft.state.scenes[i].collapsed = false
        }
        filter = ""
        reveal = item.id
    }
    func duplicate() {
        studio.checkpoint()
        let copies = active.map { $0.duplicate(false) }
        draft.items += copies
        draft.orderScenes()
        picked = Set(copies.map(\.id))
        draft.state.focus = copies.first?.id
        reveal = copies.first?.id
    }
    func append(_ files: [URL]) {
        studio.checkpoint()
        for url in files {
            do { draft.items.append(Item(image: try studio.copyImage(url))) } catch {
                studio.error = error.localizedDescription
            }
        }
    }
    func assign(_ id: UUID?) {
        studio.checkpoint()
        for i in draft.items.indices where picked.contains(draft.items[i].id) { draft.items[i].info.scene = id }
        draft.orderScenes()
    }
    func shift(_ scene: SequenceScene, _ delta: Int) {
        if let i = draft.state.scenes.firstIndex(of: scene), draft.state.scenes.indices.contains(i + delta) {
            studio.checkpoint()
            draft.state.scenes.swapAt(i, i + delta)
            draft.orderScenes()
        }
    }
    var schedulePanel: some View {
        VStack {
            Picker("拍摄日", selection: $existing) {
                Text("新建拍摄日").tag(UUID?.none)
                ForEach(days) { d in Text(d.label + " " + d.date).tag(Optional(d.id)) }
            }
            ChoiceCell(key: "机号", value: $camera)
            List(active) { s in
                Text(draft.number(s) + " " + s.text + " · 已安排 \(studio.book.uses(s.id).count) 次")
            }
            HStack {
                Button("取消") { scheduling = false }
                Spacer()
                Button("确认追加（含重复排拍）") {
                    let selected = active
                    let owner = draft.owner
                    studio.checkpoint()
                    let id = studio.book.arrange(selected, owner: owner, day: existing, camera: camera)
                    scheduling = false
                    studio.jump(id, studio.book.drafts.first { $0.id == id }?.items.last?.id)
                }
            }
        }.padding().frame(width: 460, height: 350)
    }
    var distribution: some View {
        VStack(alignment: .leading) {
            Text("当前筛选 · \(rows.count) 镜").font(.title2.bold())
            ForEach(["景别", "焦段", "运镜"], id: \.self) { key in
                let values = rows.map { s in
                    s[key].isEmpty ? "未填" : key == "运镜" && s.motion != "固定" ? "运动" : s[key]
                }
                let groups = Dictionary(grouping: values, by: { $0 })
                Text(
                    key + "　"
                        + groups.keys.sorted().map { $0 + " \(groups[$0]?.count ?? 0)" }.joined(
                            separator: " · "))
            }
            Text("空镜 \(rows.filter{Vocabulary.tags($0["类型"]).contains("空镜")}.count) · 复合运镜按运动一镜计")
            Button("完成") { analysis = false }
        }.padding(22).frame(width: 430)
    }
}
extension Book {
    mutating func arrange(_ shots: [Item], owner: UUID?, day: UUID?, camera: String) -> UUID {
        let rows = shots.map { Item(source: $0.id, detail: Details(snapshot: shotName($0.id), camera: camera)) }
        if let i = drafts.firstIndex(where: { $0.kind == .plan && $0.owner == owner && $0.id == day }) {
            drafts[i].items += rows
            return drafts[i].id
        }
        var d = Draft(
            kind: .plan, title: String(format: "DAY %02d", group(.plan, owner).count + 1),
            project: project(owner)?.name ?? "", items: rows)
        d.state.owner = owner
        drafts.insert(d, at: 0)
        return d.id
    }
}
