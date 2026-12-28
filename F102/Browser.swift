import AVFoundation
import SwiftUI

struct MediaBrowser: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject var lib: Library
    @StateObject var deck = Deck()
    @State var mode = 0
    @State var pane = 0
    @State var notes = false
    @State var deliver = false
    @State var batch = false
    @State var collections = false
    @State var tagText = ""
    @State var scene = ""
    @State var title = ""
    @State var epoch = 0
    var body: some View {
        VStack(spacing: 0) {
            WorkHeader(title: "素材") {
                bar
                InspectorButton()
            }
            if lib.locked {
                Text("素材索引读取失败，请检查资料库后重新打开。")
            } else if lib.members.isEmpty && lib.catalog.choices.isEmpty {
                ContentUnavailableView {
                    Label("从已备份的原片开始", systemImage: "externaldrive")
                } description: {
                    Text("只引用文件，保留原始名称。也可先粘贴拍摄记录。")
                } actions: {
                    Button("打开素材文件夹") { lib.selectFolder() }.buttonStyle(.borderedProminent)
                }
            } else {
                filters.padding(.horizontal, 16).padding(.vertical, 8)
                Divider()
                WorkSplit(show: studio.showInspector) {
                    HStack(spacing: 8) {
                        browser.frame(minWidth: 164, idealWidth: 216, maxWidth: 246)
                        Divider()
                        VStack {
                            PlayerPane(deck: deck, library: lib).frame(
                                minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
                            navigation
                        }.layoutPriority(1)
                    }.padding(10)
                } inspector: {
                    inspector.padding(12)
                }
                if let file = deck.media, file.video, file.status == .ready {
                    Divider()
                    SelectionTimeline(deck: deck, library: lib, file: file, onSelect: jump)
                        .id(file.id)
                }
            }
        }
        .sheet(isPresented: $deliver) { Handoff(lib: lib) }.sheet(isPresented: $notes) { Notes(lib: lib) }
        .alert("素材", isPresented: Binding(get: { lib.error != nil }, set: { if !$0 { lib.error = nil } })) {
            Button("好") { lib.error = nil }
        } message: {
            Text(lib.error ?? "")
        }
        .onAppear {
            deck.watch()
            let choice = lib.catalog.choices.first {
                $0.id == lib.catalog.lastChoice && $0.media == lib.catalog.last
            }
            deck.open(lib.selected, choice: choice)
        }
        .onDisappear { deck.leave() }
        .onChange(of: lib.catalog.last) { _, _ in
            if deck.media?.id != lib.catalog.last { deck.open(lib.selected) }
        }
        .onChange(of: lib.selected?.status) { _, _ in
            if deck.media?.status != lib.selected?.status { deck.open(lib.selected) }
        }
        .onChange(of: lib.catalog.choices.count) { _, _ in
            pane = 1
        }
        .onChange(of: lib.catalog.choices.first(where: { $0.id == deck.editingID })?.name) { _, title in
            if let title { deck.choiceName = title }
        }
        .onChange(of: deck.editingID) { previous, editing in
            if editing == nil, previous != nil, previous == lib.catalog.lastChoice,
                deck.media?.id == lib.catalog.last {
                lib.catalog.lastChoice = nil
            }
        }
        .onChange(of: deck.playingList) { wasPlaying, playing in
            guard wasPlaying, !playing, let id = deck.editingID, let file = deck.media else { return }
            if lib.catalog.last != file.id { lib.choose([file.id]) }
            if lib.catalog.lastChoice != id { lib.catalog.lastChoice = id }
        }
        .task { await lib.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) {
            _ in Task { await lib.refresh() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) {
            _ in Task { await lib.refresh() }
        }
    }
    var bar: some View {
        HStack {
            Menu("来源") {
                Button("打开素材文件夹") { lib.selectFolder() }
                ForEach(lib.catalog.roots) { root in
                    Menu(root.path + (root.active ? "" : " · 已移出")) {
                        Button("打开 / 继续扫描") { lib.start(root.url) }
                        Button("重新选择并核对") { lib.selectFolder(root) }
                        if root.active { Button("移出素材库（保留原片）") { lib.remove(root) } }
                    }
                }
                Divider()
                Button("刷新在线状态") { Task { await lib.refresh() } }
                Button("清理缩略图缓存") { epoch += 1 }
            }.fixedSize().disabled(lib.scanning)
            if lib.scanning { Button("暂停") { lib.scanJob?.cancel() } }
            Text(lib.scanning || lib.filter.title.isEmpty ? lib.progress : lib.filter.title).font(.caption)
                .frame(maxWidth: 145)
                .lineLimit(1).foregroundStyle(.secondary)
            Button("交给剪辑师") { deliver = true }.fixedSize()
            Button("粘贴拍摄记录") { notes = true }
            Button("精选 · \(lib.catalog.ordered.count)") {
                pane = 2
                studio.showInspector = true
            }
            Button("导出 CSV") { lib.exportCSV() }.disabled(lib.catalog.ordered.isEmpty)
        }.disabled(lib.locked)
    }
    var filters: some View {
        HStack {
            Picker("搜索", selection: $mode) {
                Text("文件").tag(0)
                Text("选段").tag(1)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 120)
            TextField("搜索文件名、日期、场景、标签或备注", text: $lib.filter.query)
            Menu("筛选 · \(lib.filter.values.values.flatMap{$0}.count)") {
                ForEach(Rule.fields, id: \.self) { field in
                    Menu(field) {
                        let values = Set(lib.members.flatMap { Rule.facets($0)[field] ?? [] }).filter {
                            !$0.isEmpty
                        }.sorted()
                        ForEach(values, id: \.self) { s in
                            Toggle(
                                s,
                                isOn: Binding(
                                    get: { lib.filter.values[field]?.contains(s) == true },
                                    set: { yes in
                                        if yes {
                                            lib.filter.values[field, default: []].insert(s)
                                        } else {
                                            lib.filter.values[field]?.remove(s)
                                        }
                                    }))
                        }
                    }
                }
            }.fixedSize()
            Button("清空") { lib.filter = Rule() }
            Menu("智能集合") {
                Button("保存当前条件") { collections = true }
                ForEach(lib.catalog.rules) { rule in
                    Menu(rule.title) {
                        Button("应用") { lib.filter = rule }
                        Button("删除规则") { lib.catalog.rules.removeAll { $0.id == rule.id } }
                    }
                }
            }.fixedSize()
                .popover(isPresented: $collections) {
                    HStack {
                        TextField("集合名称", text: $title)
                        Button("保存") {
                            var r = lib.filter
                            r.id = UUID()
                            r.title = title
                            lib.catalog.rules.append(r)
                            title = ""
                            collections = false
                        }.disabled(title.isEmpty)
                    }.padding().frame(width: 265)
                }
            Button("批量 · \(lib.selection.count)") { batch = true }.popover(isPresented: $batch) {
                VStack {
                    TextField("追加标签（空格分隔）", text: $tagText)
                    TextField("替换场景，留空保留", text: $scene)
                    HStack {
                        Button("撤销上次") {
                            lib.undoBatch()
                            batch = false
                        }.disabled(lib.undoFiles.isEmpty)
                        Button("应用") {
                            lib.batch(tagText, scene)
                            batch = false
                        }.disabled(lib.selection.isEmpty)
                    }
                }.padding().frame(width: 265)
            }
        }.controlSize(.small)
    }
    var matches: [Choice] {
        let active = Set(lib.members.map(\.id))
        return lib.catalog.choices.filter { c in
            active.contains(c.media) && lib.files[c.media].map { lib.filter.matches($0, c) } == true
        }
    }
    @ViewBuilder var browser: some View {
        VStack(alignment: .leading) {
            Text(mode == 0 ? "\(lib.results.count) 个文件" : "\(matches.count) 条选段").foregroundStyle(.secondary)
            if mode == 0 {
                List(lib.results, selection: Binding(get: { lib.selection }, set: { lib.choose($0) })) { m in
                    FileRow(m: m).id("\(epoch)-\(m.id)").tag(m.id)
                }.listStyle(.plain)
            } else {
                List(matches) { c in
                    Button {
                        jump(c)
                        pane = 1
                    } label: {
                        VStack(alignment: .leading) {
                            Text(c.name)
                            Text(SelectionTime.brief(c) + "  " + c.tags).font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                }.listStyle(.plain)
            }
            Button(mode == 0 ? "结果视频整条加入精选" : "结果选段加入精选") {
                if mode == 0 { lib.fromResults() } else { lib.append(matches.map(\.id)) }
                pane = 2
            }.controlSize(.small)
        }
    }
    var navigation: some View {
        HStack {
            Button {
                move(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            Button {
                move(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            if let m = lib.selected, m.status == .ready {
                Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.url]) }
                Label("只拖整条原片", systemImage: "hand.draw").draggable(m.url)
            }
        }.controlSize(.small).font(.caption)
    }
    func move(_ step: Int) {
        let results = lib.results
        let n = (results.firstIndex { $0.id == lib.catalog.last } ?? (step > 0 ? -1 : results.count)) + step
        if results.indices.contains(n) { lib.choose([results[n].id]) }
    }
    func jump(_ c: Choice) {
        guard let m = lib.files[c.media] else { return }
        lib.choose([m.id])
        lib.catalog.lastChoice = c.id
        deck.open(m, choice: c)
    }
    var inspector: some View {
        VStack {
            Picker("面板", selection: $pane) {
                Text("信息").tag(0)
                Text("选段").tag(1)
                Text("精选").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if pane == 2 {
                        reel
                    } else if let m = lib.selected {
                        Text(m.file).font(.headline).textSelection(.enabled)
                        Text(m.person + "   " + m.date + " · " + m.status.rawValue).font(.caption)
                            .foregroundStyle(.secondary)
                        if pane == 0 {
                            FileInfo(value: Binding(get: { lib.files[m.id] ?? m }, set: { lib.update([$0]) }))
                        } else {
                            ForEach($lib.catalog.choices) { $c in
                                if c.media == m.id {
                                    VStack(alignment: .leading) {
                                        TextField("选段名称", text: $c.name)
                                            .help("修改选段名称，不改变原片文件名")
                                        Text(SelectionTime.brief(c)).monospacedDigit().font(.caption)
                                        Stepper("评分 \(c.rating)", value: $c.rating, in: 0...5)
                                        TextField("选段标签", text: $c.tags)
                                        TextField("选段备注", text: $c.note, axis: .vertical)
                                        HStack {
                                            Button("回看") { jump(c) }
                                            Button("+ 精选") { lib.append([c.id]) }
                                            Menu("补拍") {
                                                Button("新建计划") {
                                                    studio.book.add(
                                                        Draft(kind: .plan, items: [Item(text: c.note)]))
                                                }
                                                ForEach(studio.book.drafts.filter { $0.kind == .plan }) { d in
                                                    Button(d.label) {
                                                        if let i = studio.book.drafts.firstIndex(where: {
                                                            $0.id == d.id
                                                        }) {
                                                            studio.book.drafts[i].items.append(
                                                                Item(text: c.note))
                                                        }
                                                    }
                                                }
                                            }.disabled(c.note.isEmpty)
                                        }
                                    }.padding(6).background(
                                        lib.catalog.lastChoice == c.id
                                            ? Color.accentColor.opacity(0.1) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            ForEach(lib.catalog.points.filter { $0.media == m.id }) { p in
                                Button("⚑ " + SelectionTime.elapsed(p.time.cm) + " " + p.text) {
                                    deck.seek(p.time.cm)
                                }
                            }
                        }
                    } else {
                        Text("选取文件以查看详情").foregroundStyle(.secondary)
                    }
                }.padding(3)
            }
        }.controlSize(.small)
    }
    var reel: some View {
        let list = lib.catalog.ordered
        let index = lib.catalog.reel
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker("清单", selection: $lib.catalog.reel) {
                    ForEach(lib.catalog.reels.indices, id: \.self) { i in
                        Text(lib.catalog.reels[i].title).tag(i)
                    }
                }.labelsHidden()
                Button("新建") {
                    lib.catalog.reels.append(Reel())
                    lib.catalog.reel = lib.catalog.reels.count - 1
                }
            }
            TextField("清单名称", text: $lib.catalog.reels[index].title)
            Text(
                String(format: "%d 段 · %.3f 秒", list.count, list.reduce(CMTime.zero) { $0 + $1.length }.seconds)
            ).font(.headline)
            Button("连续预览") {
                let items = list.compactMap { c in lib.files[c.media].map { ($0, c) } }
                guard items.count == list.count, items.allSatisfy({ $0.0.verify() == .ready }) else {
                    lib.error = "清单存在离线或身份不明的原片"
                    return
                }
                deck.queue = items
                deck.advance()
            }.disabled(list.isEmpty)
            ForEach(Array(list.enumerated()), id: \.offset) { n, c in
                VStack(alignment: .leading) {
                    Button("\(n+1)  " + c.name) { jump(c) }.lineLimit(2)
                    Text(
                        (lib.files[c.media]?.person ?? "") + "  " + c.tags + " · "
                            + String(format: "%.2fs", c.length.seconds)
                    ).foregroundStyle(.secondary)
                    HStack {
                        Button("↑") { reorder(n, n - 1) }.disabled(n == 0)
                        Button("↓") { reorder(n, n + 1) }.disabled(n + 1 == list.count)
                        Button("移除") { lib.catalog.reels[index].order.remove(at: n) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6).background(
                    .quaternary, in: RoundedRectangle(cornerRadius: 6)
                )
                .draggable("reel-\(n)").dropDestination(for: String.self) { v, _ in
                    guard let s = v.first, s.hasPrefix("reel-"), let a = Int(s.dropFirst(5)) else {
                        return false
                    }
                    reorder(a, n)
                    return true
                }
            }
        }
    }
    func reorder(_ a: Int, _ b: Int) {
        let i = lib.catalog.reel
        var order = lib.catalog.reels[i].order
        guard order.indices.contains(a), order.indices.contains(b) else { return }
        let id = order.remove(at: a)
        order.insert(id, at: b)
        lib.catalog.reels[i].order = order
    }
}
struct FileRow: View {
    let m: Media
    @State var thumb: CGImage?
    var body: some View {
        HStack {
            Group {
                if let thumb {
                    Image(decorative: thumb, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: m.video ? "film" : "photo")
                }
            }.frame(width: 54, height: 42)
            VStack(alignment: .leading) {
                Text(m.label).lineLimit(1).help(m.path)
                Text(
                    m.status == .ready
                        ? (m.person.isEmpty && m.date.isEmpty
                            ? m.url.deletingLastPathComponent().lastPathComponent : m.person + " " + m.date)
                        : m.status.rawValue
                ).font(.caption).lineLimit(2).foregroundStyle(.secondary)
            }
        }.task(id: m.status) { thumb = await Probe.thumb(m) }
    }
}
struct FileInfo: View {
    @Binding var value: Media
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(value.path).lineLimit(4).textSelection(.enabled)
            Text(
                "\(value.tech.width) × \(value.tech.height) · " + value.tech.details + " " + value.tech.created)
            if !value.tech.issue.isEmpty { Text(value.tech.issue).foregroundStyle(.orange) }
            Grid(alignment: .leading) {
                field("显示名", $value.name)
                field("项目", $value.project)
                field("日期", $value.date)
                field("摄影师", $value.person)
                field("机位", $value.camera)
                field("场景", $value.scene)
                field("标签", $value.tags)
                field("备注", $value.note)
            }
            Stepper("星级 \(value.rating)", value: $value.rating, in: 0...5)
            Picker("评价", selection: $value.pick) { ForEach(["未评", "首选", "不选"], id: \.self) { Text($0) } }
                .pickerStyle(.segmented).labelsHidden()
        }.font(.caption)
    }
    func field(_ title: String, _ value: Binding<String>) -> some View {
        GridRow {
            Text(title)
            TextField(title, text: value, axis: .vertical).labelsHidden()
        }
    }
}
