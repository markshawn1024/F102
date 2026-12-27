import SwiftUI

struct NoticeChange: Identifiable {
    var key: String, row: UUID?, old: String, local: String, incoming: String
    var id: String { key + (row?.uuidString ?? "") }
    var conflict: Bool { local != old && local != incoming }
}
extension NoticeBase {
    func values(_ key: String, _ id: UUID?) -> String {
        if key == "标题" { return title }
        if key == "日期" { return date }
        if key == "顺序" { return lines.map { $0.id.uuidString }.joined(separator: ",") }
        guard let r = lines.first(where: { $0.id == id }) else { return "" }
        switch key {
        case "时间": return r.time
        case "地点": return r.place
        case "事项": return r.event
        default: return r.line
        }
    }
    mutating func update(_ change: NoticeChange, from next: NoticeBase) {
        let incoming = change.incoming
        switch change.key {
        case "标题": title = incoming
        case "日期": date = incoming
        case "顺序":
            let order = Dictionary(
                next.lines.enumerated().map { ($0.element.id, $0.offset) },
                uniquingKeysWith: { first, _ in first })
            lines.sort { (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max) }
        case "删除": lines.removeAll { $0.id == change.row }
        case "新增":
            guard let n = next.lines.firstIndex(where: { $0.id == change.row }) else { return }
            // This ID may still exist after a previous deletion was ignored.
            lines.removeAll { $0.id == change.row }
            let following = Set(next.lines.dropFirst(n + 1).map(\.id))
            lines.insert(
                next.lines[n], at: lines.firstIndex(where: { following.contains($0.id) }) ?? lines.count)
        default:
            if let i = lines.firstIndex(where: { $0.id == change.row }) {
                switch change.key {
                case "时间": lines[i].time = incoming
                case "地点": lines[i].place = incoming
                default: lines[i].event = incoming
                }
            }
        // A field change cannot resurrect a missing row. Such a row is
        // reviewed explicitly as an addition at its current plan position.
        }
    }
}
extension Notice {
    static let labels = ["全组集合时间", "各岗位与个人到场时间", "地址", "联系人", "联系方式", "交通", "停车", "补充安排", "注意事项"]
    func changes(_ next: NoticeBase) -> [NoticeChange] {
        let old = base ?? NoticeBase()
        if old == next { return [] }
        var result: [NoticeChange] = []
        func add(_ key: String, _ id: UUID? = nil) {
            let a = old.values(key, id)
            let b = next.values(key, id)
            if a != b || key == "新增" || key == "删除" {
                result.append(
                    NoticeChange(key: key, row: id, old: a, local: content.values(key, id), incoming: b))
            }
        }
        add("标题")
        add("日期")
        let a = old.lines.map(\.id)
        let b = next.lines.map(\.id)
        let previous = Dictionary(old.lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let present = Set(b)
        let included = Set(content.lines.map(\.id))
        for id in a where !present.contains(id) { add("删除", id) }
        for row in next.lines {
            guard let prior = previous[row.id] else {
                add("新增", row.id)
                continue
            }
            if !included.contains(row.id), prior != row {
                add("新增", row.id)
                continue
            }
            if prior.time != row.time { add("时间", row.id) }
            if prior.place != row.place { add("地点", row.id) }
            if prior.event != row.event { add("事项", row.id) }
        }
        if a.filter(present.contains) != b.filter({ previous[$0] != nil }) { add("顺序") }
        return result
    }
    mutating func resolve(_ change: NoticeChange, _ next: NoticeBase, accept: Bool) {
        guard !confirmed, !sent else { return }
        if let id = change.row {
            if ["时间", "地点", "事项"].contains(change.key), !content.lines.contains(where: { $0.id == id }) {
                return
            }
            if change.key == "新增" || change.key == "删除" {
                ignored.removeAll { $0.hasSuffix(id.uuidString) }
            }
        }
        if base == nil { base = NoticeBase() }
        base?.update(change, from: next)
        if accept {
            content.update(change, from: next)
            ignored.removeAll { $0 == change.id }
        } else if !ignored.contains(change.id) {
            ignored.append(change.id)
        }
    }
    var frozen: Bool { confirmed || sent }
    var shareContacts: Bool {
        get { fields["允许导出联系信息"] == "是" }
        set { fields["允许导出联系信息"] = newValue ? "是" : "否" }
    }
    func printable() -> Draft {
        var d = Draft(
            kind: .call, title: content.title + " · V\(version)", date: content.date,
            meeting: fields["全组集合时间"] ?? "", address: fields["地址"] ?? "",
            contact: shareContacts ? fields["联系人"] ?? "" : "",
            phone: shareContacts ? fields["联系方式"] ?? "" : "")
        var published = content.lines.map(\.line)
        if let supplement = fields["补充安排"], !supplement.isEmpty { published.append(supplement) }
        d.schedule = published.joined(separator: "\n")
        d.notes = ["各岗位与个人到场时间", "交通", "停车", "注意事项"].compactMap { k in
            if let value = fields[k], !value.isEmpty { return k + "　" + value }
            return nil
        }.joined(separator: "\n")
        return d
    }
}
extension Book {
    func noticeBase(_ day: Draft) -> NoticeBase {
        // Resolve labels once per draft and only inside the owning project.
        let live = day.items.filter { $0.info.status != "取消" && $0.info.internalOnly != true }
        let requested = Set(live.compactMap(\.source))
        var labels: [UUID: String] = [:]
        for board in group(.shots, day.owner) where board.items.contains(where: { requested.contains($0.id) }) {
            let numbers = ShotLabels(board)
            for shot in board.items where requested.contains(shot.id) {
                labels[shot.id] = board.label + " · " + numbers[shot.id] + "  " + shot.text
            }
        }
        return NoticeBase(
            title: day.label + " · 通告", date: day.date,
            lines: live.map { row in
                let label = row.source.map { labels[$0] ?? row.info.snapshot } ?? ""
                let subject = [label, row.text].filter { !$0.isEmpty }.joined(separator: " · ")
                return NoticeLine(id: row.id, time: row.time, place: row.place, event: subject)
            })
    }
}
extension Draft {
    var restrictNoticeAI: Bool {
        state.privateSource == true || currentNotice?.privateSource == true
            || items.contains { $0.info.privateSource == true }
    }
    var currentNotice: Notice? { state.notices.first { $0.id == state.noticeID } ?? state.notices.last }
    var editableNotice: Notice {
        get {
            if let currentNotice { return currentNotice }
            return Notice(
                content: NoticeBase(title: label, date: date),
                fields: [
                    "全组集合时间": meeting, "地址": address, "联系人": contact, "联系方式": phone, "补充安排": schedule,
                    "注意事项": notes, "允许导出联系信息": "否",
                ])
        }
        set {
            // A private execution can leave the day again. Its earlier text
            // remains in this version, including any manually retained value.
            var value = newValue
            if state.privateSource == true || items.contains(where: { $0.info.privateSource == true }) {
                value.privateSource = true
            }
            if let i = state.notices.firstIndex(where: { $0.id == newValue.id }) {
                if state.notices[i].confirmed || state.notices[i].sent {
                    state.notices[i].sent = newValue.sent
                } else {
                    state.notices[i] = value
                }
            } else {
                state.notices.append(value)
            }
            state.noticeID = newValue.id
            if kind == .call {
                title = newValue.content.title
                date = newValue.content.date
            }
        }
    }
    mutating func fork(_ n: Notice) {
        var copy = n
        copy.id = UUID()
        copy.confirmed = false
        copy.sent = false
        copy.summary = ""
        if n.shareContacts { copy.shareContacts = false }
        copy.version = (state.notices.map(\.version).max() ?? 0) + 1
        editableNotice = copy
    }
    mutating func generate(_ base: NoticeBase) {
        var n = Notice(base: base, content: base)
        if let meeting = base.lines.first(where: { $0.event.contains("集合") }) {
            n.fields["全组集合时间"] = meeting.time
        }
        n.shareContacts = false
        if state.notices.isEmpty { editableNotice = n } else { fork(n) }
        state.secondary = true
    }
}
struct CallSheet: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State private var task: RequestPlan?
    @State private var diff = false
    @State private var confirm = false
    @State private var target: Draft?
    private var n: Notice { draft.editableNotice }
    private var latest: NoticeBase { studio.book.noticeBase(draft) }
    private var changes: [NoticeChange] { draft.kind == .plan ? n.changes(latest) : [] }
    var body: some View {
        Group {
            if draft.kind == .plan && draft.state.notices.isEmpty {
                ContentUnavailableView {
                    Label("从拍摄计划生成通告", systemImage: "doc.text")
                } description: {
                    Text("按执行顺序带入时段、地点和事项。取消项、内部事项与内部备注不进入通告。")
                } actions: {
                    Button("生成 V1") {
                        studio.checkpoint()
                        draft.generate(latest)
                    }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                WorkSplit(show: studio.showInspector) {
                    VStack(spacing: 0) {
                        controls
                        Divider()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                noticeField("通告标题", $draft.editableNotice.content.title)
                                noticeField("拍摄日期", $draft.editableNotice.content.date)
                                fields(["全组集合时间", "各岗位与个人到场时间", "地址"])
                                if !n.content.lines.isEmpty {
                                    Divider()
                                    Text("当日安排 · \(n.content.lines.count) 项").font(.headline)
                                    lines
                                }
                                Divider()
                                Text("联络与交通").font(.headline)
                                fields(["联系人", "联系方式"])
                                if n.frozen {
                                    Text(
                                        n.shareContacts
                                            ? "本版已授权导出联络信息。要隐藏，请另起草稿。" : "输出时隐藏联络信息。若需公开，请另起草稿并勾选授权。"
                                    )
                                    .font(.callout).foregroundStyle(.secondary)
                                } else {
                                    Toggle("允许导出联系人与联系方式", isOn: $draft.editableNotice.shareContacts)
                                }
                                fields(["交通", "停车", "补充安排", "注意事项"])
                                if !studio.showInspector {
                                    Divider()
                                    noticeField("版本说明（内部）", $draft.editableNotice.summary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                        }.textFieldStyle(.roundedBorder)
                    }
                } inspector: {
                    versions
                }
            }
        }.onAppear { if draft.kind == .call && draft.currentNotice == nil { draft.editableNotice = n } }
            .sheet(item: $task) { p in
                Review(plan: p) { rows in
                    try p.validate(studio.book)
                    guard !n.frozen else { throw Problem("请先另起通告草稿。") }
                    studio.checkpoint()
                    draft.editableNotice.summary += "\n" + rows.map(\.text).joined(separator: "\n")
                }
            }
            .sheet(isPresented: $diff) { comparison }
            .confirmationDialog(
                "确认 V\(n.version) 后将冻结此版内容，后续修改需另起版本。", isPresented: $confirm, titleVisibility: .visible
            ) {
                Button("确认版本") {
                    var value = n
                    value.shareContacts = n.shareContacts
                    value.confirmed = true
                    draft.editableNotice = value
                    studio.history = []
                    studio.future = []
                }
            }
            .confirmationDialog(
                "将此通告复制并关联到「\(target?.label ?? "")」？保留原独立通告。",
                isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                titleVisibility: .visible, presenting: target
            ) { day in
                Button("关联为新草稿") {
                    studio.checkpoint()
                    let b = studio.binding(day)
                    var copy = n
                    copy.base = NoticeBase()
                    if draft.restrictNoticeAI { copy.privateSource = true }
                    b.wrappedValue.fork(copy)
                    b.wrappedValue.state.secondary = true
                    studio.book.open(b.wrappedValue)
                }
            }
    }
    private var versions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("通告版本").font(.headline)
                ForEach(draft.state.notices.reversed()) { value in
                    Button {
                        draft.state.noticeID = value.id
                    } label: {
                        HStack {
                            Image(systemName: value.frozen ? "lock.fill" : "square.and.pencil")
                            Text("V\(value.version) · " + status(value)).fontWeight(.medium)
                            Spacer()
                            if value.id == n.id { Image(systemName: "checkmark") }
                        }.padding(8).contentShape(Rectangle())
                            .background(
                                value.id == n.id ? Color.accentColor.opacity(0.13) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                }
                Text(n.frozen ? "此版已冻结。另起草稿后可采用最新计划。" : "确认后保留当前日期、场镜号、执行顺序与文字。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !n.frozen {
                    TextField("版本说明 · 仅内部", text: $draft.editableNotice.summary, axis: .vertical)
                        .lineLimit(2...6).textFieldStyle(.roundedBorder)
                } else if !n.summary.isEmpty {
                    Text(n.summary).font(.callout)
                }
                if draft.kind == .plan {
                    Divider()
                    Text("计划差异").font(.headline)
                    if changes.isEmpty {
                        Label("已核对当前计划", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    } else {
                        Button("核对 \(changes.count) 处更新") { diff = true }.buttonStyle(.link)
                        ForEach(Array(changes.prefix(6))) { update in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(update.key + (update.conflict ? " · 人工冲突" : ""))
                                    .foregroundStyle(update.conflict ? Color.orange : Color.secondary)
                                let value =
                                    update.key == "顺序"
                                    ? "执行顺序已调整" : (update.incoming.isEmpty ? update.old : update.incoming)
                                Text(value).lineLimit(2).help(value)
                            }.font(.callout)
                        }
                    }
                    if !n.ignored.isEmpty {
                        Text("已保留 \(n.ignored.count) 处人工值").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }
    private func status(_ n: Notice) -> String { n.sent ? "已标记发送" : (n.confirmed ? "已确认" : "草稿") }
    private func fields(_ keys: [String]) -> some View {
        ForEach(keys, id: \.self) { key in
            noticeField(key, $draft.editableNotice.fields.field(key))
        }
    }
    private func noticeField(_ title: String, _ binding: Binding<String>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 128, alignment: .leading)
            if n.frozen {
                Text(binding.wrappedValue.isEmpty ? "—" : binding.wrappedValue).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(title, text: binding, axis: .vertical).lineLimit(title == "补充安排" ? 3...16 : 1...10)
            }
        }
    }
    private var lines: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("时段").frame(width: 100, alignment: .leading)
                Text("拍摄地").frame(width: 100, alignment: .leading)
                Text("事项")
            }.foregroundStyle(.secondary).font(.caption)
            ForEach($draft.editableNotice.content.lines) { $row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if n.frozen {
                        Text(row.time.isEmpty ? "—" : row.time).frame(width: 100, alignment: .leading)
                        Text(row.place.isEmpty ? "—" : row.place).frame(width: 100, alignment: .leading)
                        Text(row.event).textSelection(.enabled)
                    } else {
                        TextField("时段", text: $row.time, axis: .vertical).frame(width: 100)
                        TextField("地点", text: $row.place, axis: .vertical).frame(width: 100)
                        TextField("事项", text: $row.event, axis: .vertical)
                    }
                }.monospacedDigit().lineLimit(nil)
            }
        }
    }
    private var controls: some View {
        HStack(spacing: 10) {
            Menu("V\(n.version) " + status(n)) {
                ForEach(draft.state.notices) { v in
                    Button("V\(v.version) " + v.summary + " · " + status(v)) { draft.state.noticeID = v.id }
                }
                Divider()
                Button("从此版另起草稿") { fork() }
                Button(n.sent ? "取消已发标记" : "手工标记已发") { draft.editableNotice.sent.toggle() }.disabled(
                    !n.confirmed)
            }.fixedSize()
            if draft.kind == .plan {
                Button("核对 \(changes.count) 处更新") { diff = true }.buttonStyle(.link)
            } else {
                Menu("关联已有计划") {
                    ForEach(studio.book.days(draft.owner)) { d in
                        Button(studio.book.dayDisplay(d)) { target = d }
                    }
                }.fixedSize()
            }
            Spacer(minLength: 0)
            if !n.frozen {
                Button("AI 检查", systemImage: "sparkles") {
                    guard !draft.restrictNoticeAI else {
                        studio.error = "此通告含跨项目来源，仅可本地核对。"
                        return
                    }
                    var p = RequestPlan(
                        .check,
                        [
                            n.content.date, n.fields["全组集合时间"] ?? "",
                            n.content.lines.map { $0.time + " " + $0.event }.joined(separator: "\n"),
                        ].joined(separator: "\n"))
                    p.attach(draft, studio.book)
                    task = p
                }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    .disabled(draft.restrictNoticeAI)
                    .help(draft.restrictNoticeAI ? "含跨项目来源，仅可本地核对" : "AI 检查")
                Button("确认版本") { confirm = true }.buttonStyle(.borderedProminent)
            } else {
                Button("另起草稿") { fork() }
            }
        }.padding(.horizontal, 12).frame(height: 42)
    }
    private func fork() {
        studio.checkpoint()
        draft.fork(n)
    }
    var comparison: some View {
        NoticeComparison(draft: $draft, original: n, latest: latest, candidate: n)
    }
}

