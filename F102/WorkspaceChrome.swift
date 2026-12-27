import SwiftUI

struct WorkHeader<Actions: View>: View {
    @EnvironmentObject private var studio: Studio
    let title: String
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !studio.trail.isEmpty && studio.book.tab != .media {
                    Button("返回", systemImage: "chevron.left") { studio.goBack() }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("返回来源")
                }
                Text(title).lineLimit(1).truncationMode(.middle).font(.system(size: 19, weight: .semibold))
                    .frame(minWidth: 54, maxWidth: 310, alignment: .leading).help(title).layoutPriority(-0.5)
                Spacer(minLength: 0)
                actions()
            }.controlSize(.regular).padding(.horizontal, 16).frame(height: 52)
            Divider()
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

struct InspectorButton: View {
    @EnvironmentObject private var studio: Studio
    var body: some View {
        Button(studio.showInspector ? "隐藏检查器" : "显示检查器", systemImage: "sidebar.right") {
            studio.showInspector.toggle()
        }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 28, height: 28)
            .foregroundStyle(studio.showInspector ? Color.accentColor : Color.secondary)
            .help("显示或隐藏检查器  ⌥⌘I")
    }
}

struct WorkSplit<Content: View, Inspector: View>: View {
    let show: Bool
    @ViewBuilder var content: () -> Content
    @ViewBuilder var inspector: () -> Inspector
    @State private var panel: CGFloat = 280
    @State private var origin: CGFloat?
    static func width(_ width: CGFloat, wished: CGFloat) -> CGFloat {
        min(max(230, wished), max(230, min(410, width - 520)))
    }
    var body: some View {
        GeometryReader { proxy in
            let width = Self.width(proxy.size.width, wished: panel)
            HStack(spacing: 0) {
                content().frame(
                    width: max(0, proxy.size.width - (show ? width + 1 : 0)), height: proxy.size.height,
                    alignment: .topLeading
                ).clipped()
                if show {
                    Divider()
                    inspector().frame(width: width, height: proxy.size.height, alignment: .topLeading)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.42)).clipped()
                }
            }
            .overlay(alignment: .trailing) {
                if show {
                    Color.clear.frame(width: 7).contentShape(Rectangle())
                        .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                                .onChanged { v in
                                    if origin == nil { origin = width }
                                    panel = Self.width(
                                        proxy.size.width, wished: (origin ?? width) - v.translation.width)
                                }.onEnded { _ in origin = nil }
                        )
                        .onTapGesture(count: 2) { panel = 280 }
                        .offset(x: 3 - width).accessibilityLabel("调整检查器宽度")
                }
            }
        }
    }
}

struct DraftTitleButton: View {
    @Binding var draft: Draft
    @State private var open = false
    var body: some View {
        Button("编辑稿件信息", systemImage: "pencil") { open = true }
            .buttonStyle(.borderless).labelStyle(.iconOnly).help("标题与稿件信息")
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(draft.kind.rawValue).font(.headline)
                    TextField("标题", text: $draft.title)
                    if draft.kind == .plan {
                        TextField("拍摄日期", text: $draft.date)
                        TextField(
                            "组名", text: Binding(get: { draft.state.unit ?? "" }, set: { draft.state.unit = $0 })
                        )
                        TextField(
                            "开工时间 · 08:30",
                            text: Binding(
                                get: { draft.state.startTime ?? "" }, set: { draft.state.startTime = $0 }))
                    }
                    HStack {
                        Spacer()
                        Button("完成") { open = false }.keyboardShortcut(.defaultAction)
                    }
                }.textFieldStyle(.roundedBorder).padding(16).frame(width: 310)
            }
    }
}

struct DraftOutput: View {
    @EnvironmentObject private var studio: Studio
    let draft: Draft
    var layouts: [Layout] {
        switch draft.kind {
        case .call: [.call]
        case .plan: draft.state.secondary ? [.call] : [.day]
        case .text: [.writing]
        case .shots: [.sheet, .cards]
        }
    }
    private func paper(_ layout: Layout) -> Paper {
        Paper(layout == .call ? draft.editableNotice.printable() : draft, studio, layout)
    }
    var body: some View {
        Menu {
            ForEach(layouts, id: \.self) { layout in
                Button("预览 · " + layout.rawValue) { studio.preview(paper(layout)) }
                Button("导出 PDF · " + layout.rawValue) { paper(layout).output() }
                Button("打印 · " + layout.rawValue) { paper(layout).output(printing: true) }
                Divider()
            }
            if draft.kind == .shots {
                Button("分镜表 · 按当前列导出") {
                    let p = paper(.sheet)
                    p.selectedColumns = draft.state.layout.columns
                    p.output()
                }
            }
        } label: {
            Label("输出", systemImage: "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize().help("预览、导出 PDF 或打印")
        .disabled(draft.kind == .plan && draft.state.secondary && draft.currentNotice == nil)
    }
}

struct SheetHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 19, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(2).help(title)
    }
}
