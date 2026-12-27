import SwiftUI

extension Book {
    mutating func putBreakdownResource(_ resource: Resource, owner: UUID?) throws {
        guard !resource.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem("请填写名称。")
        }
        func upsert(_ list: inout [Resource]) {
            if let i = list.firstIndex(where: { $0.id == resource.id }) {
                list[i] = resource
            } else {
                list.append(resource)
            }
        }
        if resource.kind == "剧情场景" {
            var plan = production(owner)
            upsert(&plan.sets)
            setProduction(plan)
        } else if let owner {
            guard let i = prefs.projects.firstIndex(where: { $0.id == owner }) else { throw Problem("项目已移除。") }
            upsert(&prefs.projects[i].resources)
        } else {
            var p = production(nil)
            var list = p.localResources ?? []
            upsert(&list)
            p.localResources = list
            setProduction(p)
        }
    }

    mutating func relocateTakes(_ owner: UUID?, takes: [BreakdownTake], location: UUID?) throws {
        let place = resources(owner).first { $0.id == location && $0.kind == "地点" }
        guard location == nil || place != nil else { throw Problem("未找到项目内的拍摄地，请重新选择。") }
        let rows = Set(takes.map(\.id))
        let blocks = Set(takes.map(\.block.id))
        guard !rows.isEmpty else { throw Problem("请选择要更改的排拍。") }
        var updated = Set<UUID>()
        var copy = self
        try copy.editStrips(owner, ids: blocks) { _, members in
            for i in members.indices where rows.contains(members[i].id) {
                guard !["已完成", "取消"].contains(members[i].info.status) else { continue }
                members[i].info.location = place?.id
                members[i].place = place?.name ?? ""
                updated.insert(members[i].id)
            }
        }
        guard updated == rows else { throw Problem("排拍发生变化，已取消本次更改。请重新选择。") }
        self = copy
    }
}

private struct BreakdownResourceForm: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let owner: UUID?
    @State var resource: Resource
    var saved: (Resource) -> Void = { _ in }
    private var location: Bool { resource.kind == "地点" }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetHeading(title: location ? "实际拍摄地" : resource.kind)
            TextField("名称", text: $resource.name)
            if location {
                TextField(
                    "详细地址（可选）",
                    text: Binding(
                        get: { resource.address ?? "" },
                        set: { resource.address = $0 }), axis: .vertical
                ).lineLimit(2...4)
                Text("修改资源资料会保留各次排拍的地点文字和通告快照。要更改计划，请指定执行记录。")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(
                        horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if studio.perform({ try $0.putBreakdownResource(resource, owner: owner) }) {
                        saved(resource)
                        dismiss()
                    }
                }.disabled(resource.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 390)
    }
}

