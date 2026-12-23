import SwiftUI
import UniformTypeIdentifiers

struct ManuscriptText: NSViewRepresentable {
    @Binding var text: String
    var select: (String) -> Void
    class Editor: NSObject, NSTextViewDelegate {
        var parent: ManuscriptText
        init(_ parent: ManuscriptText) { self.parent = parent }
        func textDidChange(_ n: Notification) {
            if let v = n.object as? NSTextView {
                parent.text = v.string
                parent.select("")
            }
        }
        func textViewDidChangeSelection(_ n: Notification) {
            guard let view = n.object as? NSTextView, view.window?.firstResponder === view else { return }
            parent.select((view.string as NSString).substring(with: view.selectedRange()))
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
    @State var zoom: CGFloat = 1
    var body: some View {
        VStack {
            HStack {
                Text("俯视图").font(.title2.bold())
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
        Paper(Draft(kind: .text, title: "机位与灯光", items: [Item(image: id)]), studio, .diagram)
    }
}
struct Production: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var cards = false
    @State var task: RequestPlan?
    @State var drawingID: UUID?
    @State var imageHistory: Item?
    @State var destination: UUID?
    @State var selection: String = ""
    @State var selected: UUID?
    @State var diagram: Diagram?
    @State var deletion: UUID?
    @State var showShelf = true
    var boards: [Draft] { studio.book.drafts.filter { $0.kind == .shots } }
    var diagrams: [String] {
        let images =
            studio.book.drafts.filter { $0.kind == .text }.flatMap(\.items).map(\.image)
            + studio.book.shots.flatMap(\.diagrams)
        return Array(Set(images.filter { !$0.isEmpty })).sorted()
    }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack {
                actions
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(
                            columns: cards ? [GridItem(.adaptive(minimum: 290))] : [GridItem(.flexible())],
                            spacing: 10
                        ) {
                            ForEach($draft.items) { $item in
                                block($item).id(item.id)
                            }
                        }
                        if draft.kind == .plan { target(nil) }
                        if draft.items.isEmpty {
                            ContentUnavailableView(
                                draft.kind == .plan ? "添加自由事项或拖入右侧镜头" : "写下镜头，或从 Finder 拖入多张参考图",
                                systemImage: draft.kind.tab.symbol)
                        }
                    }.onChange(of: cards) { _, _ in
                        if let selected { proxy.scrollTo(selected, anchor: .center) }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard draft.kind != .plan else { return false }
                        appendImages(urls)
                        return true
                    }
                }
            }
            if draft.kind == .plan && showShelf {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Text("镜头库").font(.headline)
                        Text("拖到事项前，或点 + 追加").font(.caption).foregroundStyle(.secondary)
                        ForEach(boards) { board in
                            Text(board.label).foregroundStyle(.secondary)
                            ForEach(board.items) { shot in
                                HStack {
                                    Image(systemName: "line.3.horizontal")
                                    Text(shot.text.isEmpty ? "无描述" : shot.text).lineLimit(3)
                                    Spacer()
                                    Button {
                                        place(shot.id, before: nil)
                                    } label: {
                                        Image(systemName: "plus")
                                    }
                                }.padding(6).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                                    .draggable(shot.id.uuidString)
                            }
                        }
                    }
                }.frame(width: 200)
            }
        }
        .sheet(item: $diagram) { $0 }
        .sheet(item: $task) { p in
            Review(plan: p) { rows in
                if p.purpose == .drawing {
                    guard let key = drawingID, let bytes = rows.first?.picture else { throw Problem("未选中参考图") }
                    try studio.useImage(bytes, shot: key)
                } else {
                    if let i = studio.book.drafts.firstIndex(where: {
                        $0.id == destination && $0.kind == .shots
                    }) {
                        studio.book.drafts[i].items += rows.map(\.shot)
                    } else {
                        studio.book.add(
                            Draft(
                                kind: .shots, title: "镜头 · " + draft.label, project: draft.project,
                                items: rows.map(\.shot)))
                    }
                }
            }
        }
        .sheet(item: $imageHistory) { shot in
            ScrollView {
                Text("选择参考画面 · 当前与历史版本").font(.headline)
                ForEach(Array(Set(([shot.image] + shot.alternatives).filter { !$0.isEmpty })), id: \.self) {
                    name in
                    Button {
                        if let i = draft.items.firstIndex(where: { $0.id == shot.id }), name != shot.image {
                            var updated = shot
                            updated.alternatives.removeAll { $0 == name }
                            if !shot.image.isEmpty { updated.alternatives.append(shot.image) }
                            updated.image = name
                            draft.items[i] = updated
                        }
                        imageHistory = nil
                    } label: {
                        thumbnail(name, 160)
                    }
                }
                Button("取消") { imageHistory = nil }
            }.padding().frame(width: 455, height: 440)
        }
        .confirmationDialog(
            "此镜头已用于拍摄计划。删除后，原安排将保留为自由事项。",
            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
            titleVisibility: .visible, presenting: deletion
        ) { id in
            Button("删除镜头并保留安排", role: .destructive) { studio.book.removeShot(id) }
            Button("取消", role: .cancel) {}
        }
    }
    @ViewBuilder var actions: some View {
        HStack {
            switch draft.kind {
            case .text:
                Button("文字块", systemImage: "text.badge.plus") { draft.items.append(Item()) }
                Button("图片 / 俯视图", systemImage: "photo") { appendImages(choose()) }
                Menu("创建镜头") {
                    Button("新建分镜表") {
                        studio.book.add(
                            Draft(kind: .shots, project: draft.project, items: [Item(text: selection)]))
                    }
                    ForEach(boards) { board in
                        Button(board.label) {
                            if let i = studio.book.drafts.firstIndex(where: { $0.id == board.id }) {
                                studio.book.drafts[i].items.append(Item(text: selection))
                                studio.book.open(board)
                            }
                        }
                    }
                }.fixedSize().disabled(selection.isEmpty)
                Menu("AI 辅助") {
                    ForEach([Purpose.narrative, .shots], id: \.self) { kind in
                        Menu(kind.rawValue) {
                            Button("加入新分镜表") {
                                destination = nil
                                task = RequestPlan(kind, selection)
                            }
                            ForEach(boards) { board in
                                Button("加入 " + board.label) {
                                    destination = board.id
                                    task = RequestPlan(kind, selection)
                                }
                            }
                        }
                    }
                }.fixedSize().disabled(selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            case .shots:
                Picker("视图", selection: $cards) {
                    Text("分镜表").tag(false)
                    Text("故事板").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 175)
                Button("添加镜头", systemImage: "plus") {
                    draft.items.append(Item())
                    selected = draft.items.last?.id
                }
                Button("导入图片") { appendImages(choose()) }
            case .plan:
                Button("自由事项", systemImage: "plus") { draft.items.append(Item()) }
                Menu("常用事项") {
                    ForEach(["集合", "采访", "布光", "休息", "转场"], id: \.self) { s in
                        Button(s) { draft.items.append(Item(text: s)) }
                    }
                }.fixedSize()
                Button("生成新通告") { studio.book.snapshot(draft) }
                Toggle("镜头库", isOn: $showShelf).toggleStyle(.button)
            default: EmptyView()
            }
            Spacer()
            Text("\(draft.items.count) 项").foregroundStyle(.secondary)
        }
    }
    func block(_ binding: Binding<Item>) -> some View {
        let item = binding.wrappedValue
        let n = draft.items.firstIndex { $0.id == item.id } ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            if draft.kind == .plan { target(item.id) }
            HStack {
                Button(String(format: "%02d", n + 1)) { selected = item.id }.font(.headline.monospacedDigit())
                    .buttonStyle(.plain)
                if draft.kind == .shots {
                    diagramPicker(binding)
                    Button("AI 参考图") {
                        drawingID = item.id
                        task = RequestPlan(.drawing, item.text)
                    }.disabled(item.text.isEmpty)
                    if !item.alternatives.isEmpty { Button("历史图") { imageHistory = item } }
                }
                if draft.kind == .plan, item.source != nil {
                    Text(studio.book.shotName(item.source)).lineLimit(2).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    move(item.id, -1)
                } label: {
                    Image(systemName: "chevron.up")
                }.disabled(n == 0)
                Button {
                    move(item.id, 1)
                } label: {
                    Image(systemName: "chevron.down")
                }.disabled(n == draft.items.count - 1)
                Button(role: .destructive) {
                    remove(item.id)
                } label: {
                    Image(systemName: "trash")
                }
            }.buttonStyle(.borderless)
            switch draft.kind {
            case .text:
                if item.image.isEmpty {
                    ManuscriptText(text: binding.text) { selection = $0 }.frame(height: 180).clipShape(
                        RoundedRectangle(cornerRadius: 6))
                } else {
                    Button {
                        diagram = Diagram(id: item.image)
                    } label: {
                        thumbnail(item.image, 240)
                    }.buttonStyle(.plain)
                    TextField("图片说明 · 点击图片放大、打印或导出俯视图", text: binding.text)
                }
            case .plan:
                HStack {
                    TextField("时段", text: binding.time).frame(width: 106)
                    TextField("地点", text: binding.place)
                    TextField("事项", text: binding.text, axis: .vertical)
                }
                TextField("备注", text: binding.note, axis: .vertical)
            case .shots:
                let layout = cards ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    Button {
                        if let url = choose().first { setPicture(binding, url) }
                    } label: {
                        thumbnail(item.image, cards ? 152 : 96).frame(maxWidth: cards ? .infinity : 160)
                    }
                    .buttonStyle(.plain)
                    VStack {
                        TextField("画面描述", text: binding.text, axis: .vertical).lineLimit(2...)
                        HStack {
                            TextField("景别", text: binding.size)
                            TextField("运镜", text: binding.motion)
                        }
                        TextField("备注", text: binding.note, axis: .vertical)
                    }
                }
            default: EmptyView()
            }
        }.padding(12).background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10).stroke(
                    selected == item.id ? Color.accentColor : .clear, lineWidth: 1.5)
            )
            .simultaneousGesture(TapGesture().onEnded { selected = item.id })
    }
    func thumbnail(_ key: String, _ height: CGFloat) -> some View {
        ZStack {
            Color.secondary.opacity(0.07)
            if !key.isEmpty, let image = NSImage(contentsOf: studio.url(key)) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Label("参考画面", systemImage: "photo.badge.plus").foregroundStyle(.secondary)
            }
        }.frame(height: height).clipShape(RoundedRectangle(cornerRadius: 6))
    }
    func diagramPicker(_ item: Binding<Item>) -> some View {
        Menu("俯视图 · \(item.wrappedValue.diagrams.count)") {
            Button("导入并关联") {
                for file in choose() {
                    do { item.wrappedValue.diagrams.append(try studio.copyImage(file)) } catch {
                        studio.error = error.localizedDescription
                    }
                }
            }
            ForEach(Array(diagrams.enumerated()), id: \.element) { i, key in
                Menu("图 \(i+1)" + (item.wrappedValue.diagrams.contains(key) ? " ✓" : "")) {
                    Button("查看") { diagram = Diagram(id: key) }
                    if item.wrappedValue.diagrams.contains(key) {
                        Button("解除关联") { item.wrappedValue.diagrams.removeAll { $0 == key } }
                    } else {
                        Button("关联") { item.wrappedValue.diagrams.append(key) }
                    }
                }
            }
        }.fixedSize()
    }
    func target(_ before: UUID?) -> some View {
        Text(before == nil ? "拖放到末尾" : "拖放至此项前").font(.caption2).foregroundStyle(.secondary).frame(
            maxWidth: .infinity
        ).padding(3)
            .background(.quaternary, in: Capsule())
            .dropDestination(for: String.self) { values, _ in
                guard let s = values.first, let id = UUID(uuidString: s),
                    studio.book.shots.contains(where: { $0.id == id })
                else { return false }
                place(id, before: before)
                return true
            }
    }
    func place(_ id: UUID, before: UUID?) {
        draft.items.insert(
            Item(source: id), at: draft.items.firstIndex { $0.id == before } ?? draft.items.count)
    }
    func move(_ id: UUID, _ amount: Int) {
        if let n = draft.items.firstIndex(where: { $0.id == id }), draft.items.indices.contains(n + amount) {
            draft.items.swapAt(n, n + amount)
        }
    }
    func remove(_ id: UUID) {
        if studio.book.drafts.contains(where: { $0.items.contains(where: { $0.source == id }) }) {
            deletion = id
        } else {
            draft.items.removeAll { $0.id == id }
            selection = ""
        }
    }
    func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }
    func appendImages(_ files: [URL]) {
        for file in files {
            do { draft.items.append(Item(image: try studio.copyImage(file))) } catch {
                studio.error = error.localizedDescription
            }
        }
    }
    func setPicture(_ item: Binding<Item>, _ file: URL) {
        do {
            let name = try studio.copyImage(file)
            if !item.wrappedValue.image.isEmpty {
                item.wrappedValue.alternatives.append(item.wrappedValue.image)
            }
            item.wrappedValue.image = name
        } catch { studio.error = error.localizedDescription }
    }
}
