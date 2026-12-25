import SwiftUI

struct DayView: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var task: RequestPlan?
    @State var library = true
    @State var checked = Set<UUID>()
    @State var removing: Item?
    @State var setupRow: Item?
    @State var checks = false
    @State var search = ""
    @State var unplanned = false
    @State var board: UUID?
    @State var scene: UUID?
    @State var expanded = Set<UUID>()
    var boards: [Draft] { studio.book.group(.shots, draft.owner) }
    var shots: [Item] { boards.flatMap(\.items) }
    var body: some View {
        VStack {
            HStack {
                Picker("拍摄日", selection: $draft.state.secondary) {
                    Text("① 拍摄计划").tag(false)
                    Text("② 通告单").tag(true)
                }.pickerStyle(.segmented).frame(width: 224).labelsHidden()
                if !draft.state.secondary {
                    Menu("添加事项") {
                        ForEach(Vocabulary.defaults["事项"] ?? [], id: \.self) { name in
                            Button(name) {
                                studio.checkpoint()
                                let row = Item(text: name)
                                draft.items.append(row)
                                draft.state.focus = row.id
                            }
                        }
                    }.fixedSize()
                    Menu("检查") {
                        Button("本地检查") { checks = true }
                        Button("AI 排期建议") { prepare(.planning) }
                        Button("AI 器材与布光") { prepare(.lighting) }
                    }.fixedSize()
                    Button("生成通告") {
                        studio.checkpoint()
                        if draft.state.notices.isEmpty {
                            draft.generate(studio.book.noticeBase(draft))
                        } else {
                            draft.state.secondary = true
                        }
                    }
                    Toggle("镜头库", isOn: $library).toggleStyle(.button)
                }
                Spacer()
            }
            if draft.state.secondary {
                CallSheet(draft: $draft)
            } else {
                HStack(alignment: .top) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack {
                                ForEach($draft.items) { $row in planRow($row).id(row.id) }
                                Text("拖到末尾 · 可重复排拍").font(.caption).foregroundStyle(.secondary).frame(
                                    maxWidth: .infinity, minHeight: 46
                                ).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                                    .dropDestination(for: String.self) { v, _ in drop(v, nil) }
                            }
                        }.onChange(of: draft.state.focus, initial: true) { _, id in
                            if let id {
                                expanded.insert(id)
                                proxy.scrollTo(id, anchor: .center)
                            }
                        }
                    }
                    if library {
                        Divider()
                        shelf.frame(width: 186)
                    }
                }
            }
        }.sheet(isPresented: $checks) { diagnostics }
            .sheet(item: $task) { p in Review(plan: p) { rows in try acceptPlan(p, rows) } }
            .sheet(item: $setupRow) { row in SetupChooser(draft: $draft, row: row) }
            .confirmationDialog(
                "移除 1 条安排？原分镜、Setup 和已有通告保留。",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { r in
                Button("移除", role: .destructive) {
                    studio.checkpoint()
                    draft.items.removeAll { $0.id == r.id }
                }
            }
    }
    var diagnostics: some View {
        VStack {
            Text("本地检查 · 点击定位").font(.headline)
            List {
                ForEach(studio.book.issues(draft).indices, id: \.self) { i in
                    let issue = studio.book.issues(draft)[i]
                    Button(issue.1 + "　" + (draft.items.first { $0.id == issue.0 }?.time ?? "")) {
                        draft.state.focus = issue.0
                        expanded.insert(issue.0)
                        checks = false
                    }
                }
                ForEach(shots.filter { $0["优先级"] == "必拍" && studio.book.uses($0.id).isEmpty }) { s in
                    Button("未排必拍 · 点击追加　" + studio.book.shotName(s.id)) {
                        append([s.id])
                        checks = false
                    }
                }
            }
            Text("只比较可解析时段。单个时间只检查同一时刻，不推断工时。").font(.caption)
            Button("完成") { checks = false }
        }.padding().frame(width: 470, height: 360)
    }
    var shelf: some View {
        VStack(alignment: .leading) {
            Text("镜头库 · " + studio.book.name(draft.owner)).font(.headline).lineLimit(1)
            TextField("搜索场镜号或描述", text: $search)
            Picker("分镜", selection: $board) {
                Text("全部分镜").tag(UUID?.none)
                ForEach(boards) { d in Text(d.label).tag(Optional(d.id)) }
            }.labelsHidden().onChange(of: board) { _, _ in scene = nil }
            Picker("场次", selection: $scene) {
                Text("全部场次").tag(UUID?.none)
                ForEach(boards.filter { board == nil || $0.id == board }.flatMap { $0.state.scenes }) { s in
                    Text(s.name).tag(Optional(s.id))
                }
            }.labelsHidden()
            Toggle("仅未排", isOn: $unplanned)
            Button("追加选中 \(checked.count) 镜") {
                append(shots.filter { checked.contains($0.id) }.map(\.id))
                checked = []
            }.disabled(checked.isEmpty)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(boards.filter { board == nil || $0.id == board }) { d in
                        Text(d.label).font(.caption.bold())
                        ForEach(d.items.filter { matches($0) }) { s in
                            HStack {
                                Toggle(
                                    "选择",
                                    isOn: Binding(
                                        get: { checked.contains(s.id) },
                                        set: { v in if v { checked.insert(s.id) } else { checked.remove(s.id) }
                                        })
                                ).labelsHidden()
                                Thumb(file: s.image).frame(width: 48, height: 36)
                                Text(d.number(s) + " " + s["优先级"] + " · \(studio.book.uses(s.id).count)次").font(
                                    .caption)
                                Button("+") { append([s.id]) }
                            }.draggable(s.id.uuidString)
                            Text(s.text).lineLimit(2).font(.caption)
                            Divider()
                        }
                    }
                }
            }
        }.controlSize(.small)
    }
    func matches(_ item: Item) -> Bool {
        (scene == nil || item.info.scene == scene) && (!unplanned || studio.book.uses(item.id).isEmpty)
            && (search.isEmpty || studio.book.shotName(item.id).localizedCaseInsensitiveContains(search))
    }
    func planRow(_ b: Binding<Item>) -> some View {
        let r = b.wrappedValue
        let shot = shots.first { $0.id == r.source }
        let setup = draft.state.setups.first { $0.id == r.info.setup }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "line.3.horizontal").draggable(r.id.uuidString)
                TextField("时段", text: b.time).frame(width: 108).disabled(r.info.locked)
                TextField("地点", text: b.place)
                ChoiceCell(key: "执行状态", value: b.info.status).frame(width: 70)
                Button("详情", systemImage: expanded.contains(r.id) ? "chevron.up" : "chevron.down") {
                    if !expanded.insert(r.id).inserted { expanded.remove(r.id) }
                }.labelStyle(.iconOnly)
                Button("删除", systemImage: "trash") { removing = r }.labelStyle(.iconOnly)
            }
            if let shot, let d = boards.first(where: { $0.items.contains(shot) }) {
                HStack {
                    Thumb(file: shot.image).frame(width: 56, height: 34)
                    Button(d.number(shot) + " " + shot.text) { studio.jump(d.id, shot.id) }.lineLimit(2)
                        .buttonStyle(.link)
                    Text(shot["优先级"]).foregroundStyle(Vocabulary.tone(shot["优先级"]))
                }
            }
            HStack {
                TextField("事项或现场临时镜头", text: b.text, axis: .vertical)
                ChoiceCell(key: "机号", value: b.info.camera).frame(width: 70)
                Button(setup?.name ?? "机位灯光图") { setupRow = r }.lineLimit(1)
            }
            if expanded.contains(r.id) {
                TextField("内部备注 · 不进入通告", text: b.note, axis: .vertical)
                if draft.owner != nil {
                    HStack {
                        ResourcePicker(
                            owner: draft.owner, kind: "地点",
                            ids: Binding(
                                get: { [r.info.location].compactMap { $0 } },
                                set: { v in
                                    b.info.location.wrappedValue = v.first
                                    b.place.wrappedValue =
                                        studio.book.project(draft.owner)?.resources.first { $0.id == v.first }?
                                        .name ?? ""
                                }), single: true)
                        ResourcePicker(owner: draft.owner, kind: "人物", ids: b.info.personnel)
                        Text("摄影师")
                        ResourcePicker(owner: draft.owner, kind: "成员", ids: b.info.photographers)
                    }
                }
                HStack {
                    Toggle("锁定时间", isOn: b.info.locked)
                    Toggle("接受重叠", isOn: b.info.accepted)
                    if let shot {
                        Menu("另排补拍") {
                            Button("新建拍摄日") { reschedule(shot, r, nil) }
                            ForEach(studio.book.group(.plan, draft.owner).filter { $0.id != draft.id }) { d in
                                Button(d.label) { reschedule(shot, r, d.id) }
                            }
                        }.fixedSize()
                    }
                }
            }
        }.controlSize(.small).padding(10).background(
            .background.secondary, in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8).stroke(draft.state.focus == r.id ? Color.accentColor : .clear)
        }
        .dropDestination(for: String.self) { v, _ in drop(v, r.id) }
    }
    func reschedule(_ shot: Item, _ row: Item, _ id: UUID?) {
        studio.checkpoint()
        let next = studio.book.arrange([shot], owner: draft.owner, day: id, camera: row.info.camera)
        if var setup = draft.state.setups.first(where: { $0.id == row.info.setup }),
            let i = studio.book.drafts.firstIndex(where: { $0.id == next })
        {
            setup.id = UUID()
            studio.book.drafts[i].state.setups.append(setup)
            let j = studio.book.drafts[i].items.count - 1
            studio.book.drafts[i].items[j].info.setup = setup.id
        }
        studio.jump(next, studio.book.drafts.first { $0.id == next }?.items.last?.id)
    }
    func append(_ ids: [UUID]) {
        studio.checkpoint()
        let list = ids.map { Item(source: $0, detail: Details(snapshot: studio.book.shotName($0))) }
        draft.items += list
        draft.state.focus = list.last?.id
    }
    func drop(_ strings: [String], _ before: UUID?) -> Bool {
        guard let id = strings.first.flatMap(UUID.init(uuidString:)), id != before else { return false }
        let row: Item
        if let i = draft.items.firstIndex(where: { $0.id == id }) {
            studio.checkpoint()
            row = draft.items.remove(at: i)
        } else if shots.contains(where: { $0.id == id }) {
            studio.checkpoint()
            row = Item(source: id, detail: Details(snapshot: studio.book.shotName(id)))
        } else {
            return false
        }
        draft.items.insert(row, at: draft.items.firstIndex(where: { $0.id == before }) ?? draft.items.count)
        draft.state.focus = row.id
        return true
    }
}
