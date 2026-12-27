import SwiftUI

struct SceneForm: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @State var scene: SequenceScene
    @Binding var draft: Draft
    var after: UUID? = nil
    @State var removing = false
    @State var confirmChange = false
    var conflict: Bool {
        !scene.number.isEmpty
            && draft.state.scenes.contains { $0.id != scene.id && draft.sceneNumber($0.id) == scene.number }
    }
    var body: some View {
        VStack {
            SheetHeading(title: "场次资料")
            Form {
                TextField("场名", text: $scene.name)
                TextField("手动场号", text: $scene.number).disabled(draft.state.numberLocked == true)
                if conflict { Text("场号冲突，请调整").foregroundStyle(.red) }
                HStack {
                    TextField("地点", text: $scene.place)
                    ResourcePicker(
                        owner: draft.owner, kind: "地点",
                        ids: Binding(
                            get: { [scene.location].compactMap { $0 } },
                            set: { v in
                                scene.location = v.first
                                scene.place =
                                    studio.book.resources(draft.owner).first { $0.id == v.first }?.name
                                    ?? ""
                            }), single: true)
                }
                ChoiceCell(key: "内外景", value: $scene.interior)
                ChoiceCell(key: "时间", value: $scene.period)
                ResourcePicker(owner: draft.owner, kind: "人物", ids: $scene.people)
                TextField("说明", text: $scene.info, axis: .vertical)
                ReferencePicker(looks: studio.book.looks(draft.owner), ids: $scene.references)
            }.formStyle(.grouped)
            HStack {
                if draft.state.scenes.contains(where: { $0.id == scene.id }) {
                    if draft.state.numberLocked == true {
                        Toggle(
                            "已删减", isOn: Binding(get: { scene.omitted == true }, set: { scene.omitted = $0 }))
                    } else {
                        Button("移除场次") { removing = true }
                    }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if let original = draft.state.scenes.first(where: { $0.id == scene.id }),
                        original.number != scene.number || original.omitted != scene.omitted
                    {
                        confirmChange = true
                    } else {
                        commitScene()
                    }
                }.disabled(conflict).keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 480, height: 495)
            .confirmationDialog(
                "修改场号或删减状态将影响关联镜头和未来安排。已确认通告保持原样。", isPresented: $confirmChange, titleVisibility: .visible
            ) {
                Button("确认更改") { commitScene() }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(
                "移除场次后 \(draft.items.filter{$0.info.scene == scene.id}.count) 镜移至独立镜头。已排和待排记录保留，整场事项改为独立安排。",
                isPresented: $removing,
                titleVisibility: .visible
            ) {
                Button("移除", role: .destructive) {
                    var next = draft
                    next.detachScene(scene.id)
                    if studio.perform({ try $0.applyBoardRevision(next) }) { dismiss() }
                }
            }
    }
    private func commitScene() {
        studio.checkpoint()
        var next = draft
        next.commitScene(scene, after: after)
        draft = next
        dismiss()
    }
}
extension Draft {
    mutating func commitScene(_ scene: SequenceScene, after: UUID?) {
        let original = self
        if let i = state.scenes.firstIndex(where: { $0.id == scene.id }) {
            state.scenes[i] = scene
        } else if let after, let i = state.scenes.firstIndex(where: { $0.id == after }) {
            state.scenes.insert(scene, at: i + 1)
        } else {
            state.scenes.append(scene)
        }
        issueNewNumbers(previous: original)
    }
    mutating func detachScene(_ id: UUID) {
        state.scenes.removeAll { $0.id == id }
        for i in items.indices where items[i].info.scene == id { items[i].info.scene = nil }
        if state.boardFilter == id.uuidString { state.boardFilter = nil }
        orderScenes()
    }
}
struct ParameterEditor: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @Binding var draft: Draft
    let ids: Set<UUID>
    @State var fields: [String: String] = [:]
    @State var included = Set<String>()
    @State var name = ""
    @State var mode = "替换"
    @State var deleting = false
    var patch: [String: String] { Dictionary(uniqueKeysWithValues: included.map { ($0, fields[$0] ?? "") }) }
    var body: some View {
        VStack {
            SheetHeading(title: "镜头参数与预设")
            HStack {
                Menu("载入组合") {
                    Button("人物采访 A 机") { load("人物采访 A 机", Vocabulary.interview) }
                    ForEach(studio.book.prefs.presets.keys.sorted(), id: \.self) { k in
                        Button(k) { load(k, studio.book.prefs.presets[k] ?? [:]) }
                    }
                }
                TextField("组合名", text: $name)
                Button("保存组合") {
                    studio.checkpoint()
                    studio.book.prefs.presets[name] = patch.filter { $0.key != "设备" }
                }.disabled(name.isEmpty || included.isEmpty)
                Button("删除") { deleting = true }.disabled(studio.book.prefs.presets[name] == nil)
            }
            Picker("多选项", selection: $mode) { ForEach(["替换", "追加", "移除"], id: \.self) { Text($0).tag($0) } }
                .pickerStyle(.segmented)
            List(Vocabulary.tech, id: \.self) { key in
                let values = Set(draft.items.filter { ids.contains($0.id) }.map { $0[key] })
                HStack {
                    Toggle(
                        key,
                        isOn: Binding(
                            get: { included.contains(key) },
                            set: { on in if on { included.insert(key) } else { included.remove(key) } })
                    ).frame(width: 95, alignment: .leading)
                    Text(values.count > 1 ? "多种值" : values.first ?? "").frame(width: 100).lineLimit(1)
                    ChoiceCell(
                        key: key,
                        value: Binding(
                            get: { fields[key] ?? "" },
                            set: {
                                fields[key] = $0
                                included.insert(key)
                            }))
                    if included.contains(key) && (fields[key] ?? "").isEmpty {
                        Text("清空").foregroundStyle(.orange)
                    }
                }
            }
            Text("仅更新勾选字段。共享组合排除设备，未勾选的参数保持原值。").font(.caption)
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("应用到 \(ids.count) 镜") {
                    studio.checkpoint()
                    draft.bulk(ids, patch, mode: mode)
                    dismiss()
                }.disabled(included.isEmpty)
            }
        }.padding().frame(width: 560, height: 488).onAppear {
            for key in Vocabulary.tech {
                let v = Set(draft.items.filter { ids.contains($0.id) }.map { $0[key] })
                if v.count == 1 { fields[key] = v.first }
            }
        }.confirmationDialog("删除 1 个参数组合？既有镜头保持不变。", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                studio.checkpoint()
                studio.book.prefs.presets[name] = nil
            }
        }
    }
    func load(_ title: String, _ values: [String: String]) {
        name = title
        fields = values
        included = Set(values.keys)
    }
}
struct LayoutEditor: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @Binding var layout: SheetLayout
    @State var name = ""
    var body: some View {
        VStack {
            HStack {
                Menu("选择视图") {
                    ForEach(Vocabulary.layouts + studio.book.prefs.layouts, id: \.name) { l in
                        Button(l.name) { layout = l }
                    }
                }
                Button("恢复默认") { layout = SheetLayout() }
                TextField("视图名称", text: $name)
                Button("另存") {
                    layout.name = name
                    studio.book.prefs.layouts.removeAll { $0.name == name }
                    studio.book.prefs.layouts.append(layout)
                }.disabled(name.isEmpty)
            }
            List(layout.columns + Vocabulary.columns.filter { !layout.columns.contains($0) }, id: \.self) { k in
                HStack {
                    Toggle(
                        k,
                        isOn: Binding(
                            get: { layout.columns.contains(k) },
                            set: { on in
                                if on { layout.columns.append(k) } else { layout.columns.removeAll { $0 == k } }
                            })
                    ).disabled(k == "镜号")
                    Spacer()
                    Slider(
                        value: Binding(get: { layout.widths[k] ?? 100 }, set: { layout.widths[k] = $0 }),
                        in: 58...360
                    ).frame(width: 145)
                    Button("↑") { move(k, -1) }
                    Button("↓") { move(k, 1) }
                }
            }
            Button("完成") { dismiss() }
        }.padding().frame(width: 470, height: 430)
    }
    func move(_ k: String, _ d: Int) {
        if let i = layout.columns.firstIndex(of: k), layout.columns.indices.contains(i + d) {
            layout.columns.swapAt(i, i + d)
        }
    }
}

