import SwiftUI

extension Binding where Value == [String: String] {
    func field(_ key: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue[key] ?? "" }, set: { wrappedValue[key] = $0 })
    }
}
struct Sidebar: View {
    @Environment(\.colorScheme) private var appearance
    private var ink: Color { appearance == .dark ? Color(white: 0.96) : Color(white: 0.10) }
    private var subdued: Color { appearance == .dark ? Color(white: 0.79) : Color(white: 0.34) }
    @EnvironmentObject var studio: Studio
    @State var managedProject: Project?
    @State var editing: Project?
    @State var choosingProject = false
    @State var managing = false
    @State var showingLinks = false
    var book: Book { studio.book }
    func navigate(_ tab: SectionID, scope: String? = nil) {
        studio.trail.removeAll()
        studio.productionReturns.removeAll()
        studio.book.navigate(tab, scope: scope)
    }
    func projectLabel(_ p: Project) -> String {
        book.prefs.projects.filter { $0.name == p.name }.count > 1
            ? p.name + " · " + p.id.uuidString.prefix(6) : p.name
    }
    func projectChoice(_ name: String, _ scope: String) -> some View {
        Button {
            choosingProject = false
            navigate(book.tab, scope: scope)
        } label: {
            HStack {
                Text(name).lineLimit(1).help(name)
                Spacer()
                if book.prefs.scope == scope {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }.frame(height: 28).contentShape(Rectangle())
        }
    }
    var body: some View {
        List {
            Button {
                choosingProject = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                    Text(book.scopeName).lineLimit(1).truncationMode(.middle).font(.headline).foregroundStyle(
                        ink)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(subdued)
                }.padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                .help("切换或管理项目 · " + book.scopeName).accessibilityLabel("项目 · " + book.scopeName)
                .disabled(studio.locked)
                .popover(isPresented: $choosingProject, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        projectChoice("全部项目", "*")
                        projectChoice("未归组", "-")
                        Divider()
                        let choices = book.prefs.projects.filter { !$0.archived }
                        if !choices.isEmpty {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    ForEach(choices) { p in projectChoice(projectLabel(p), p.id.uuidString) }
                                }
                            }.frame(height: min(CGFloat(choices.count) * 34, 220))
                            Divider()
                        }
                        Button("新建项目…", systemImage: "folder.badge.plus") {
                            choosingProject = false
                            editing = Project(name: "")
                        }
                        Button("管理项目…", systemImage: "slider.horizontal.3") {
                            choosingProject = false
                            managing = true
                        }
                        Button("查看本范围引用…", systemImage: "link") {
                            choosingProject = false
                            showingLinks = true
                        }
                    }.buttonStyle(.plain).padding(16).frame(width: 255)
                }
            Section(header: Text("工作区").foregroundStyle(subdued)) {
                ForEach(SectionID.allCases, id: \.self) { tab in
                    Button {
                        navigate(tab)
                    } label: {
                        Label {
                            Text(tab.rawValue).font(
                                .system(size: 13, weight: tab == book.tab ? .semibold : .regular)
                            ).foregroundStyle(ink)
                        } icon: {
                            if tab == .writing {
                                Canvas { c, size in
                                    let k = min(size.width, size.height) / 24
                                    c.scaleBy(x: k, y: k)
                                    var p = Path()
                                    p.move(to: CGPoint(x: 4, y: 19))
                                    p.addQuadCurve(to: CGPoint(x: 22, y: 2), control: CGPoint(x: 5, y: 4))
                                    p.addQuadCurve(to: CGPoint(x: 19, y: 12), control: CGPoint(x: 22, y: 8))
                                    p.addLine(to: CGPoint(x: 14, y: 13))
                                    p.addLine(to: CGPoint(x: 17, y: 14))
                                    p.addQuadCurve(to: CGPoint(x: 4, y: 19), control: CGPoint(x: 13, y: 20))
                                    c.fill(p, with: .foreground)
                                    var shaft = Path()
                                    shaft.move(to: CGPoint(x: 1, y: 23))
                                    shaft.addLine(to: CGPoint(x: 16, y: 8))
                                    c.stroke(shaft, with: .foreground, lineWidth: 1.8)
                                }.frame(width: 17, height: 17).foregroundStyle(Color.accentColor)
                            } else {
                                Image(
                                    systemName: NSImage(
                                        systemSymbolName: tab.symbol, accessibilityDescription: nil) != nil
                                        ? tab.symbol : "list.bullet.rectangle"
                                ).foregroundStyle(Color.accentColor)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.vertical, 6)
                        .listRowBackground(book.tab == tab ? Color.accentColor.opacity(0.18) : .clear)
                }
            }
            if book.tab == .production && !studio.locked {
                if book.prefs.scope != "*" {
                    Section(header: Text("统筹视图").foregroundStyle(subdued)) {
                        ForEach(ProductionView.allCases, id: \.self) { view in
                            Button {
                                var p = book.production(book.scopeID)
                                p.view = view
                                studio.book.setProduction(p)
                            } label: {
                                Label {
                                    Text(view.rawValue).foregroundStyle(ink)
                                } icon: {
                                    Image(
                                        systemName: view == .scenes
                                            ? "list.number"
                                            : view == .sets ? "square.stack" : "rectangle.split.1x2"
                                    ).foregroundStyle(subdued)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(ink).padding(.vertical, 4)
                                .listRowBackground(
                                    book.production(book.scopeID).view == view
                                        ? Color.accentColor.opacity(0.13) : .clear)
                        }
                    }
                    Section(header: Text("拍摄日").foregroundStyle(subdued)) {
                        let days = book.days(book.scopeID)
                        ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                            Button {
                                studio.jump(day.id, day.state.focus)
                            } label: {
                                HStack {
                                    Text(String(format: "DAY %02d", i + 1)).font(
                                        .system(size: 12, weight: .medium)
                                    ).monospacedDigit()
                                    Spacer()
                                    Text(day.date.isEmpty ? "日期待定" : day.date).font(.caption).monospacedDigit()
                                        .foregroundStyle(subdued).lineLimit(1)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(ink).padding(.vertical, 5).help(
                                book.dayDisplay(day))
                        }
                    }
                }
            } else if book.tab != .media && !studio.locked {
                Section {
                    ForEach(book.visible) { d in
                        DraftRow(draft: studio.binding(d))
                            .listRowBackground(book.selected == d.id ? Color.accentColor.opacity(0.14) : .clear)
                    }
                } header: {
                    HStack {
                        Text(book.tab == .day ? "拍摄日与独立通告" : "草稿").foregroundStyle(subdued)
                        Spacer()
                        NewEntry().labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(ink)
                            .fixedSize()
                            .help(book.tab == .day ? "新建拍摄日或独立通告" : "新建草稿")
                    }
                }
            }
        }.navigationSplitViewColumnWidth(min: 175, ideal: 210, max: 280)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading) {
                    Divider()
                    HStack {
                        Button("设置", systemImage: "gearshape") { studio.settings = true }.buttonStyle(.plain)
                            .foregroundStyle(ink)
                        Spacer()
                        Text(studio.locked ? "已锁写" : studio.dirty ? "等待保存" : "已存于本机").font(.caption)
                            .foregroundStyle(subdued)
                    }
                }.padding(12)
            }
            .sheet(isPresented: $showingLinks) {
                VStack {
                    HStack {
                        Text(book.scopeName + " · 稿件引用").font(.title2.bold())
                        Spacer()
                        Button("完成") { showingLinks = false }
                    }
                    List(book.drafts.filter { book.prefs.scope == "*" || $0.owner == book.scopeID }) { d in
                        VStack(alignment: .leading) {
                            Text(book.dayDisplay(d) + " · " + book.name(d.owner)).bold()
                            let links = book.referenceSummary(d)
                            Text(links.isEmpty ? "独立稿件" : links.joined(separator: "、")).foregroundStyle(
                                .secondary)
                        }
                    }
                }.padding().frame(width: 510, height: 380)
            }
            .sheet(item: $editing) { ProjectEditor(project: $0) }
            .sheet(isPresented: $managing) {
                VStack {
                    HStack {
                        Text("管理项目").font(.title2.bold())
                        Spacer()
                        Button("完成") { managing = false }
                    }
                    List(book.prefs.projects) { p in
                        HStack {
                            Text(p.name)
                            Spacer()
                            if p.archived { Text("已归档") }
                            Button("独立复制") {
                                studio.perform { try $0.duplicateProject(p) }
                                managing = false
                            }
                            Button("编辑") { managedProject = p }
                        }
                    }
                }.padding().frame(width: 460, height: 380).sheet(item: $managedProject) {
                    ProjectEditor(project: $0)
                }
            }
    }
}
struct ProjectEditor: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    @State var project: Project
    @State var dissolve = false
    var members: [Draft] { studio.book.drafts.filter { $0.owner == project.id } }
    var options: [String: [String]] {
        [
            "类型": ["纪录片", "宣传片", "广告", "剧情片", "采访", "短视频"],
            "画幅": ["16:9", "9:16", "4:3", "3:2", "1:1", "2.39:1"], "叙事方式": ["顺叙", "倒叙", "插叙", "平行叙事", "非线性"],
        ]
    }
    var body: some View {
        VStack {
            HStack {
                Text("项目资料").font(.title2.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    studio.checkpoint()
                    studio.book.updateProject(project)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(
                    project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Form {
                Section {
                    TextField("项目名称", text: $project.name)
                    Toggle("归档", isOn: $project.archived)
                }
                Section("可选信息 · AI 使用前逐项确认") {
                    ForEach(Project.headings, id: \.self) { key in
                        HStack {
                            TextField(key, text: $project.fields.field(key), axis: .vertical)
                            if let choices = options[key] {
                                Menu("选择") {
                                    ForEach(choices, id: \.self) { c in Button(c) { project.fields[key] = c } }
                                }.fixedSize()
                            }
                        }
                    }
                }
                Section("拍摄资源 · 保留原有引用") {
                    ForEach($project.resources) { $r in
                        TextField(r.kind, text: $r.name)
                        if r.kind == "地点" {
                            TextField("拍摄地址", text: Binding(get: { r.address ?? "" }, set: { r.address = $0 }))
                        }
                    }
                    Menu("添加资源") {
                        ForEach(["人物", "成员", "地点", "设备"], id: \.self) { kind in
                            Button(kind) { project.resources.append(Resource(kind: kind, name: "")) }
                        }
                    }
                }
                if studio.book.project(project.id) != nil {
                    Button("解散分组…", role: .destructive) { dissolve = true }
                }
            }.formStyle(.grouped)
        }.frame(width: 530, height: 490).padding()
            .confirmationDialog(
                "解散后 \(members.count) 份内容转入未归组，项目资料将移除。", isPresented: $dissolve, titleVisibility: .visible
            ) {
                Button("解散", role: .destructive) {
                    studio.checkpoint()
                    studio.book.updateProject(project, dissolve: true)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
    }
}
struct DraftRow: View {
    @Environment(\.colorScheme) private var appearance
    private var ink: Color { appearance == .dark ? Color(white: 0.96) : Color(white: 0.10) }
    private var subdued: Color { appearance == .dark ? Color(white: 0.79) : Color(white: 0.34) }
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @FocusState var focused: Bool
    @FocusState var styleFocused: Bool
    @FocusState var deleteFocused: Bool
    @State var hover = false
    @State var mark = false
    @State var deleting = false
    @State var moving = false
    @State var copy = false
    @State var destination: UUID?
    let colors: [String: Color] = ["橙": .orange, "青": .teal, "紫": .purple, "红": .red]
    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(colors[draft.state.tint] ?? Color.clear).frame(width: 4)
            Button {
                studio.trail.removeAll()
                studio.book.open(draft)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text((draft.state.pinned ? "↑ " : "") + draft.state.emoji + studio.book.dayDisplay(draft))
                        .lineLimit(1)
                        .foregroundStyle(ink)
                    Text(studio.book.name(draft.owner) + " · " + draft.kind.rawValue).font(.caption)
                        .foregroundStyle(subdued).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.focused($focused).help(studio.book.dayDisplay(draft))
            HStack(spacing: 6) {
                Button {
                    mark = true
                } label: {
                    Image(systemName: "bookmark")
                }.focused($styleFocused).help("书签与置顶").accessibilityLabel("书签与置顶")
                Button {
                    deleting = true
                } label: {
                    Image(systemName: "trash")
                }.focused($deleteFocused).help("删除草稿").accessibilityLabel("删除草稿")
            }.opacity(hover || focused || styleFocused || deleteFocused || mark ? 1 : 0)
        }.buttonStyle(.plain).padding(.vertical, 4).onHover { hover = $0 }
            .popover(isPresented: $mark) {
                VStack {
                    TextField("Emoji", text: $draft.state.emoji)
                    Picker("高亮", selection: $draft.state.tint) {
                        Text("无").tag("")
                        ForEach(colors.keys.sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("置顶", isOn: $draft.state.pinned)
                    Button("清除样式") {
                        draft.state.emoji = ""
                        draft.state.pinned = false
                        draft.state.tint = ""
                    }
                }.padding().frame(width: 190)
            }
            .contextMenu {
                Button("书签") { mark = true }
                ForEach([true, false], id: \.self) { duplicate in
                    Menu(duplicate ? "复制到" : "移到") {
                        Button("未归组") {
                            destination = nil
                            copy = duplicate
                            moving = true
                        }.disabled(!duplicate && draft.owner == nil)
                        ForEach(studio.book.prefs.projects.filter { duplicate || draft.owner != $0.id }) { p in
                            Button(p.name) {
                                destination = p.id
                                copy = duplicate
                                moving = true
                            }
                        }
                    }
                }
                Button("删除", role: .destructive) { deleting = true }
            }
            .confirmationDialog(
                "删除「\(draft.label)」？" + studio.book.impact(draft), isPresented: $deleting,
                titleVisibility: .visible
            ) {
                Button(draft.kind == .plan ? "移回待排并保留历史" : "删除并保留安排", role: .destructive) {
                    let d = draft
                    studio.perform { book in
                        if d.kind == .plan { try book.removeDay(d.id, to: nil) } else { book.delete(d) }
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(
                "目标为「\(studio.book.name(destination))」。含正文、画面、本稿画板与参考、通告（含手填联系方式）和布置。移除项目资源与上游链接。\(copy ? "原稿保持不变。" : (draft.kind == .plan ? "整日连同安排与通告移入目标项目，原项目不再保留该拍摄日。" : studio.book.impact(draft)))",
                isPresented: $moving, titleVisibility: .visible
            ) {
                Button(copy ? "独立复制" : "移动") {
                    studio.checkpoint()
                    studio.book.relocate(draft, to: destination, copy: copy)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(studio.book.referenceSummary(draft).joined(separator: "\n"))
            }
    }
}