struct BreakdownSceneInspector: View {
    @EnvironmentObject private var studio: Studio
    let index: BreakdownIndex
    let row: BreakdownScene
    @State private var editing: Resource?
    @State private var omit = false
    private var owner: UUID? { index.owner }
    private var draft: Binding<Draft> { studio.binding(row.board) }
    private func binding(_ snapshot: SequenceScene) -> Binding<SequenceScene> {
        Binding(
            get: { draft.wrappedValue.state.scenes.first { $0.id == snapshot.id } ?? snapshot },
            set: { updated in
                if let i = draft.wrappedValue.state.scenes.firstIndex(where: { $0.id == snapshot.id }) {
                    draft.wrappedValue.state.scenes[i] = updated
                }
            })
    }
    private func value(_ scene: Binding<SequenceScene>, _ key: String) -> Binding<String> {
        Binding(
            get: { scene.wrappedValue.breakdown?[key] ?? "" },
            set: { value in
                var updated = scene.wrappedValue
                var extras = updated.breakdown ?? [:]
                extras[key] = value
                updated.breakdown = extras
                scene.wrappedValue = updated
            })
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(row.scene == nil ? "独立镜头" : "场次 " + row.number).font(.headline).monospacedDigit()
                        .lineLimit(2)
                        .help(row.number)
                    if row.board.state.numberLocked == true { Image(systemName: "lock").help("已锁定场镜号") }
                    Spacer()
                    Button("分镜", systemImage: "arrow.up.right") {
                        studio.jump(row.board.id, row.shots.first?.id)
                    }.buttonStyle(.link)
                }
                Text(index.sourceNames[row.board.id] ?? row.board.label)
                    .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                Text(row.coverage).foregroundStyle(Color.accentColor).monospacedDigit()
                if !row.pendingNames.isEmpty {
                    Text("未覆盖　" + row.pendingNames).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let scene = row.scene { sceneFields(binding(scene)) }
                if !row.takes.isEmpty {
                    Divider()
                    Text("排拍去向").font(.headline)
                    ForEach(row.takes) { take in BreakdownTakeLink(row: row, take: take) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $editing) { item in
            BreakdownResourceForm(owner: owner, resource: item) { resource in
                guard let scene = row.scene else { return }
                let b = binding(scene)
                switch resource.kind {
                case "剧情场景": b.wrappedValue.setID = resource.id
                case "设备":
                    let values = b.wrappedValue.equipment ?? []
                    if !values.contains(resource.id) { b.wrappedValue.equipment = values + [resource.id] }
                case "人物":
                    if !b.wrappedValue.people.contains(resource.id) {
                        b.wrappedValue.people.append(resource.id)
                    }
                default: break
                }
            }
        }
        .confirmationDialog("将第 \(row.number) 场标记为已删减？", isPresented: $omit, titleVisibility: .visible) {
            Button("标记已删减", role: .destructive) {
                if let scene = row.scene { binding(scene).wrappedValue.omitted = true }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("保留编号、\(row.shots.count) 个镜头、历史通告及 \(row.takes.count) 条排拍。请在排期板核对未来工作。")
        }
    }
    @ViewBuilder private func sceneFields(_ scene: Binding<SequenceScene>) -> some View {
        Divider()
        caption("场名")
        TextField("场名", text: scene.name, axis: .vertical).lineLimit(1...4)
        HStack {
            ChoiceCell(key: "内外景", value: scene.interior)
            ChoiceCell(key: "时间", value: scene.period)
            TextField("故事日", text: value(scene, "故事日")).frame(width: 60).help("故事日")
        }
        caption("剧情场景")
        HStack {
            Picker("剧情场景", selection: scene.setID) {
                Text("待确认").tag(UUID?.none)
                ForEach(index.sets) { r in Text(index.resourceNames[r.id] ?? r.name).tag(Optional(r.id)) }
                if let id = scene.wrappedValue.setID, !index.sets.contains(where: { $0.id == id }) {
                    Text("原引用待核对").tag(Optional(id))
                }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            Button("新建剧情场景", systemImage: "plus") { editing = Resource(kind: "剧情场景", name: "") }
                .labelStyle(.iconOnly).help("新建剧情场景")
        }
        caption("剧情摘要")
        TextField("剧情摘要", text: scene.info, axis: .vertical).lineLimit(2...6)
        Divider()
        resources("人物", ids: scene.people)
        resources(
            "设备",
            ids: Binding(
                get: { scene.wrappedValue.equipment ?? [] },
                set: { scene.wrappedValue.equipment = $0 }))
        ForEach(["服装", "道具", "美术", "特殊拍摄要求"], id: \.self) { key in
            HStack(alignment: .firstTextBaseline) {
                caption(key == "特殊拍摄要求" ? "特殊要求" : key).frame(width: 52, alignment: .leading)
                TextField(key, text: value(scene, key), axis: .vertical).lineLimit(1...4)
            }
        }
        Divider()
        HStack(spacing: 10) {
            minutes("预计拍摄", key: "预计拍摄分钟", scene: scene)
            minutes("布光", key: "布光分钟", scene: scene)
        }
        if !scene.wrappedValue.place.isEmpty || scene.wrappedValue.location != nil {
            Text("原场次地点 · 待核对").font(.system(size: 12, weight: .medium))
            Text(scene.wrappedValue.place.isEmpty ? "原地点引用" : scene.wrappedValue.place)
                .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
        }
        TextField("场地建议", text: value(scene, "场地建议"), axis: .vertical)
        TextField("内部备注", text: value(scene, "备注"), axis: .vertical)
        if row.omitted {
            Button("恢复场次") { scene.wrappedValue.omitted = false }
        } else {
            Button("标记已删减…", role: .destructive) { omit = true }
        }
    }
    private func minutes(_ label: String, key: String, scene: Binding<SequenceScene>) -> some View {
        let text = value(scene, key)
        return VStack(alignment: .leading, spacing: 5) {
            caption(label + "（分钟）")
            TextField("待定", text: text).monospacedDigit()
            if !text.wrappedValue.isEmpty && ShootClock.duration(Int(text.wrappedValue)) == nil {
                Text("请输入 1–1440").font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
    }
    private func resources(_ kind: String, ids: Binding<[UUID]>) -> some View {
        let choices = studio.book.resources(owner).filter { $0.kind == kind }
        let picked = ids.wrappedValue.compactMap { index.resourceNames[$0] }.joined(separator: "、")
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(kind).font(.system(size: 12, weight: .medium))
                Spacer()
                Menu("选用" + kind) {
                    ForEach(choices) { choice in
                        Toggle(
                            index.resourceNames[choice.id] ?? choice.name,
                            isOn: Binding(
                                get: { ids.wrappedValue.contains(choice.id) },
                                set: { on in
                                    if on {
                                        ids.wrappedValue.append(choice.id)
                                    } else {
                                        ids.wrappedValue.removeAll { $0 == choice.id }
                                    }
                                }))
                    }
                    Divider()
                    Button("新建" + kind + "…") { editing = Resource(kind: kind, name: "") }
                }.fixedSize()
            }
            if !picked.isEmpty { Text(picked).font(.system(size: 12)).textSelection(.enabled) }
            if let scene = row.scene {
                TextField("另填" + kind + "，用顿号分隔", text: value(binding(scene), kind), axis: .vertical)
            }
        }
    }
    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    }
}

struct BreakdownTakeLink: View {
    @EnvironmentObject private var studio: Studio
    let row: BreakdownScene
    let take: BreakdownTake
    var body: some View {
        Button {
            studio.openProduction(row.board.owner, view: .strips, focus: take.block.id)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text((take.row.source.map { row.labels[$0] + "  " } ?? "") + take.destination)
                    .monospacedDigit().multilineTextAlignment(.leading)
                Spacer(minLength: 2)
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }.contentShape(Rectangle())
        }.buttonStyle(.link).font(.system(size: 12)).help("在排期板中定位")
    }
}

struct BreakdownGroupInspector: View {
    @EnvironmentObject private var studio: Studio
    let index: BreakdownIndex
    let group: BreakdownGroup
    @State private var editing: Resource?
    @State private var reassign = false
    private var editable: [BreakdownTake] { group.active.filter { $0.row.info.status != "已完成" } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(group.byLocation ? "实际拍摄地" : "剧本场景").font(.system(size: 12)).foregroundStyle(.secondary)
                HStack {
                    Text(group.name).font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
                    Spacer()
                    if let resource = group.resource {
                        Button("编辑资源", systemImage: "pencil") { editing = resource }
                            .labelStyle(.iconOnly).help(group.byLocation ? "编辑地点与地址" : "编辑景名")
                    }
                }
                if group.byLocation, let address = group.resource?.address, !address.isEmpty {
                    Text(address).textSelection(.enabled)
                }
                Text("\(group.sceneCount) 场 · \(group.shotCount) 镜 · \(group.schedules) 次排拍").monospacedDigit()
                Text("已覆盖 \(group.covered) 镜 · 待排 \(group.waiting) 项").foregroundStyle(.secondary)
                Text("预计 \(group.duration)" + (group.waiting > 0 ? "（含待排）" : "")).monospacedDigit()
                Label("按本组去重，跨组不可直接相加", systemImage: "info.circle")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Divider()
                details("人物", group.people)
                details("设备与物资", group.resources)
                if !editable.isEmpty {
                    Button("更换实际拍摄地…", systemImage: "mappin.and.ellipse") { reassign = true }
                }
                Divider()
                ForEach(group.members) { member in
                    Button(member.number + "　" + member.title) {
                        var p = studio.book.production(index.owner)
                        var filter = p.breakdownFilter ?? BreakdownFilter()
                        filter.sceneFocus = member.id
                        p.breakdownFilter = filter
                        p.view = .scenes
                        studio.book.setProduction(p)
                    }.buttonStyle(.link)
                    ForEach(member.takes) { take in BreakdownTakeLink(row: member, take: take) }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $editing) { resource in
            BreakdownResourceForm(owner: index.owner, resource: resource)
        }
        .sheet(isPresented: $reassign) {
            BreakdownLocations(owner: index.owner, takes: editable)
        }
    }
    private func details(_ name: String, _ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text(values.isEmpty ? "待确认" : values.joined(separator: "、")).textSelection(.enabled)
        }
    }
}