extension Item {
    var hasDescription: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var versions: [String] {
        var seen = Set<String>()
        return ([image] + alternatives.reversed()).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    var imageStatus: String {
        if image.isEmpty { return "待添加" }
        let credit = info.credits[image] ?? "手动参考"
        return credit.components(separatedBy: " · ").first ?? credit
    }
    mutating func chooseImage(_ file: String) {
        guard image != file else { return }
        alternatives.removeAll { $0 == file || $0 == image }
        if !image.isEmpty { alternatives.append(image) }
        image = file
    }
}
struct PictureVersions: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @Binding var draft: Draft
    @State var item: Item
    @State private var zoom: String?
    @State private var renumber = false
    @State private var message = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("第 " + draft.number(item) + " 镜").font(.title2.bold())
                Text("画面与版本").foregroundStyle(.secondary)
                Spacer()
                TextField("手动镜号", text: $item.info.number).frame(width: 86).disabled(
                    draft.state.numberLocked == true)
                Button("手动导入…", systemImage: "photo.badge.plus") {
                    if let url = chooseImages().first {
                        do {
                            let file = try studio.copyImage(url)
                            item.info.credits[file] = "手动导入"
                            item.chooseImage(file)
                            message = ""
                        } catch { message = error.localizedDescription }
                    }
                }
            }
            Text(item.text).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Picker("上层参考", selection: $item.info.referenceMode) {
                    ForEach(["继承", "补充", "停用"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented).frame(maxWidth: 260)
                if item.info.referenceMode == "补充" {
                    ReferencePicker(looks: studio.book.looks(draft.owner), ids: $item.info.references)
                }
                Spacer()
                Button("移至历史") { item.chooseImage("") }
                    .disabled(item.image.isEmpty).help("清空当前画面，保留可恢复版本")
            }
            Divider()
            if let zoom {
                Button {
                    self.zoom = nil
                } label: {
                    Thumb(file: zoom, limit: 2000).frame(maxWidth: .infinity, maxHeight: .infinity)
                }.buttonStyle(.plain).help("返回对比")
            } else {
                ScrollView {
                    let looks = studio.book.chosen(draft, item).filter { !item.versions.contains($0.image) }
                    if item.versions.isEmpty && looks.isEmpty {
                        ContentUnavailableView(
                            "还没有画面", systemImage: "photo.on.rectangle",
                            description: Text("手动导入图片，或返回故事板点「生成」。")
                        ).frame(height: 220)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 328), spacing: 16)], spacing: 16) {
                        ForEach(item.versions, id: \.self) { file in
                            tile(file, item.info.credits[file] ?? "手动参考")
                        }
                        ForEach(looks) { look in tile(look.image, "参考 · " + look.purpose) }
                    }.padding(4)
                }
            }
            Divider()
            HStack {
                if zoom != nil {
                    Button("返回对比") { zoom = nil }
                } else {
                    Text(message.isEmpty ? "点图放大，切换版本不会删除原图。" : message).font(.caption)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("完成") {
                    if let current = draft.items.first(where: { $0.id == item.id }),
                        current.info.number != item.info.number
                    {
                        renumber = true
                    } else {
                        commitPicture()
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 780, height: 500)
            .confirmationDialog(
                "确认更改为 " + draft.number(item) + "？未来安排将使用新镜号。历史通告不变。", isPresented: $renumber,
                titleVisibility: .visible
            ) {
                Button("确认改号") { commitPicture() }
                Button("取消", role: .cancel) {}
            }
    }
    func commitPicture() {
        if let i = draft.items.firstIndex(where: { $0.id == item.id }), draft.items[i] != item {
            studio.checkpoint()
            var revised = item
            if draft.items[i].info.number != item.info.number { revised.info.releasedNumber = nil }
            draft.items[i] = revised
        }
        dismiss()
    }
    func tile(_ file: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                zoom = file
            } label: {
                Thumb(file: file, limit: 920).aspectRatio(16.0 / 9.0, contentMode: .fit)
            }.buttonStyle(.plain).help("放大查看")
            HStack {
                Text(label).lineLimit(1).font(.caption)
                Spacer()
                if file == item.image {
                    Label("已采用", systemImage: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                } else {
                    Button("采用此版") { item.chooseImage(file) }
                }
            }.controlSize(.small)
        }.padding(9).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).stroke(file == item.image ? Color.accentColor : .clear)
            }
    }
}
