import SwiftUI

@MainActor class Delegate: NSObject, NSApplicationDelegate {
    let studio = Studio(background: true)
    let library = Library()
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
                } else if let i = studio.book.current {
                    let d = studio.book.drafts[i]
                    DraftView(draft: studio.binding(d)).id(d.id)
                } else {
                    ContentUnavailableView {
                        Label(studio.book.tab.rawValue, systemImage: studio.book.tab.symbol)
                    } description: {
                        Text(studio.book.tab == .day ? "从一张空白通告开始，或安排今天的镜头。" : "新建一份草稿，随时继续。")
                    } actions: {
                        createButtons.buttonStyle(.borderedProminent)
                    }
                }
            }.navigationTitle(studio.book.tab.rawValue)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) { createButtons.disabled(studio.locked) }
                }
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
        .sheet(isPresented: $studio.settings) { ServiceSettings() }
        .sheet(item: $creating) { NewDraft(kind: $0, owner: studio.book.scopeID) }
        .alert(
            "F102", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })
        ) {
            Button("好") { studio.error = nil }
        } message: {
            Text(studio.error ?? "")
        }
    }
    @State var creating: Kind?
    @ViewBuilder var createButtons: some View {
        if !studio.trail.isEmpty && studio.book.tab != .media {
            Button("返回", systemImage: "arrow.backward") {
                if let (d, i) = studio.trail.popLast() { studio.jump(d, i, remember: false) }
            }
        }
        switch studio.book.tab {
        case .media:
            Button("打开素材文件夹", systemImage: "folder.badge.plus") { library.selectFolder() }.disabled(
                library.locked)
        case .writing: Button("新建创作稿", systemImage: "plus") { creating = .text }
        case .board: Button("新建分镜", systemImage: "plus") { creating = .shots }
        case .day:
            Menu("新建拍摄日", systemImage: "calendar.badge.plus") {
                Button("直接新建空白通告") { creating = .call }
            } primaryAction: {
                creating = .plan
            }
        }
    }
}
struct DraftView: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    var layouts: [Layout] {
        switch draft.kind {
        case .call: [.call]
        case .plan: draft.state.secondary ? [.call] : [.day]
        case .text: [.writing]
        case .shots: [.sheet, .cards]
        }
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                if draft.kind != .call {
                    TextField(draft.kind.rawValue + "标题", text: $draft.title).font(.title2.bold()).frame(
                        minHeight: 34
                    ).help(draft.label)
                        .textFieldStyle(
                            .plain)
                } else {
                    Text(draft.currentNotice?.content.title ?? draft.label).font(.title2.bold())
                    Spacer()
                }
                Text(studio.book.name(draft.owner)).foregroundStyle(.secondary).lineLimit(1).frame(
                    maxWidth: 110)
                if draft.kind == .plan { TextField("拍摄日期", text: $draft.date).frame(width: 128) }
                Menu("导出 PDF") {
                    ForEach(layouts, id: \.self) { layout in
                        Button(layout.rawValue + " · A4") {
                            Paper(layout == .call ? draft.editableNotice.printable() : draft, studio, layout)
                                .output()
                        }
                    }
                    if draft.kind == .shots {
                        Button("分镜表 · 按当前列导出") {
                            let p = Paper(draft, studio, .sheet)
                            p.selectedColumns = draft.state.layout.columns
                            p.output()
                        }
                    }
                    ForEach(layouts, id: \.self) { layout in
                        Button("打印" + layout.rawValue) {
                            Paper(layout == .call ? draft.editableNotice.printable() : draft, studio, layout)
                                .output(printing: true)
                        }
                    }
                }.fixedSize().disabled(
                    draft.kind == .plan && draft.state.secondary && draft.currentNotice == nil)
            }
            Divider()
            switch draft.kind {
            case .call: CallSheet(draft: $draft)
            case .plan: DayView(draft: $draft)
            case .text: Writing(draft: $draft)
            case .shots: Board(draft: $draft)

            }
        }.padding(14)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建" + (kind == .plan ? "拍摄日" : kind.rawValue)).font(.title2.bold())
            TextField("标题（可选）", text: $title)
            Picker("归属", selection: $owner) {
                Text("未归组").tag(UUID?.none)
                ForEach(studio.book.prefs.projects.filter { !$0.archived }) { p in
                    Text(p.name).tag(Optional(p.id))
                }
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
