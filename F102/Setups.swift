import SwiftUI

extension Draft {
    func attached(_ id: UUID) -> [Item] { items.filter { $0.info.setup == id } }
    mutating func store(_ value: Setup, row: UUID, independent: Bool) {
        guard let i = items.firstIndex(where: { $0.id == row }) else { return }
        var updated = value
        if independent {
            updated.id = UUID()
            updated.name += " 副本"
        }
        if let n = state.setups.firstIndex(where: { $0.id == updated.id }) {
            updated.history = state.setups[n].history + [state.setups[n].drawing]
            state.setups[n] = updated
        } else {
            state.setups.append(updated)
        }
        items[i].info.setup = updated.id
    }
}
struct SetupChooser: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @Binding var draft: Draft
    let row: Item
    @State var editing: Setup?
    @State var preview: Diagram?
    @State var query = ""
    @State var error = ""
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                SheetHeading(title: "机位灯光图 · Setup")
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Button("新建布置") { editing = Setup(name: "Setup \(draft.state.setups.count+1)") }
                Button("从底图导入") {
                    if let file = chooseImages().first {
                        do { background(try studio.copyImage(file)) } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                if row.info.setup != nil {
                    Button("解除本项关联") {
                        if let i = draft.items.firstIndex(where: { $0.id == row.id }) {
                            studio.checkpoint()
                            draft.items[i].info.setup = nil
                        }
                        dismiss()
                    }
                }
            }
            TextField("搜索布置", text: $query)
            List {
                Section("当天布置 · 点击编辑或共用") {
                    ForEach(draft.state.setups.filter { query.isEmpty || $0.name.contains(query) }) { s in
                        HStack {
                            Text(
                                (s.id == row.info.setup ? "✓ " : "") + s.name
                                    + " · \(draft.attached(s.id).count) 项")
                            Spacer()
                            Button("编辑") { editing = s }
                            Button("关联") {
                                if let i = draft.items.firstIndex(where: { $0.id == row.id }) {
                                    studio.checkpoint()
                                    draft.items[i].info.setup = s.id
                                }
                                dismiss()
                            }
                        }
                    }
                }
                Section("从其他拍摄日复制") {
                    ForEach(studio.book.group(.plan, draft.owner).filter { $0.id != draft.id }) { day in
                        ForEach(day.state.setups.filter { query.isEmpty || $0.name.contains(query) }) { s in
                            Button(studio.book.dayDisplay(day) + " · " + s.name) {
                                var copy = s
                                copy.id = UUID()
                                editing = copy
                            }
                        }
                    }
                }
                Section("手动指定普通图作为底图 · 仅本项目") {
                    ForEach(studio.book.group(.text, draft.owner).flatMap(\.items).filter { !$0.image.isEmpty })
                    { item in
                        HStack {
                            Thumb(file: item.image).frame(width: 80, height: 45)
                            Text(item.text).lineLimit(1)
                            Spacer()
                            Button("指定为底图") { background(item.image) }
                        }
                    }
                }
                Section("从旧俯视图选择") {
                    ForEach(studio.book.prefs.legacy, id: \.self) { f in
                        HStack {
                            Thumb(file: f).frame(width: 110, height: 68)
                            Text(
                                studio.book.shots.filter { $0.diagrams.contains(f) }.map {
                                    studio.book.shotName($0.id)
                                }.joined(separator: "、")
                            ).lineLimit(2)
                            Button("预览 / 打印") { preview = Diagram(id: f, title: "旧俯视图") }
                            Button("作为锁定底图") { background(f) }
                        }
                    }
                }
            }
            Text(error).foregroundStyle(.orange)
        }.textFieldStyle(.roundedBorder).padding(20).frame(width: 566, height: 426)
            .sheet(item: $preview) { $0 }
            .sheet(item: $editing) { s in
                SetupEditor(draft: $draft, row: row, setup: s) {
                    editing = nil
                    dismiss()
                }
            }
    }
    func background(_ name: String) {
        var s = Setup(name: "底图标注")
        s.drawing.elements = [Element(kind: "底图", w: 440, h: 288, locked: true, image: name)]
        editing = s
    }
}
struct SetupEditor: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @Binding var draft: Draft
    let row: Item
    @State var setup: Setup
    var done: () -> Void
    @State var warning = ""
    var linked: [Item] { draft.items.filter { $0.info.setup == setup.id || $0.id == row.id } }
    var names: String {
        linked.map { r in r.source == nil ? r.text : studio.book.shotName(r.source) }.joined(separator: "、")
    }
    var people: [String] {
        studio.book.project(draft.owner)?.resources.filter { $0.kind == "人物" }.map(\.name) ?? []
    }
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Setup 名称", text: $setup.name).font(.headline)
                Menu("历史 · \(setup.history.count)") {
                    ForEach(setup.history.indices, id: \.self) { i in
                        Button("恢复 V\(i+1) 为草稿") { setup.drawing = setup.history[i] }
                    }
                }.fixedSize()
                Menu("输出") {
                    Button("预览") { studio.preview(paper()) }
                    Button("打印") { paper().output(printing: true) }
                    Button("A4 PDF") { paper().output() }
                    Button("高清 PNG") { paper().savePNG() }
                }.fixedSize()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if linked.count > 1 { Button("复制后仅改本项") { save(true) } }
                Button(linked.count > 1 ? "更新共用图（\(linked.count) 项）" : "保存并关联") { save(false) }.buttonStyle(
                    .borderedProminent)
            }
            Text("关联　" + names).lineLimit(2).help(names)
            HStack {
                ForEach(Element.kits, id: \.0) { kit in
                    Menu(kit.0) { ForEach(kit.1, id: \.self) { type in Button(type) { add(type) } } }
                        .fixedSize()
                }
            }.controlSize(.small)
            DrawingBoard(data: $setup.drawing, people: people)
            Text("视野及照明范围仅作示意。保存后可从历史恢复。").font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(width: 862, height: 498).interactiveDismissDisabled()
            .alert(
                "输出提示",
                isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })
            ) {
                Button("好") { studio.error = nil }
            } message: {
                Text(studio.error ?? "")
            }
    }
    func add(_ type: String) {
        let d = setup.drawing
        let n = CGFloat(d.elements.count % 6) * 16
        let pt = CGPoint(x: (n - d.pan.x) / d.zoom, y: (n - d.pan.y) / d.zoom)
        setup.drawing.elements.append(Element.make(type, at: pt))
    }
    func save(_ copy: Bool) {
        studio.checkpoint()
        draft.store(setup, row: row.id, independent: copy)
        done()
    }
    func paper() -> Paper {
        let p = Paper(
            Draft(kind: .text, title: draft.label + " · " + setup.name + "　" + names), studio, .diagram)
        p.drawing = setup.drawing
        return p
    }
}
