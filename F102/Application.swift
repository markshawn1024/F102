import SwiftUI

@MainActor class Delegate: NSObject, NSApplicationDelegate {
    let studio = Studio()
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
@main struct Application: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("F102", id: "main") {
            Root(studio: delegate.studio, library: delegate.library)
                .environmentObject(delegate.studio)
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                .frame(minWidth: 980, minHeight: 600)
        }.defaultSize(width: 1210, height: 780)
            .commands {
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
            List {
                Section("工作区") {
                    ForEach(SectionID.allCases, id: \.self) { tab in
                        Button {
                            studio.book.tab = tab
                            studio.book.selected = studio.book.drafts.first { $0.kind.tab == tab }?.id
                        } label: {
                            Label(tab.rawValue, systemImage: tab.symbol).font(.headline).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.vertical, 5)
                            .listRowBackground(
                                studio.book.tab == tab ? Color.accentColor.opacity(0.16) : Color.clear)
                    }
                }
                Section("草稿") {
                    ForEach(studio.book.drafts.filter { $0.kind.tab == studio.book.tab }) { d in
                        Button {
                            studio.book.open(d)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(d.label).lineLimit(1)
                                Text(d.kind.rawValue + " · " + (d.project.isEmpty ? "未归组" : d.project)).font(
                                    .caption
                                ).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.vertical, 3)
                            .listRowBackground(
                                studio.book.selected == d.id ? Color.secondary.opacity(0.14) : .clear)
                    }
                }
            }.navigationSplitViewColumnWidth(min: 175, ideal: 218, max: 320)
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Image(systemName: studio.dirty ? "circle.dashed" : "checkmark.circle")
                        Text(studio.locked ? "已停止写入" : studio.dirty ? "等待保存" : "已存于本机")
                        Spacer()
                    }.font(.caption).foregroundStyle(.secondary).padding()
                }
        } detail: {
            Group {
                if studio.book.tab == .media {
                    MediaBrowser(lib: library)
                } else if studio.locked {
                    Button("重新读取资料库") { studio.load() }
                } else if let i = studio.book.current {
                    let d = studio.book.drafts[i]
                    DraftView(
                        draft: Binding(
                            get: { studio.book.drafts.first { $0.id == d.id } ?? d },
                            set: { new in
                                if let j = studio.book.drafts.firstIndex(where: { $0.id == d.id }) {
                                    studio.book.drafts[j] = new
                                }
                            })
                    ).id(d.id)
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
        .alert(
            "F102", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })
        ) {
            Button("好") { studio.error = nil }
        } message: {
            Text(studio.error ?? "")
        }
    }
    @ViewBuilder var createButtons: some View {
        switch studio.book.tab {
        case .media:
            Button("打开素材文件夹", systemImage: "folder.badge.plus") { library.selectFolder() }.disabled(
                library.locked)
        case .writing: Button("新建创作稿", systemImage: "plus") { studio.add(.text) }
        case .board: Button("新建分镜", systemImage: "plus") { studio.add(.shots) }
        case .day:
            Button("新建计划", systemImage: "calendar.badge.plus") { studio.add(.plan) }
            Button("空白通告", systemImage: "doc.badge.plus") { studio.add(.call) }
        }
    }
}
struct DraftView: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    var layouts: [Layout] {
        switch draft.kind {
        case .call: [.call]
        case .plan: [.day]
        case .text: [.writing]
        case .shots: [.sheet, .cards]
        }
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                TextField(draft.kind.rawValue + "标题", text: $draft.title).font(.title.bold()).textFieldStyle(
                    .plain)
                TextField("项目（可选）", text: $draft.project).frame(width: 145)
                if draft.kind.tab == .day { TextField("拍摄日期", text: $draft.date).frame(width: 128) }
                Menu("导出 PDF") {
                    ForEach(layouts, id: \.self) { layout in
                        Button(layout.rawValue + " · A4") { Paper(draft, studio, layout).output() }
                    }
                }.fixedSize()
            }
            Divider()
            switch draft.kind {
            case .call:
                Form {
                    Section("集合信息") {
                        TextField("集合时间", text: $draft.meeting)
                        TextField("地址", text: $draft.address, axis: .vertical)
                        TextField("联系人", text: $draft.contact)
                        TextField("联系方式", text: $draft.phone)
                    }
                    Section("当日安排") {
                        TextField("逐行填写安排", text: $draft.schedule, axis: .vertical).lineLimit(5...)
                    }
                    Section("注意事项") {
                        TextField("交通、停车及其他提醒", text: $draft.notes, axis: .vertical).lineLimit(3...)
                    }
                }.formStyle(.grouped)
            default: Production(draft: $draft)
            }
        }.padding(22)
    }
}
