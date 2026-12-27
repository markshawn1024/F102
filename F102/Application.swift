import SwiftUI

@MainActor class Delegate: NSObject, NSApplicationDelegate {
    let studio = Studio(background: true)
    let library = Library(deferred: true)
    override init() {
        super.init()
        studio.checkOutput = { [weak library] url in try library?.safeDestination(url) }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        studio.save() && (library.locked || library.commit()) ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
struct Application: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("F102", id: "main") {
            Root(studio: delegate.studio, library: delegate.library)
                .environmentObject(delegate.studio)
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                .frame(minWidth: 980, minHeight: 600)
        }.defaultSize(width: 1210, height: 780)
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("设置…") { delegate.studio.settings = true }.keyboardShortcut(",")
                }
                CommandGroup(replacing: .undoRedo) {
                    Button("撤销") { delegate.studio.dispatchUndo(false) }.keyboardShortcut("z")
                    Button("重做") { delegate.studio.dispatchUndo(true) }.keyboardShortcut(
                        "z", modifiers: [.command, .shift])
                }
                CommandGroup(after: .sidebar) {
                    Button("显示或隐藏检查器") { delegate.studio.showInspector.toggle() }
                        .keyboardShortcut("i", modifiers: [.command, .option])
                }
                CommandGroup(replacing: .saveItem) {
                    Button("保存") {
                        delegate.studio.save()
                        delegate.library.commit()
                    }.keyboardShortcut("s")
                }
            }
    }
}

