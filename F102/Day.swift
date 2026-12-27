import SwiftUI

private final class DayClick {
    var modifiers: NSEvent.ModifierFlags?
}

struct DayView: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var task: RequestPlan?
    @State private var library = false
    @State private var setupRow: Item?
    @State private var checks = false
    @State private var review: DayReview?
    @State private var selection = Set<UUID>()
    @State private var anchor: UUID?
    @State private var timingRow: Item?
    @State private var reveal: UUID?
    @FocusState private var tableFocus: Bool
    @State private var viewport = ShotViewport()
    @State private var click = DayClick()
    @State private var listener: Any?

    var boards: [Draft] { studio.book.boards(draft.owner) }
    var shots: [Item] { boards.flatMap(\.availableShots) }
    private var owner: UUID? { draft.owner }
    private var selected: Set<UUID> {
        if !selection.isEmpty { return selection }
        return Set([draft.state.focus].compactMap { $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkHeader(title: studio.book.dayDisplay(draft)) {
                DraftTitleButton(draft: $draft)
                Picker("拍摄日", selection: $draft.state.secondary) {
                    Text("拍摄计划").tag(false)
                    Text("通告单").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if !draft.state.secondary {
                    Menu("添加", systemImage: "plus") {
                        workChoices(before: nil)
                        Divider()
                        Button("从镜头库追加") {
                            library = true
                            studio.showInspector = true
                        }
                    }.fixedSize().buttonStyle(.borderedProminent)
                    Button("镜头库", systemImage: "rectangle.stack") {
                        library = !library || !studio.showInspector
                        studio.showInspector = true
                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        .foregroundStyle(library && studio.showInspector ? Color.accentColor : Color.secondary)
                        .help("切换镜头库和执行详情")
                    Menu {
                        Button("按顺序推算…") { calculate() }
                        Button("本地检查") { checks = true }
                        Button("AI 排期建议") { prepare(.planning) }
                        Button("AI 器材与布光") { prepare(.lighting) }
                        Divider()
                        Button("在排期板查看") { openBoard(draft.state.focus) }
                        Button(draft.state.notices.isEmpty ? "生成通告" : "查看通告") {
                            if draft.state.notices.isEmpty {
                                studio.checkpoint()
                                draft.generate(studio.book.noticeBase(draft))
                            } else {
                                draft.state.secondary = true
                            }
                        }
                    } label: {
                        Label("更多", systemImage: "ellipsis.circle")
                    }
                    .labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize().help("推算、检查与 AI 建议")
                }
                DraftOutput(draft: draft)
                InspectorButton()
            }
            if draft.state.secondary {
                CallSheet(draft: $draft)
            } else {
                let details = DayProjection(studio.book, day: draft)
                WorkSplit(show: studio.showInspector) {
                    table(details)
                } inspector: {
                    if library {
                        DayShelf(day: draft, boards: boards, close: { library = false }) { ids in
                            append(ids, before: nil)
                        }
                    } else {
                        inspector(details)
                    }
                }
            }
        }
        .sheet(isPresented: $checks) { diagnostics }
        .sheet(item: $task) { p in Review(plan: p) { rows in try acceptPlan(p, rows) } }
        .sheet(item: $setupRow) { row in SetupChooser(draft: $draft, row: row) }
        .sheet(item: $review) { review in DayReviewSheet(review: review) }
        .sheet(item: $timingRow) { row in
            DayTimeEditor(day: draft, row: row, original: studio.book)
        }
        .onChange(of: draft.items.map(\.id)) { _, ids in selection.formIntersection(ids) }
        .onChange(of: draft.state.focus) { _, id in
            if let id, !selection.contains(id) { selection = [id] }
        }
    }

    private func table(_ projection: DayProjection) -> some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            VStack(spacing: 0) {
                summary(projection, width: width)
                Divider()
                DayHeader(width: width)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(draft.items) { row in
                                DaySummaryRow(
                                    row: row, width: width, selected: selected.contains(row.id),
                                    details: projection, openTime: { timingRow = row },
                                    setup: { setupRow = row }
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    select(row.id, flags: click.modifiers ?? NSEvent.modifierFlags)
                                }
                                .simultaneousGesture(
                                    TapGesture(count: 2).onEnded {
                                        select(row.id, flags: [])
                                        library = false
                                        studio.showInspector = true
                                    }
                                )
                                .contextMenu { rowMenu(row) }
                                .dropDestination(for: String.self) { ids, point in
                                    let after = point.y > 24
                                    return drop(ids, before: after ? following(row.id) : row.id)
                                }
                                .id(row.id)
                            }
                            dropEnd
                        }.background(ShotScrollProbe(viewport: viewport).frame(width: 0, height: 0))
                    }
                    .focusable().focusEffectDisabled().focused($tableFocus)
                    .onMoveCommand { direction in
                        guard direction == .up || direction == .down else { return }
                        let by = direction == .up ? -1 : 1
                        if NSEvent.modifierFlags.contains(.option) {
                            shift(selected, delta: by)
                            return
                        }
                        let current =
                            draft.items.firstIndex { $0.id == draft.state.focus }
                            ?? (by < 0 ? draft.items.count : -1)
                        guard draft.items.indices.contains(current + by) else { return }
                        let id = draft.items[current + by].id
                        select(id, flags: NSEvent.modifierFlags)
                        proxy.scrollTo(id)
                    }.onKeyPress(.return) {
                        guard let row = draft.items.first(where: { $0.id == draft.state.focus }) else {
                            return .ignored
                        }
                        timingRow = row
                        return .handled
                    }
                    .onAppear {
                        if let id = draft.state.focus { proxy.scrollTo(id) }
                        if listener == nil {
                            // Gesture recognition may complete after the key was released.
                            let port = viewport
                            let state = click
                            listener = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
                                [weak port, weak state] event in
                                if event.window === port?.probe?.window {
                                    state?.modifiers = event.modifierFlags
                                }
                                return event
                            }
                        }
                    }
                    .onDisappear {
                        if let listener { NSEvent.removeMonitor(listener) }
                        listener = nil
                    }
                    .onChange(of: reveal) { _, id in
                        if let id {
                            proxy.scrollTo(id)
                            reveal = nil
                        }
                    }
                }
            }
        }
    }
    private var dropEnd: some View {
        VStack(spacing: 12) {
            if draft.items.isEmpty {
                Label("当天还没有安排", systemImage: "calendar.badge.plus").font(.headline)
                Button("打开镜头库") {
                    studio.showInspector = true
                    library = true
                }
            }
            Text("拖到末尾 · 右键插入事项 · ⌥↑↓ 调序")
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, minHeight: draft.items.isEmpty ? 198 : 58)
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { ids, _ in drop(ids, before: nil) }
    }

    private func summary(_ details: DayProjection, width: CGFloat) -> some View {
        let t = details.timeline
        return HStack(spacing: 10) {
            if width > 455 {
                Text(draft.date.isEmpty ? "日期待定" : draft.date).foregroundStyle(.secondary).lineLimit(1).help(
                    draft.date)
            }
            Text("\(t.minutes) 分钟").fontWeight(.medium)
            if t.unknown > 0 { Text("\(t.unknown) 项待定").foregroundStyle(.secondary) }
            if !t.end.isEmpty && width > 430 { Text("至 " + t.end).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            Button("推算", systemImage: "clock.arrow.2.circlepath") { calculate() }
            Button(details.problems.isEmpty ? "检查" : "检查 \(details.problems.count)") { checks = true }
                .foregroundStyle(details.problems.isEmpty ? Color.secondary : Color.orange)
        }.font(.callout).monospacedDigit().buttonStyle(.link)
            .padding(.horizontal, 12).frame(height: 38)
            .help("工作总量 \(t.minutes) 分钟 · 有时段的日程占用 \(t.occupied) 分钟 · \(t.unknown) 项时长待定")
    }

    @ViewBuilder private func inspector(_ projection: DayProjection) -> some View {
        if selected.count > 1 {
            multiInspector(projection)
        } else if let row = draft.items.first(where: { $0.id == draft.state.focus }) ?? draft.items.first {
            DayInspector(
                draft: $draft, item: itemBinding(row), projection: projection,
                time: { timingRow = row }, setup: { setupRow = row },
                board: { openBoard(row.id) }, checks: { checks = true },
                repeatOn: { destination in repeatRow(row, on: destination) },
                remove: { delete([row.id]) }
            )
            .id(row.id)
        } else {
            ContentUnavailableView("选择安排", systemImage: "sidebar.right", description: Text("使用上方「添加」或从镜头库拖入。"))
        }
    }
    private func itemBinding(_ row: Item) -> Binding<Item> {
        Binding(
            get: { draft.items.first(where: { $0.id == row.id }) ?? row },
            set: { value in
                guard let i = draft.items.firstIndex(where: { $0.id == row.id }) else { return }
                var d = draft
                let original = d.items[i]
                if value.info.status != original.info.status {
                    propose("变更执行状态 · " + value.info.status) { book, _ in
                        try book.editStrips(owner, ids: [original.stripID]) { _, rows in
                            if let j = rows.firstIndex(where: { $0.id == row.id }) {
                                rows[j].info.status = value.info.status
                            }
                        }
                    }
                    return
                }
                d.items[i] = value
                if original.info.camera != value.info.camera || original.info.personnel != value.info.personnel
                    || original.info.photographers != value.info.photographers
                    || original.info.locked != value.info.locked
                {
                    d.items[i].info.overlapKeys = nil
                    d.items[i].info.accepted = false
                }
                if value.source == nil, value.text != original.text,
                    let j = d.state.strips?.firstIndex(where: { $0.id == value.stripID })
                {
                    d.state.strips?[j].title = value.text
                }
                draft = d
            })
    }

    private func multiInspector(_ projection: DayProjection) -> some View {
        let chosen = draft.items.filter { selected.contains($0.id) }
        let statuses = Set(chosen.map { $0.info.status })
        let cameras = Set(chosen.map { $0.info.camera })
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("已选 \(chosen.count) 项").font(.headline)
                Text("只改动所选字段，保留各项其余安排。").font(.caption).foregroundStyle(.secondary)
                Menu("状态 · " + (statuses.count > 1 ? "混合" : statuses.first ?? "")) {
                    ForEach(Vocabulary.defaults["执行状态"] ?? [], id: \.self) { value in
                        Button(value) { batch { $0.info.status = value } }
                    }
                }
                Menu("机号 · " + (cameras.count > 1 ? "混合" : cameras.first ?? "")) {
                    ForEach(Vocabulary.defaults["机号"] ?? [], id: \.self) { value in
                        Button(value) { batch { $0.info.camera = value } }
                    }
                    Button("清空机号") { batch { $0.info.camera = "" } }
                }
                HStack {
                    Button("上移") { shift(selected, delta: -1) }
                    Button("下移") { shift(selected, delta: 1) }
                }
                Divider()
                ForEach(chosen) { r in Text(projection.subject(r)).lineLimit(2).help(projection.subject(r)) }
                Button("移除选中安排", role: .destructive) { delete(selected) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }

    private func select(_ id: UUID, flags: NSEvent.ModifierFlags) {
        if flags.contains(.shift), let anchor, let a = draft.items.firstIndex(where: { $0.id == anchor }),
            let b = draft.items.firstIndex(where: { $0.id == id })
        {
            selection = Set(draft.items[min(a, b)...max(a, b)].map(\.id))
        } else if flags.contains(.command) {
            var current = selected
            if !current.insert(id).inserted { current.remove(id) }
            selection = current
            anchor = id
        } else {
            selection = [id]
            anchor = id
        }
        draft.state.focus = selection.contains(id) ? id : selection.first
        tableFocus = true
    }
    private func following(_ id: UUID) -> UUID? {
        guard let i = draft.items.firstIndex(where: { $0.id == id }), i + 1 < draft.items.count else {
            return nil
        }
        return draft.items[i + 1].id
    }
    @ViewBuilder private func workChoices(before: UUID?) -> some View {
        ForEach(Vocabulary.defaults["事项"] ?? [], id: \.self) { title in
            Button(title == "休息" ? "休息 · 15 分钟" : title) {
                propose("添加" + title) { book, allocation in
                    try book.insertWork(
                        draft.id, title: title, minutes: title == "休息" ? 15 : nil,
                        before: before, allocations: allocation)
                }
            }
        }
    }
    @ViewBuilder private func rowMenu(_ row: Item) -> some View {
        let ids = selected.contains(row.id) ? selected : [row.id]
        Button("编辑时段与时长") { timingRow = row }
        Button("机位灯光图") { setupRow = row }
        Button("在排期板定位") { openBoard(row.id) }
        Divider()
        Menu("在此项前插入") { workChoices(before: row.id) }
        Menu("在此项后插入") { workChoices(before: following(row.id)) }
        Button("上移") { shift(ids, delta: -1) }
        Button("下移") { shift(ids, delta: 1) }
        Menu("另排本项补拍") {
            ForEach(studio.book.days(owner)) { d in
                Button(studio.book.dayDisplay(d)) { repeatRow(row, on: d.id) }
            }
            Button("新建拍摄日") { repeatRow(row, on: nil) }
        }
        Divider()
        Button("移除 \(ids.count) 项安排", role: .destructive) { delete(ids) }
    }
    private func openBoard(_ id: UUID?) {
        let strip = draft.items.first { $0.id == id }?.stripID
        studio.openProduction(owner, view: .strips, focus: strip)
    }
    private func calculate() {
        propose("按顺序推算 · 保留手填与锁定时段", confirm: true) { book, _ in
            guard let d = book.drafts.first(where: { $0.id == draft.id }),
                ShootClock.parse(d.state.startTime ?? "") != nil
                    || d.items.contains(where: { $0.schedulingAnchor && $0.interval != nil })
            else {
                throw Problem("请点标题旁的铅笔填写开工时间，或先给一项填写开始时间。")
            }
            try book.calculateDay(draft.id)
        }
    }
    private func batch(_ update: @escaping (inout Item) -> Void) {
        let ids = selected
        let groups = Set(draft.items.filter { ids.contains($0.id) }.map(\.stripID))
        propose("修改 \(ids.count) 项安排", confirm: true) { book, _ in
            try book.editStrips(owner, ids: groups) { _, rows in
                for i in rows.indices where ids.contains(rows[i].id) { update(&rows[i]) }
            }
        }
    }
    private func delete(_ ids: Set<UUID>) {
        propose("移除 \(ids.count) 项安排 · 保留分镜、布置与历史通告", confirm: true) { book, allocation in
            let remain = draft.items.map(\.id).filter { !ids.contains($0) }
            try book.resequence(draft.id, rows: remain, allocations: allocation, remove: ids)
        }
    }
    private func shift(_ ids: Set<UUID>, delta: Int) {
        let all = draft.items.map(\.id)
        guard let a = all.firstIndex(where: ids.contains), let b = all.lastIndex(where: ids.contains),
            delta < 0 ? a > 0 : b + 1 < all.count
        else { return }
        let slot = delta < 0 ? a - 1 : b + 2
        move(ids, before: slot < all.count ? all[slot] : nil)
    }
    private func move(_ ids: Set<UUID>, before: UUID?) {
        propose("调整执行顺序") { book, allocation in
            try book.moveRows(draft.id, ids: ids, before: before, allocations: allocation)
        }
    }
    private func drop(_ strings: [String], before: UUID?) -> Bool {
        guard let id = strings.first.flatMap(UUID.init(uuidString:)) else { return false }
        if draft.items.contains(where: { $0.id == id }) {
            let ids: Set<UUID> = selected.contains(id) ? selected : [id]
            guard before.map(ids.contains) != true else { return false }
            move(ids, before: before)
        } else if shots.contains(where: { $0.id == id }) {
            append([id], before: before)
        } else {
            return false
        }
        return true
    }
    private func append(_ ids: [UUID], before: UUID?) {
        let sources = Set(
            studio.book.days(owner).flatMap(\.items).filter { $0.info.status != "取消" }.compactMap(\.source))
        let duplicate = ids.contains(where: sources.contains)
        propose(duplicate ? "所选含已排镜头 · 另排补拍" : "从镜头库加入", confirm: duplicate) { book, allocations in
            let prior = Set(draft.items.map(\.id))
            // Submit a whole pending selection together. Moving each shot separately
            // would needlessly split jointly estimated strips and duplicate their setups.
            let fresh = ids.filter { !sources.contains($0) }
            let repeats = ids.filter(sources.contains)
            if !fresh.isEmpty { try book.schedule(owner, shots: fresh, scene: nil, to: draft.id) }
            if !repeats.isEmpty {
                try book.schedule(owner, shots: repeats, scene: nil, to: draft.id, repeatShoot: true)
            }
            guard let i = book.drafts.firstIndex(where: { $0.id == draft.id }) else { throw Problem("拍摄日已移除。") }
            let added = book.drafts[i].items.map(\.id).filter { !prior.contains($0) }
            if before != nil {
                try book.moveRows(draft.id, ids: Set(added), before: before, allocations: allocations)
            }
            book.drafts[i].state.focus = added.first
        }
    }
    private func repeatRow(_ row: Item, on target: UUID?) {
        propose("另排本项补拍 · 原记录保留", confirm: true) { book, _ in
            let day: UUID
            if let target {
                day = target
            } else {
                book.create(.plan, owner: owner)
                day = book.drafts[0].id
            }
            try book.repeatRow(row.id, from: draft.id, to: day)
        }
    }
    private func propose(_ title: String, confirm: Bool = false, _ operation: @escaping DayOperation) {
        do {
            let value = DayReview(title: title, original: studio.book, owner: owner, operation: operation)
            let next = try value.candidate([:])
            let prior = Set(studio.book.conflicts(draft).map(\.id))
            let conflicts = next.drafts.first { $0.id == draft.id }.map { next.conflicts($0) } ?? []
            if confirm || !next.scheduleChanges(from: studio.book, owner: owner).isEmpty
                || conflicts.contains(where: { !prior.contains($0.id) })
            {
                review = value
            } else {
                studio.perform { $0 = next }
            }
        } catch is SplitAllocation {
            review = DayReview(title: title, original: studio.book, owner: owner, operation: operation)
        } catch { studio.error = error.localizedDescription }
    }
    private var diagnostics: some View {
        DayChecks(draft: draft, shots: shots) { id in
            select(id, flags: [])
            reveal = id
            library = false
            studio.showInspector = true
            checks = false
        }
    }
}