struct NoticeComparison: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var studio: Studio
    @Binding var draft: Draft
    let original: Notice
    let latest: NoticeBase
    @State var candidate: Notice
    @State private var error = ""
    private var changes: [NoticeChange] { candidate.changes(latest) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeading(title: "核对计划 · V\(candidate.version)")
            Text("待处理 \(changes.count) 处 · 保留人工值 \(candidate.ignored.count) 处").foregroundStyle(.secondary)
            if candidate.frozen {
                Button("从 V\(candidate.version) 新建草稿再处理") {
                    var d = draft
                    d.fork(candidate)
                    candidate = d.editableNotice
                }
            }
            if changes.isEmpty {
                ContentUnavailableView("已核对完毕", systemImage: "checkmark.circle")
            } else {
                List(changes) { c in
                    VStack(alignment: .leading, spacing: 6) {
                        let label =
                            latest.lines.first { $0.id == c.row }?.event ?? original.content.lines.first {
                                $0.id == c.row
                            }?.event ?? ""
                        let returning = c.key == "新增" && !c.old.isEmpty && c.local.isEmpty
                        Text(c.key + (returning ? " · 上次未采用" : (c.conflict ? " · 人工修改冲突" : "")) + "　" + label)
                            .font(.headline)
                            .foregroundStyle(c.conflict ? Color.orange : Color.primary)
                        if c.key == "顺序" {
                            Text("原稿　" + candidate.content.lines.map(\.event).joined(separator: " → "))
                            Text("计划　" + latest.lines.map(\.event).joined(separator: " → "))
                        } else {
                            if c.key != "新增" {
                                Text("原始　" + (c.old.isEmpty ? "未填" : c.old)).foregroundStyle(.secondary)
                            }
                            if c.key != "新增" || !c.local.isEmpty {
                                Text("人工　" + (c.local.isEmpty ? "未填" : c.local))
                            }
                            if c.key != "删除" { Text("计划　" + (c.incoming.isEmpty ? "未填" : c.incoming)) }
                        }
                        HStack {
                            Button("接受计划") { candidate.resolve(c, latest, accept: true) }
                            Button("保留人工值") { candidate.resolve(c, latest, accept: false) }
                        }.disabled(candidate.frozen).buttonStyle(.bordered)
                    }.padding(.vertical, 6)
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用已核对项") {
                    guard draft.editableNotice == original, studio.book.noticeBase(draft) == latest else {
                        error = "底稿或计划有变化，请取消后重新核对。"
                        return
                    }
                    if candidate != original {
                        studio.checkpoint()
                        draft.editableNotice = candidate
                    }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 604, height: 462)
    }
}