struct Root: View {
    @ObservedObject var studio: Studio
    let library: Library
    var body: some View {
        NavigationSplitView {
            Sidebar().disabled(studio.needsUpgrade || studio.loading)
        } detail: {
            Group {
                if studio.loading {
                    ProgressView("正在读取并核对本机资料…")
                } else if studio.needsUpgrade {
                    ContentUnavailableView {
                        Label("打开旧版资料库", systemImage: "externaldrive.badge.timemachine")
                    } description: {
                        Text("继续前请退出其他版本。F102 会先在资料库的 Backups 目录核对稿件与图片备份，再升级前期稿件。退出可保留旧格式。")
                    } actions: {
                        Button("退出") { NSApplication.shared.terminate(nil) }
                        Button("备份并打开") { studio.loadInBackground(allowUpgrade: true) }
                            .buttonStyle(.borderedProminent)
                    }
                } else if studio.book.tab == .media {
                    MediaBrowser(lib: library)
                } else if studio.locked {
                    Button("重新读取资料库") { studio.loadInBackground() }
                } else if studio.book.tab == .production {
                    if studio.book.prefs.scope == "*" {
                        ProductionProjects()
                    } else {
                        ProductionDesk(owner: studio.book.scopeID).id(studio.book.prefs.scope)
                    }
                } else if let i = studio.book.current {
                    let d = studio.book.drafts[i]
                    let draft = studio.binding(d)
                    Group {
                        switch d.kind {
                        case .text: Writing(draft: draft)
                        case .shots: Board(draft: draft)
                        case .plan: DayView(draft: draft)
                        case .call:
                            VStack(spacing: 0) {
                                WorkHeader(title: d.label) {
                                    DraftOutput(draft: d)
                                    InspectorButton()
                                }
                                CallSheet(draft: draft)
                            }
                        }
                    }.id(d.id)
                } else {
                    ContentUnavailableView {
                        Label(studio.book.tab.rawValue, systemImage: studio.book.tab.symbol)
                    } description: {
                        Text(studio.book.tab == .day ? "从一张空白通告开始，或安排今天的镜头。" : "新建一份草稿，随时继续。")
                    } actions: {
                        NewEntry().buttonStyle(.borderedProminent)
                    }
                }
            }.navigationTitle(LocalSettings.isolated ? "F102  ·  隔离工作区" : "F102")
        }
        .overlay(alignment: .bottomTrailing) {
            if let url = studio.savedOutput {
                HStack {
                    Button("在访达显示 " + url.lastPathComponent) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    Button("关闭") { studio.savedOutput = nil }
                }.padding(9).background(.regularMaterial).padding()
            }
        }
        .onChange(of: studio.locked, initial: true) { _, locked in
            if !locked { library.openIndex(studio.root) }
        }
        .sheet(isPresented: $studio.settings) { ServiceSettings() }
        .sheet(item: $studio.creating) { NewDraft(kind: $0, owner: studio.book.scopeID) }
        .alert(
            "F102", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })
        ) {
            Button("好") { studio.error = nil }
        } message: {
            Text(studio.error ?? "")
        }
    }
}
struct NewEntry: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        switch studio.book.tab {
        case .media, .production: EmptyView()
        case .writing: Button("新建创作稿", systemImage: "plus") { studio.creating = .text }
        case .board: Button("新建分镜", systemImage: "plus") { studio.creating = .shots }
        case .day:
            Menu("新建拍摄日", systemImage: "plus") {
                Button("新建拍摄计划") { studio.creating = .plan }
                Button("直接新建空白通告") { studio.creating = .call }
            } primaryAction: {
                studio.creating = .plan
            }
        }
    }
}
struct ProductionProjects: View {
    @EnvironmentObject var studio: Studio
    var book: Book { studio.book }
    var body: some View {
        VStack(spacing: 0) {
            WorkHeader(title: "制片统筹") {
                Text("选择项目后排期，所有改动只作用于所选范围").font(.callout).foregroundStyle(.secondary)
            }
            List {
                ForEach(book.prefs.projects.filter { !$0.archived }) { project in
                    section(project.id)
                }
                section(nil)
            }.listStyle(.inset)
        }
    }
    func section(_ owner: UUID?) -> some View {
        let days = book.days(owner)
        let pending = book.blocks(owner, day: nil)
        return Section {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(book.name(owner)).font(.headline)
                    Text("\(book.boards(owner).count) 份制作用稿　\(days.count) 个拍摄日　\(pending.count) 条待排")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                ForEach(ProductionView.allCases, id: \.self) { mode in
                    Button(mode.rawValue) { studio.openProduction(owner, view: mode) }.buttonStyle(.bordered)
                }
            }.padding(.vertical, 12)
        } header: {
            Text(owner.map { "项目 · " + String($0.uuidString.prefix(6)) } ?? "独立制作")
        }
    }
}
extension Kind: Identifiable { var id: String { rawValue } }
struct NewDraft: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) var dismiss
    let kind: Kind
    @State var owner: UUID?
    @State var title = ""
    @State var template = "空白"
    @State var date = ""
    @State var start = ""
    @State var unit = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: "新建" + (kind == .plan ? "拍摄日" : kind.rawValue))
            TextField("标题（可选）", text: $title)
            Picker("归属", selection: $owner) {
                Text("未归组").tag(UUID?.none)
                ForEach(studio.book.prefs.projects.filter { !$0.archived }) { p in
                    Text(p.name).tag(Optional(p.id))
                }
            }
            if kind == .plan {
                TextField("拍摄日期 · 2027-01-12", text: $date)
                TextField("开工时间 · 08:30", text: $start)
                TextField("组名（可选）", text: $unit)
            }
            if kind == .text {
                Picker("模板", selection: $template) { ForEach(Templates.names, id: \.self) { Text($0).tag($0) } }
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("创建") {
                    studio.checkpoint()
                    studio.book.create(
                        kind, owner: owner, title: title, items: kind == .text ? Templates.blocks(template) : []
                    )
                    if kind == .plan {
                        studio.book.drafts[0].date = date
                        studio.book.drafts[0].state.startTime = start
                        studio.book.drafts[0].state.unit = unit
                    }
                    if template == "Moodboard" { studio.book.drafts[0].state.secondary = true }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 410)
    }
}
enum Templates {
    static let names = ["空白", "创意与灵感", "项目策划案", "叙事结构", "人物小传", "文学脚本", "采访提纲", "解说词与旁白", "Moodboard"]
    static func blocks(_ name: String) -> [Item] {
        let slots = [
            "创意与灵感": ["灵感", "切入角度"], "项目策划案": ["主题与受众", "制作条件", "表现手法"], "叙事结构": ["开篇", "转折", "结尾"],
            "人物小传": ["人物", "经历", "待核实"], "文学脚本": ["场景", "动作", "对白"], "采访提纲": ["采访目的", "核心问题", "追问"],
            "解说词与旁白": ["画面", "旁白"],
        ]
        return (slots[name] ?? [""]).map { Item(detail: Details(heading: $0)) }
    }
}