private struct BreakdownLocations: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let owner: UUID?
    let takes: [BreakdownTake]
    @State private var selected = Set<UUID>()
    @State private var target: UUID?
    @State private var adding = false
    @State private var clear = false
    @State private var failure = ""
    var body: some View {
        let index = BreakdownIndex(studio.book, owner: owner)
        VStack(alignment: .leading, spacing: 12) {
            SheetHeading(title: "更换实际拍摄地")
            Text("仅更新勾选的执行记录。剧情场景、其他镜头、已完成记录及确认通告保持原样。")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("新地点", selection: $target) {
                    Text("请选择").tag(UUID?.none)
                    ForEach(index.locations) { item in
                        Text(index.resourceNames[item.id] ?? item.name).tag(Optional(item.id))
                    }
                }.disabled(clear)
                Button("新建…") { adding = true }.disabled(clear)
                Toggle("清空地点", isOn: $clear)
            }
            List(takes) { take in
                Toggle(
                    isOn: Binding(
                        get: { selected.contains(take.id) },
                        set: { on in
                            if on { selected.insert(take.id) } else { selected.remove(take.id) }
                        })
                ) {
                    VStack(alignment: .leading) {
                        Text(studio.book.event(take.row)).lineLimit(2).help(studio.book.event(take.row))
                        Text(take.destination).foregroundStyle(.secondary).font(.system(size: 12))
                    }
                }.toggleStyle(.checkbox)
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(.red) }
            HStack {
                Button("全选") { selected = Set(takes.map(\.id)) }
                Button("全不选") { selected.removeAll() }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("更改 \(selected.count) 项") {
                    if studio.perform({ book in
                        try book.relocateTakes(
                            owner, takes: takes.filter { selected.contains($0.id) },
                            location: clear ? nil : target)
                    }) {
                        dismiss()
                    } else {
                        failure = studio.error ?? "修改未保存"
                        studio.error = nil
                    }
                }.keyboardShortcut(.defaultAction).disabled(selected.isEmpty || (!clear && target == nil))
            }
        }.padding(20).frame(width: 510, height: 440)
            .sheet(isPresented: $adding) {
                BreakdownResourceForm(owner: owner, resource: Resource(kind: "地点", name: "")) { target = $0.id }
            }
    }
}
