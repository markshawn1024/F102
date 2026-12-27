import SwiftUI
import UniformTypeIdentifiers

struct ManuscriptText: NSViewRepresentable {
    @Binding var text: String
    var select: (NSRange) -> Void
    class Editor: NSObject, NSTextViewDelegate {
        var parent: ManuscriptText
        init(_ parent: ManuscriptText) { self.parent = parent }
        func textDidChange(_ n: Notification) {
            if let v = n.object as? NSTextView, !v.hasMarkedText() {
                parent.text = v.string
                parent.select(NSRange(location: 0, length: 0))
            }
        }
        func textViewDidChangeSelection(_ n: Notification) {
            guard let view = n.object as? NSTextView, view.window?.firstResponder === view else { return }
            if !view.hasMarkedText() { parent.select(view.selectedRange()) }
        }
    }
    func makeCoordinator() -> Editor { Editor(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isRichText = false
        view.allowsUndo = true
        view.delegate = context.coordinator
        view.font = .systemFont(ofSize: 15)
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.textContainerInset = NSSize(width: 8, height: 10)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let v = scroll.documentView as? NSTextView, v.string != text, !v.hasMarkedText() { v.string = text }
    }
}

struct Diagram: Identifiable, View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    let id: String
    var title = "图片预览"
    @State var zoom: CGFloat = 1
    var body: some View {
        VStack {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Button("适应窗口") { zoom = 1 }
                Button("放大") { zoom = min(8, zoom * 1.4) }
                Button("打印") { paper().output(printing: true) }
                Button("导出 PDF") { paper().output() }
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if let img = NSImage(contentsOf: studio.url(id)) {
                GeometryReader { geo in
                    ScrollView([.vertical, .horizontal]) {
                        Image(nsImage: img).resizable().scaledToFit().frame(
                            width: geo.size.width * zoom, height: geo.size.height * zoom)
                    }
                }
            } else {
                Text("参考图读取失败")
            }
        }.padding().frame(minWidth: 740, minHeight: 520)
    }
    func paper() -> Paper {
        Paper(
            Draft(kind: .text, title: title, items: [Item(image: id)]), studio,
            title == "图片预览" ? .writing : .diagram)
    }
}
@MainActor func chooseImages() -> [URL] {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg]
    panel.allowsMultipleSelection = true
    return panel.runModal() == .OK ? panel.urls : []
}
extension Book {
    func looks(_ owner: UUID?) -> [Look] { group(.text, owner).flatMap { $0.state.references } }
    func chosen(_ board: Draft, _ item: Item) -> [Look] {
        guard item.info.referenceMode != "停用" else { return [] }
        var ids = project(board.owner)?.references ?? []
        ids += board.state.scenes.first { $0.id == item.info.scene }?.references ?? []
        if item.info.referenceMode == "补充" { ids += item.info.references }
        return looks(board.owner).filter { ids.contains($0.id) }
    }
    func children(_ id: UUID) -> [(Draft, Item)] {
        guard let text = drafts.first(where: { $0.kind == .text && $0.items.contains { $0.id == id } }) else {
            return []
        }
        return group(.shots, text.owner).flatMap { d in
            d.items.filter { $0.info.origin?.draft == text.id && $0.info.origin?.blocks.contains(id) == true }
                .map { (d, $0) }
        }
    }
}
extension Draft {
    mutating func place(_ look: Look) {
        let n = state.mood.elements.count
        let x = Double(n % 3 - 1) * 180 - state.mood.pan.x / state.mood.zoom
        let y = Double(n / 3) * 154 - state.mood.pan.y / state.mood.zoom
        state.mood.elements.append(
            Element(
                kind: "参考图", label: look.caption, x: x, y: y, w: 172, h: 138, group: look.group,
                image: look.image, reference: look.id))
    }
    func origin(_ ids: Set<UUID>, range: NSRange?) -> Origin? {
        let blocks = items.filter { ids.contains($0.id) }
        var text = blocks.map(\.text).joined(separator: "\n")
        if let range {
            guard blocks.count == 1, range.length > 0, let r = Range(range, in: text) else { return nil }
            text = String(text[r])
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        return Origin(draft: id, blocks: blocks.map(\.id), quote: text)
    }
}
struct ReferencePicker: View {
    let looks: [Look]
    @Binding var ids: [UUID]
    var body: some View {
        Menu("参考 · \(ids.count)") {
            if looks.isEmpty { Text("先在 Moodboard 中添加") }
            ForEach(Set(looks.map(\.group).filter { !$0.isEmpty }).sorted(), id: \.self) { g in
                Button("整组 · " + g) { ids = Array(Set(ids + looks.filter { $0.group == g }.map(\.id))) }
            }
            ForEach(looks) { r in
                Button((ids.contains(r.id) ? "✓ " : "") + r.purpose + " · " + r.caption) {
                    if ids.contains(r.id) { ids.removeAll { $0 == r.id } } else { ids.append(r.id) }
                }
            }
            Button("清空") { ids = [] }
        }.fixedSize()
    }
}
struct Writing: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var reveal: UUID?
    @State var preview: Diagram?
    @State var range: NSRange?
    @State var picked = Set<UUID>()
    @State var removing: Item?
    @State var split = false
    @State var proposals: [Proposal] = []
    @State var task: RequestPlan?
    @State var destination: UUID?
    @State var scene: UUID?
    @State var sceneName = ""
    @State var sceneNo = ""
    @State var captured: Origin?
    @State var selectedRange: NSRange?
    @State var result = ""
    @State var showResult = false
    var origin: Origin? { draft.origin(picked, range: range) }
    var boards: [Draft] { studio.book.group(.shots, draft.owner) }
    var body: some View {
        VStack(spacing: 0) {
            WorkHeader(title: draft.label) {
                DraftTitleButton(draft: $draft)
                Picker("视图", selection: $draft.state.secondary) {
                    Text("创作稿").tag(false)
                    Text("Moodboard").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 175)
                if !draft.state.secondary {
                    Menu("插入", systemImage: "plus") {
                        Button("文字块") { addBlock() }
                        Button("插入图片") { insert(chooseImages()) }
                        Button("导入纯文本或 Markdown…") { importText() }
                        Divider()
                        ForEach(["文学脚本", "采访提纲"], id: \.self) { name in
                            Button("追加" + name) {
                                studio.checkpoint()
                                draft.items += Templates.blocks(name)
                            }
                        }
                    } primaryAction: {
                        addBlock()
                    }
                    Menu("创建镜头") {
                        Button("单镜预览") { start(false) }
                        Button("按句拆分") { start(true) }
                        Button("AI 拆镜") { prepare("拆分镜头") }
                    }.disabled(origin == nil).fixedSize().buttonStyle(.borderedProminent)
                    Menu("AI 写作", systemImage: "sparkles") {
                        ForEach(Self.tasks, id: \.self) { name in Button(name) { prepare(name) } }
                    }.labelStyle(.iconOnly).fixedSize().help("AI 写作")
                }
                DraftOutput(draft: draft)
                if !draft.state.secondary { InspectorButton() }
            }
            if draft.state.secondary {
                Mood(draft: $draft).padding(12)
            } else {
                WorkSplit(show: studio.showInspector) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach($draft.items) { $item in block($item).id(item.id) }
                                if draft.items.isEmpty { Button("添加首段") { addBlock() }.padding(24) }
                            }.padding(.horizontal, 16).padding(.vertical, 8)
                        }
                        .onAppear { if let id = draft.state.focus { proxy.scrollTo(id) } }
                        .onChange(of: reveal) { _, id in
                            if let id {
                                proxy.scrollTo(id)
                                reveal = nil
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            insert(urls)
                            return true
                        }
                    }
                } inspector: {
                    manuscriptInspector
                }
            }
        }
        .sheet(item: $preview) { $0 }
        .sheet(isPresented: $showResult) { resultSheet }
        .sheet(isPresented: $split) { splitSheet }
        .sheet(item: $task) { p in
            Review(plan: p) { rows in
                try p.validate(studio.book)
                if p.purpose == .shots {
                    proposals = rows
                    DispatchQueue.main.async { split = true }
                } else {
                    result = rows.map(\.text).joined(separator: "\n")
                    DispatchQueue.main.async { showResult = true }
                }
            }
        }
        .confirmationDialog(
            "删除此块？\(studio.book.children(removing?.id ?? UUID()).count) 个衍生镜头将保留快照。",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible, presenting: removing
        ) { item in
            Button("删除", role: .destructive) {
                studio.checkpoint()
                draft.items.removeAll { $0.id == item.id }
                clear()
            }
            Button("取消", role: .cancel) {}
        }
    }
    func addBlock() {
        studio.checkpoint()
        let new = Item()
        draft.items.append(new)
        draft.state.focus = new.id
        reveal = new.id
    }
    func importText() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .text]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            let blocks = content.components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { Item(text: $0) }
            guard !blocks.isEmpty else { throw Problem("文件中没有可导入的文字。") }
            studio.checkpoint()
            draft.items += blocks
            reveal = blocks.first?.id
        } catch { studio.error = error.localizedDescription }
    }
    var manuscriptInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("创作稿").font(.headline)
                TextField("稿件标题", text: $draft.title, axis: .vertical).textFieldStyle(.plain)
                let count = draft.items.reduce(0) { $0 + $1.text.count }
                Text("\(draft.items.count) 段  ·  \(count) 字  ·  \(draft.state.references.count) 张参考").font(
                    .callout
                ).foregroundStyle(.secondary)
                Divider()
                Text("段落与来源").font(.headline)
                ForEach(Array(draft.items.enumerated()), id: \.element.id) { i, row in
                    Button {
                        picked = [row.id]
                        range = nil
                        reveal = row.id
                        draft.state.focus = row.id
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(format: "%02d", i + 1)).font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(
                                row.info.heading.isEmpty
                                    ? (row.text.isEmpty ? "新段落" : row.text) : row.info.heading
                            )
                            .lineLimit(2).multilineTextAlignment(.leading)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                            .background(
                                picked.contains(row.id) || draft.state.focus == row.id
                                    ? Color.accentColor.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).help(row.text)
                }
                Divider()
                Text("关联镜头").font(.headline)
                if let id = draft.state.focus ?? picked.first {
                    let children = studio.book.children(id)
                    ForEach(children, id: \.1.id) { board, shot in
                        Button(board.number(shot) + "  " + shot.text) { studio.jump(board.id, shot.id) }
                            .buttonStyle(.link).lineLimit(2)
                    }
                    if children.isEmpty { Text("当前段落尚未拆镜").foregroundStyle(.secondary) }
                }
                Text("选中文字或勾选多个段落，再点「创建镜头」。").font(.callout).foregroundStyle(.secondary)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    func clear() {
        range = nil
        picked = []
    }
    func insert(_ files: [URL]) {
        studio.checkpoint()
        for file in files {
            do { draft.items.append(Item(image: try studio.copyImage(file))) } catch {
                studio.error = error.localizedDescription
            }
        }
    }
    func block(_ b: Binding<Item>) -> some View {
        let item = b.wrappedValue
        let children = studio.book.children(item.id)
        return VStack {
            HStack {
                Toggle(
                    "选择",
                    isOn: Binding(
                        get: { picked.contains(item.id) },
                        set: { flag in
                            range = nil
                            if flag { picked.insert(item.id) } else { picked.remove(item.id) }
                        })
                ).labelsHidden()
                TextField("段落标题", text: b.info.heading).textFieldStyle(.plain).font(.headline)
                if !children.isEmpty {
                    Menu("已创建 \(children.count) 个镜头") {
                        ForEach(children, id: \.1.id) { pair in
                            Button(studio.book.shotName(pair.1.id)) { studio.jump(pair.0.id, pair.1.id) }
                        }
                    }.fixedSize()
                }
                Menu("段落操作", systemImage: "ellipsis.circle") {
                    Button("上移") { move(item, -1) }
                    Button("下移") { move(item, 1) }
                    Button("删除", role: .destructive) { removing = item }
                }.fixedSize().help("段落操作")
            }.buttonStyle(.borderless).labelStyle(.iconOnly)
            if item.image.isEmpty {
                ManuscriptText(text: b.text) { r in
                    draft.state.focus = item.id
                    if r.length > 0 {
                        picked = [item.id]
                        range = r
                    } else if range != nil {
                        clear()
                    }
                }.frame(height: min(258, max(92, CGFloat(item.text.count / 37 + 1) * 23 + 30)))
            } else {
                Button {
                    preview = Diagram(id: item.image)
                } label: {
                    Thumb(file: item.image, limit: 1200).frame(height: 220)
                }.buttonStyle(.plain)
                HStack {
                    TextField("图片说明", text: b.text)
                    Button("加入视觉参考") {
                        studio.checkpoint()
                        draft.state.references.append(Look(image: item.image, caption: item.text))
                        draft.state.secondary = true
                    }
                }
            }
        }.padding(12).background(Color(nsColor: .textBackgroundColor))
            .overlay(alignment: .leading) {
                if draft.state.focus == item.id { Color.accentColor.frame(width: 2) }
            }
            .overlay(alignment: .bottom) { Divider() }
    }
    func move(_ item: Item, _ d: Int) {
        if let i = draft.items.firstIndex(of: item), draft.items.indices.contains(i + d) {
            studio.checkpoint()
            draft.items.swapAt(i, i + d)
        }
    }
    func start(_ multiple: Bool) {
        guard let origin else { return }
        let values =
            multiple
            ? origin.quote.components(separatedBy: CharacterSet(charactersIn: "。！？；\n")) : [origin.quote]
        proposals = values.filter { !$0.isEmpty }.map { Proposal(text: $0) }
        split = true
    }
    var splitSheet: some View {
        VStack(alignment: .leading) {
            Text("创建镜头 · 保留原稿").font(.title2.bold())
            Text(origin?.quote ?? "选区已失效").lineLimit(3)
            Picker("分镜表", selection: $destination) {
                Text("新建分镜表").tag(UUID?.none)
                ForEach(boards) { Text($0.label).tag(Optional($0.id)) }
            }.onChange(of: destination) { _, _ in scene = nil }
            Picker("场次", selection: $scene) {
                Text("独立镜头 / 新建场次").tag(UUID?.none)
                ForEach(boards.first { $0.id == destination }?.state.scenes ?? []) {
                    Text($0.name).tag(Optional($0.id))
                }
            }
            if scene == nil {
                HStack {
                    TextField("新场名称（可选）", text: $sceneName)
                    TextField("场号", text: $sceneNo).frame(width: 90)
                }
            }
            if scene == nil && sceneName.isEmpty {
                Text("可逐镜填新场名。本批同名镜头归入同一新场，留空则独立。").font(.caption)
            }
            List($proposals) { $p in
                HStack {
                    if scene == nil && sceneName.isEmpty {
                        TextField("新场名", text: $p.suggestedScene).frame(width: 98)
                    }
                    Toggle("采用", isOn: $p.checked)
                    TextField("描述", text: $p.text, axis: .vertical)
                    TextField("景别", text: $p.size).frame(width: 75)
                    TextField("运镜", text: $p.motion).frame(width: 85)
                }
            }
            HStack {
                Button("添加一镜") { proposals.append(Proposal()) }
                Spacer()
                Button("取消") { split = false }
                Button("写入分镜") { commit() }.disabled(origin == nil || !proposals.contains { $0.checked })
                    .keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 660, height: 460)
    }
    func commit() {
        guard let origin else { return }
        var board =
            boards.first { $0.id == destination }
            ?? Draft(kind: .shots, title: "分镜 · " + draft.label, project: draft.project)
        board.state.owner = draft.owner
        var target = scene
        if target == nil && !sceneName.isEmpty {
            if !sceneNo.isEmpty && board.state.scenes.contains(where: { board.sceneNumber($0.id) == sceneNo }) {
                studio.error = "此场号已使用，请选择原场次或修改场号"
                return
            }
            let new = SequenceScene(name: sceneName, number: sceneNo)
            target = new.id
            board.state.scenes.append(new)
        }
        studio.checkpoint()
        let shots = board.insertProposals(proposals, origin: origin, target: target)
        if let i = studio.book.drafts.firstIndex(where: { $0.id == board.id }) {
            board.issueNewNumbers(previous: studio.book.drafts[i])
            studio.book.drafts[i] = board
        } else {
            studio.book.drafts.insert(board, at: 0)
        }
        split = false
        studio.jump(board.id, shots.first?.id)
    }
}
struct Mood: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var deleting: Look?
    @State var preview: Diagram?
    @State var shelf = true
    @State var analyze: RequestPlan?
    var looks: [Look] { studio.book.looks(draft.owner) }
    var body: some View {
        VStack {
            HStack {
                Button("导入参考") { insert(chooseImages()) }
                Button("AI 读图") {
                    var p = RequestPlan(.mood, draft.state.style.isEmpty ? "分析所选参考的视觉风格" : draft.state.style)
                    p.attach(draft, studio.book)
                    p.images = looks.map { ReferenceInput(file: studio.url($0.image), use: $0.purpose) }
                    analyze = p
                }
                Button("文字备注") {
                    studio.checkpoint()
                    draft.state.mood.elements.append(Element(kind: "备注", label: "编辑备注", w: 140))
                }
                Toggle("参考库", isOn: $shelf).toggleStyle(.button)
                if let i = studio.book.prefs.projects.firstIndex(where: { $0.id == draft.owner }) {
                    Text("项目")
                    ReferencePicker(looks: looks, ids: $studio.book.prefs.projects[i].references)
                }
                Spacer()
            }
            if shelf {
                ScrollView(.horizontal) {
                    LazyHStack {
                        ForEach(looks) { r in tile(r) }
                    }
                }.frame(height: 125)
            }
            TextField("视觉风格说明", text: $draft.state.style, axis: .vertical).lineLimit(1...3)
            DrawingBoard(data: $draft.state.mood, mood: true)
        }.dropDestination(for: URL.self) { urls, _ in
            insert(urls)
            return true
        }
        .sheet(item: $preview) { $0 }
        .sheet(item: $analyze) { p in
            Review(plan: p) { rows in
                try p.validate(studio.book)
                studio.checkpoint()
                draft.state.style = rows.map(\.text).joined(separator: "\n")
            }
        }
        .confirmationDialog(
            "移除参考？\(uses) 张版面卡片保留副本，分镜采用图不变。",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { r in
            Button("从参考库移除", role: .destructive) {
                studio.checkpoint()
                studio.book.removeLook(r)
            }
            Button("取消", role: .cancel) {}
        }
    }
    var uses: Int {
        studio.book.drafts.flatMap { $0.state.mood.elements }.filter { $0.reference == deleting?.id }.count
    }
    func tile(_ r: Look) -> some View {
        let b = Binding<Look>(
            get: { looks.first { $0.id == r.id } ?? r }, set: { v in studio.book.changeLook(v) })
        return HStack {
            Button {
                preview = Diagram(id: r.image)
            } label: {
                Thumb(file: r.image).frame(width: 98, height: 100)
            }.buttonStyle(.plain)
            VStack {
                Picker("用途", selection: b.purpose) { ForEach(Look.types, id: \.self) { Text($0).tag($0) } }
                    .labelsHidden()
                TextField("说明", text: b.caption)
                TextField("分组", text: b.group)
                HStack {
                    Button("放入") {
                        studio.checkpoint()
                        draft.place(r)
                    }
                    Menu("更多") {
                        Button("重新关联…") {
                            if let u = chooseImages().first {
                                do {
                                    studio.checkpoint()
                                    b.image.wrappedValue = try studio.copyImage(u)
                                } catch { studio.error = error.localizedDescription }
                            }
                        }
                        Button("移除", role: .destructive) { deleting = r }
                    }
                }
            }.frame(width: 125)
        }.controlSize(.small).padding(6).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
    func insert(_ urls: [URL]) {
        studio.checkpoint()
        for file in urls {
            do {
                let r = Look(image: try studio.copyImage(file))
                draft.state.references.append(r)
                draft.place(r)
            } catch { studio.error = error.localizedDescription }
        }
    }
}
extension Book {
    mutating func changeLook(_ r: Look) {
        for i in drafts.indices {
            if let j = drafts[i].state.references.firstIndex(where: { $0.id == r.id }) {
                drafts[i].state.references[j] = r
            }
            for j in drafts[i].state.mood.elements.indices
            where drafts[i].state.mood.elements[j].reference == r.id {
                drafts[i].state.mood.elements[j].image = r.image
            }
        }
    }
    mutating func removeLook(_ r: Look) {
        for i in drafts.indices {
            drafts[i].state.references.removeAll { $0.id == r.id }
            for j in drafts[i].state.mood.elements.indices
            where drafts[i].state.mood.elements[j].reference == r.id {
                drafts[i].state.mood.elements[j].reference = nil
            }
            for j in drafts[i].state.scenes.indices {
                drafts[i].state.scenes[j].references.removeAll { $0 == r.id }
            }
            for j in drafts[i].items.indices where drafts[i].items[j].info.references.contains(r.id) {
                drafts[i].items[j].info.references.removeAll { $0 == r.id }
            }
        }
        for i in prefs.projects.indices { prefs.projects[i].references.removeAll { $0 == r.id } }
    }
}

extension Draft {
    mutating func insertProposals(_ values: [Proposal], origin: Origin, target: UUID?) -> [Item] {
        var scenes: [String: UUID] = [:]
        var shots: [Item] = []
        for p in values where p.checked {
            var item = p.shot
            item.info.origin = origin
            item.info.scene = target
            let name = p.suggestedScene.trimmingCharacters(in: .whitespacesAndNewlines)
            if target == nil && !name.isEmpty {
                if scenes[name] == nil {
                    let scene = SequenceScene(name: name)
                    state.scenes.append(scene)
                    scenes[name] = scene.id
                }
                item.info.scene = scenes[name]
            }
            shots.append(item)
        }
        items += shots
        orderScenes()
        return shots
    }
}
