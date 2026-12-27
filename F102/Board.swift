import SwiftUI

struct ResourcePicker: View {
    @EnvironmentObject var studio: Studio
    var owner: UUID?
    var kind: String
    @Binding var ids: [UUID]
    var single = false
    @State var query = ""
    @State var show = false
    var resources: [Resource] { studio.book.resources(owner).filter { $0.kind == kind } }
    var body: some View {
        Button(
            ids.isEmpty
                ? "选择" + kind : resources.filter { ids.contains($0.id) }.map(\.name).joined(separator: "、")
        ) { show = true }.lineLimit(1)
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
                            } else if owner == nil {
                                var p = studio.book.production(nil)
                                let r = Resource(kind: kind, name: query)
                                p.localResources = (p.localResources ?? []) + [r]
                                studio.book.setProduction(p)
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
    @State var crossScene: Draft?
    @State private var allocationReview: DayReview?
    @State private var insertionAfter: UUID?
    @State var repeatShoot = false
    @State private var mouseListener: Any?
    @State var omitConfirm = false
    @State var fields = false
    @State var columns = false
    @State var analysis = false
    @State var task: RequestPlan?
    var rows: [Item] {
        let plans = filter == "未排期" || filter == "已排期" ? days : []
        let scheduled = Set(plans.flatMap(\.items).filter { $0.info.status != "取消" }.compactMap(\.source))
        return draft.items.filter { item in
            if filter == "待生成画面" { return item.hasDescription && item.image.isEmpty }
            if filter == "有多个版本" { return item.versions.count > 1 }
            if filter == "未排期" || filter == "已排期" {
                return !scheduled.contains(item.id) == (filter == "未排期")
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
    var days: [Draft] { studio.book.days(draft.owner) }
    var body: some View {
        let labels = ShotLabels(draft)
        VStack(spacing: 0) {
            WorkHeader(title: draft.label) { actions }
            WorkSplit(show: studio.showInspector) {
                VStack(spacing: 0) {
                    selectionActions
                    Divider()
                    shotTable(labels)
                }
            } inspector: {
                shotInspector
            }
        }
        .onAppear {
            filter = draft.state.boardFilter ?? ""
            let port = viewport
            if mouseListener == nil {
                mouseListener = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
                    [weak port] event in
                    if event.window === port?.probe?.window { port?.clickFlags = event.modifierFlags }
                    return event
                }
            }
        }.onDisappear {
            if let listener = mouseListener {
                NSEvent.removeMonitor(listener)
                mouseListener = nil
            }
        }
        .onChange(of: draft.state.scenes.map(\.id)) { old, new in
            if let id = UUID(uuidString: filter), old.contains(id), !new.contains(id) { filter = "" }
        }
        .onChange(of: filter) { _, v in
            if let i = studio.book.current, studio.book.drafts[i].id == draft.id {
                studio.book.drafts[i].state.boardFilter = v
            }
        }
        .confirmationDialog(
            "跨场会改变叙事归属，排拍顺序不变，跨场组条将按场拆分并核对工时。锁号和历史通告保留。",
            isPresented: Binding(get: { crossScene != nil }, set: { if !$0 { crossScene = nil } }),
            titleVisibility: .visible, presenting: crossScene
        ) { next in
            Button("确认移到其他场次") { commitMove(next) }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            "保留原编号、计划与历史通告。请在排期板核对受影响的未来安排。", isPresented: $omitConfirm, titleVisibility: .visible
        ) {
            Button(active.allSatisfy { $0.info.omitted == true } ? "恢复镜头" : "标记已删减") {
                let omit = !active.allSatisfy { $0.info.omitted == true }
                var value = draft
                for i in value.items.indices where picked.contains(value.items[i].id) {
                    value.items[i].info.omitted = omit
                }
                studio.checkpoint()
                draft = value
            }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: visible.map(\.id)) { _, ids in picked.formIntersection(ids) }
        .sheet(item: $sceneEdit, onDismiss: { insertionAfter = nil }) { s in
            SceneForm(scene: s, draft: $draft, after: insertionAfter)
        }
        .sheet(item: $allocationReview) { review in DayReviewSheet(review: review) }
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
    func shotTable(_ labels: ShotLabels) -> some View {
        ScrollViewReader { proxy in
            ScrollView(draft.state.secondary ? .vertical : [.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 3) {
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
    var actions: some View {
        HStack(spacing: 8) {
            DraftTitleButton(draft: $draft)
            Picker("视图", selection: $draft.state.secondary) {
                Text("分镜表").tag(false)
                Text("故事板").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 160)
            Menu("新建镜头") {
                Button("新建场次") { sceneEdit = SequenceScene() }
                Button("新建空白镜头") { add(nil) }
                Button("继承上一镜参数") { add((active.last ?? draft.items.last)?.duplicate(true)) }
                Button("复制镜头") { duplicate() }.keyboardShortcut("d").disabled(active.isEmpty)
                Button("从图片新建") { append(chooseImages()) }
            } primaryAction: {
                add(nil)
            }.fixedSize()
            ScopeButton(owner: draft.owner)
            ai.labelStyle(.iconOnly).menuStyle(.borderlessButton).help("AI 分镜")
            DraftOutput(draft: draft)
            InspectorButton()
        }
    }
    var selectionActions: some View {
        HStack(spacing: 10) {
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
                Button("新建场次") { sceneEdit = SequenceScene() }
                Button("稿件信息与镜头统计") { analysis = true }
                Menu("移到场次") {
                    Button("移出场次") { assign(nil) }
                    ForEach(draft.state.scenes) { s in Button(s.name) { assign(s.id) } }
                }.disabled(active.isEmpty)
                Button("加入拍摄计划…") { scheduling = true }.disabled(active.isEmpty)
                Button("删减或恢复镜头…") { omitConfirm = true }.disabled(active.isEmpty)
                Button("删除镜头…", role: .destructive) { deletion = true }
                    .disabled(active.isEmpty || draft.state.numberLocked == true)
                Divider()
                Button("列与视图") { columns = true }

                Button("全选当前范围") { picked = Set(visible.map(\.id)) }
                Button("清除选择") {
                    picked = []
                    focus(nil)
                }
                Button("批量修改与参数预设") { fields = true }.disabled(active.isEmpty)
            }.fixedSize()
            let described = draft.items.filter(\.hasDescription)
            Text(
                active.isEmpty
                    ? "\(rows.count) 镜  ·  画面 \(described.filter { !$0.image.isEmpty }.count)/\(described.count)"
                    : "已选 \(active.count) 镜"
            )
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            Button("加入排期板") { sendToBoard(nil) }.disabled(active.isEmpty).buttonStyle(.borderedProminent)
            Button("安排至…") { scheduling = true }.disabled(active.isEmpty)
        }.padding(.horizontal, 12).frame(height: 39).controlSize(.small)
    }
    func sceneHeader(_ s: SequenceScene) -> some View {
        HStack {
            Button(s.collapsed ? "展开" : "折叠", systemImage: s.collapsed ? "chevron.right" : "chevron.down") {
                if let i = draft.state.scenes.firstIndex(of: s) { draft.state.scenes[i].collapsed.toggle() }
            }.labelStyle(.iconOnly)
            let label = ["第 " + draft.sceneNumber(s.id) + " 场", s.name, s.interior, s.period].filter {
                !$0.isEmpty
            }.joined(separator: " · ")
            Text(label).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).help(label)
            if s.omitted == true { Text("已删减").font(.caption).foregroundStyle(.orange) }
            Spacer(minLength: 8)
            Button("插入镜头", systemImage: "plus") { add(Item(detail: Details(scene: s.id))) }
                .labelStyle(.iconOnly).help("在场内插入镜头")
            Menu {
                Button("编辑场次…") { sceneEdit = s }
                Button("在下方插入场次") {
                    var next = draft
                    let id = next.insertScene(after: s.id)
                    insertionAfter = s.id
                    sceneEdit = next.state.scenes.first { $0.id == id }
                }
                Button("上移场次") { shift(s, -1) }
                Button("下移场次") { shift(s, 1) }
                Button("查看顺场表") { studio.openProduction(draft.owner, view: .scenes, focus: s.id) }
            } label: {
                Label("场次操作", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize().help("场次操作")
        }.padding(.vertical, 6).padding(.horizontal, 8).buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.07)).shotRegion(.header(s.id))
    }
    func section(_ id: UUID?, labels: ShotLabels) -> some View {
        let cards = draft.state.secondary
        let members = rows.filter { $0.info.scene == id }
        let single = cards && members.count == 1
        return LazyVGrid(
            columns: cards && !single
                ? [GridItem(.adaptive(minimum: 260), alignment: .top)]
                : [GridItem(.flexible(), alignment: .leading)],
            spacing: cards ? 12 : 1
        ) {
            ForEach(members) { shot in
                row(shot, cards, labels, single: single).id(shot.id)
            }
        }
    }
    func row(_ shot: Item, _ cards: Bool, _ labels: ShotLabels, single: Bool) -> some View {
        let layout =
            cards
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        let keys = cards ? ["镜号", "画面", "描述", "备注"] : draft.state.layout.columns
        return VStack(alignment: .leading, spacing: 5) {
            if single {
                HStack(alignment: .top, spacing: 16) {
                    cell("画面", shot, true, labels).frame(maxWidth: 400)
                    VStack(alignment: .leading, spacing: 10) {
                        cell("镜号", shot, true, labels)
                        cell("描述", shot, true, labels).font(.headline)
                        cell("备注", shot, true, labels)
                        ForEach(["景别", "焦段", "运镜"], id: \.self) { key in
                            LabeledContent(key) { cell(key, shot, false, labels) }.font(.callout)
                        }
                    }.frame(minWidth: 156, maxWidth: 310)
                }
            } else {
                layout {
                    ForEach(keys, id: \.self) { key in
                        cell(key, shot, cards, labels).frame(
                            width: cards ? nil : width(key), alignment: .leading)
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
            }
            if shot.info.omitted == true { Text("已删减 · 保留编号").font(.caption).foregroundStyle(.orange) }
        }.padding(.horizontal, 9).padding(.vertical, cards ? 10 : 5)
            .background(
                picked.contains(shot.id)
                    ? Color.accentColor.opacity(0.11) : Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: cards ? 8 : 0)
            )
            .overlay(alignment: .leading) { if picked.contains(shot.id) { Color.accentColor.frame(width: 3) } }
            .overlay(alignment: .bottom) { if !cards { Divider() } }
            .contentShape(Rectangle())
            .shotRegion(.row(shot.id))
            .simultaneousGesture(TapGesture().onEnded { select(shot) })
            .contextMenu {
                Button("画面与参考") { history = shot }
                Button("加入排期板") {
                    picked = [shot.id]
                    sendToBoard(nil)
                }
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
        draft.state.layout.widths[key] ?? ["镜号": 86, "画面": 92, "描述": 173, "备注": 103][key] ?? 72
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
                Text(labels[shot.id]).font(.headline.monospacedDigit()).lineLimit(1).help(labels[shot.id])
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
                .contentShape(Rectangle()).help(labels[shot.id] + " · 拖动排序，松开插入，Esc 取消")
                .focusable().focused($rowFocus, equals: shot.id).focusEffectDisabled(picked.contains(shot.id))
                .onKeyPress(.return) {
                    select(shot)
                    history = shot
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
                    Thumb(file: shot.image).frame(height: 50)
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
    // A selection is navigation. It must not consume an undo step or discard a pending redo.
    func focus(_ id: UUID?) {
        if let i = studio.book.current, studio.book.drafts[i].id == draft.id, draft.state.focus != id {
            studio.book.drafts[i].state.focus = id
        }
    }
    func select(_ item: Item) {
        let shots = visible
        let flags = viewport.clickFlags ?? NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        viewport.clickFlags = nil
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
        let oldScenes = Dictionary(uniqueKeysWithValues: draft.items.map { ($0.id, $0.info.scene) })
        if next.items.contains(where: { ids.contains($0.id) && (oldScenes[$0.id] ?? nil) != $0.info.scene }) {
            crossScene = next
            return
        }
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
        var next = draft
        if draft.state.numberLocked == true,
            let i = next.items.firstIndex(where: {
                $0.id == draft.state.focus && $0.info.scene == item.info.scene
            })
        {
            next.items.insert(item, at: i + 1)
        } else {
            next.items.append(item)
        }
        next.orderScenes()
        draft = next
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
    private func commitMove(_ next: Draft) {
        let review = DayReview(title: "跨场移镜 · 核对组条工时", original: studio.book, owner: draft.owner) {
            book, minutes in
            try book.applyBoardRevision(next, allocations: minutes)
        }
        do {
            let updated = try review.candidate([:])
            studio.perform { $0 = updated }
        } catch is SplitAllocation {
            allocationReview = review
        } catch { studio.error = error.localizedDescription }
    }
    func assign(_ id: UUID?) {
        var next = draft
        for i in next.items.indices where picked.contains(next.items[i].id) { next.items[i].info.scene = id }
        next.orderScenes()
        if next != draft { crossScene = next }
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
            SheetHeading(title: "安排所选镜头")
            Toggle("另排补拍 · 保留原有记录", isOn: $repeatShoot)
            Picker("拍摄日", selection: $existing) {
                Text("新建拍摄日").tag(UUID?.none)
                ForEach(days) { d in Text(d.label + " " + d.date).tag(Optional(d.id)) }
            }
            ChoiceCell(key: "机号", value: $camera)
            List(active) { s in
                Text(draft.number(s) + " " + s.text + " · 已安排 \(studio.book.activeUses(s.id).count) 次")
            }
            HStack {
                Button("取消") { scheduling = false }
                Spacer()
                Button(repeatShoot ? "确认另排补拍" : "安排未覆盖镜头") {
                    sendToBoard(existing, dayMode: true)
                }.keyboardShortcut(.defaultAction)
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
        registerDay(d)
        drafts.insert(d, at: 0)
        return d.id
    }
}
