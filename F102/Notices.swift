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
            let order = next.lines.map(\.id)
            lines.sort { (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max) }
        case "删除": lines.removeAll { $0.id == change.row }
        case "新增":
            guard let n = next.lines.firstIndex(where: { $0.id == change.row }),
                !lines.contains(where: { $0.id == change.row })
            else { return }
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
            } else if let line = next.lines.first(where: { $0.id == change.row }) {
                lines.append(line)
            }
        }
    }
}
extension Notice {
    static let labels = ["全组集合时间", "各岗位与个人到场时间", "地址", "联系人", "联系方式", "交通", "停车", "补充安排", "注意事项"]
    func changes(_ next: NoticeBase) -> [NoticeChange] {
        let old = base ?? NoticeBase()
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
        for id in a where !b.contains(id) { add("删除", id) }
        for id in b {
            if !a.contains(id) { add("新增", id) } else { for key in ["时间", "地点", "事项"] { add(key, id) } }
        }
        if a.filter({ b.contains($0) }) != b.filter({ a.contains($0) }) { add("顺序") }
        return result
    }
    mutating func resolve(_ change: NoticeChange, _ next: NoticeBase, accept: Bool) {
        guard !confirmed else { return }
        if base == nil { base = NoticeBase() }
        base?.update(change, from: next)
        if accept {
            content.update(change, from: next)
            ignored.removeAll { $0 == change.id }
        } else if !ignored.contains(change.id) {
            ignored.append(change.id)
        }
    }
    func printable() -> Draft {
        var d = Draft(
            kind: .call, title: content.title + " · V\(version)", date: content.date,
            meeting: fields["全组集合时间"] ?? "", address: fields["地址"] ?? "", contact: fields["联系人"] ?? "",
            phone: fields["联系方式"] ?? "")
        d.schedule = (content.lines.map(\.line) + [fields["补充安排"] ?? ""]).joined(separator: "\n")
        d.notes = ["各岗位与个人到场时间", "交通", "停车", "注意事项"].compactMap { k in
            if let value = fields[k], !value.isEmpty { return k + "　" + value }
            return nil
        }.joined(separator: "\n")
        return d
    }
}
extension Book {
    func noticeBase(_ day: Draft) -> NoticeBase {
        NoticeBase(
            title: day.label + " · 通告", date: day.date,
            lines: day.items.filter { $0.info.status != "取消" }.map {
                NoticeLine(id: $0.id, time: $0.time, place: $0.place, event: event($0))
            })
    }
    func issues(_ day: Draft) -> [(UUID, String)] {
        var result: [(UUID, String)] = []
        let rows = day.items.filter { $0.info.status != "取消" }
        for (i, row) in rows.enumerated() {
            if row.place.isEmpty { result.append((row.id, "地点待填")) }
            if row.text.isEmpty && row.source == nil { result.append((row.id, "事项待填")) }
            guard let a = row.interval else {
                result.append((row.id, "时段待确认"))
                continue
            }
            guard !row.info.accepted else { continue }
            for prev in rows.prefix(i) where !prev.info.accepted {
                guard let b = prev.interval, a.overlaps(b) else { continue }
                let people = Set(row.info.personnel + row.info.photographers)
                let samePeople = !people.isDisjoint(with: prev.info.personnel + prev.info.photographers)
                let cameras = Set(Vocabulary.tags(row.info.camera))
                let sameCamera = !cameras.isDisjoint(with: Vocabulary.tags(prev.info.camera))
                if samePeople || sameCamera || cameras.isEmpty || prev.info.camera.isEmpty {
                    result.append(
                        (row.id, (samePeople ? "人员 " : "") + (sameCamera ? "机号 " : "") + "时段重叠 · " + prev.time))
                }
            }
        }
        return result
    }
}
extension Item {
    var interval: Range<Int>? {
        let parts = time.replacingOccurrences(of: " ", with: "").components(
            separatedBy: CharacterSet(charactersIn: "–—-至~"))
        guard (1...2).contains(parts.count) else { return nil }
        let minutes = parts.compactMap { p -> Int? in
            guard let m = p.wholeMatch(of: /([01]?\d|2[0-3]):([0-5]\d)/), let h = Int(m.1), let n = Int(m.2)
            else { return nil }
            return h * 60 + n
        }
        guard minutes.count == parts.count, let start = minutes.first else { return nil }
        let end = minutes.count == 1 ? start + 1 : minutes[1]
        return end > start ? start..<end : nil
    }
}
extension Draft {
    var currentNotice: Notice? { state.notices.first { $0.id == state.noticeID } ?? state.notices.last }
    var editableNotice: Notice {
        get {
            if let currentNotice { return currentNotice }
            return Notice(
                content: NoticeBase(title: label, date: date),
                fields: [
                    "全组集合时间": meeting, "地址": address, "联系人": contact, "联系方式": phone, "补充安排": schedule,
                    "注意事项": notes,
                ])
        }
        set {
            if let i = state.notices.firstIndex(where: { $0.id == newValue.id }) {
                if state.notices[i].confirmed {
                    state.notices[i].sent = newValue.sent
                } else {
                    state.notices[i] = newValue
                }
            } else {
                state.notices.append(newValue)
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
        copy.version = (state.notices.map(\.version).max() ?? 0) + 1
        editableNotice = copy
    }
    mutating func generate(_ base: NoticeBase) {
        var n = Notice(base: base, content: base)
        if let meeting = base.lines.first(where: { $0.event.contains("集合") }) {
            n.fields["全组集合时间"] = meeting.time
        }
        if state.notices.isEmpty { editableNotice = n } else { fork(n) }
        state.secondary = true
    }
}
struct CallSheet: View {
    @EnvironmentObject var studio: Studio
    @Binding var draft: Draft
    @State var task: RequestPlan?
    @State var diff = false
    @State var confirm = false
    @State var target: Draft?
    var n: Notice { draft.editableNotice }
    var latest: NoticeBase { studio.book.noticeBase(draft) }
    var changes: [NoticeChange] { draft.kind == .plan ? n.changes(latest) : [] }
    var body: some View {
        VStack {
            if draft.kind == .plan && draft.state.notices.isEmpty {
                ContentUnavailableView {
                    Label("从拍摄计划生成通告", systemImage: "doc.text")
                } description: {
                    Text("按执行顺序带入时段、地点和事项，保留内部备注。")
                } actions: {
                    Button("生成 V1") {
                        studio.checkpoint()
                        draft.generate(latest)
                    }
                }
            } else {
                controls
                Form {
                    Section(n.confirmed ? "已确认 · 修改请另起版本" : "通告草稿") {
                        TextField("标题", text: $draft.editableNotice.content.title)
                        TextField("日期", text: $draft.editableNotice.content.date)
                        TextField("版本说明（内部）", text: $draft.editableNotice.summary)
                        ForEach(Notice.labels, id: \.self) { key in
                            TextField(key, text: $draft.editableNotice.fields.field(key), axis: .vertical)
                                .lineLimit(key == "补充安排" ? 3...16 : 1...8)
                        }
                    }
                    if !n.content.lines.isEmpty {
                        Section("当日安排") {
                            ForEach($draft.editableNotice.content.lines) { $row in
                                HStack {
                                    TextField("时段", text: $row.time).frame(width: 108)
                                    TextField("地点", text: $row.place).frame(width: 104)
                                    TextField("事项", text: $row.event, axis: .vertical)
                                }
                            }
                        }
                    }
                }.formStyle(.grouped).disabled(n.confirmed)
            }
        }.onAppear { if draft.kind == .call && draft.currentNotice == nil { draft.editableNotice = n } }
            .sheet(item: $task) { p in
                Review(plan: p) { rows in
                    try p.validate(studio.book)
                    studio.checkpoint()
                    draft.editableNotice.summary += "\n" + rows.map(\.text).joined(separator: "\n")
                }
            }
            .sheet(isPresented: $diff) { comparison }
            .confirmationDialog(
                "确认 V\(n.version) 后将冻结此版内容，后续修改需另起版本。", isPresented: $confirm, titleVisibility: .visible
            ) {
                Button("确认版本") {
                    draft.editableNotice.confirmed = true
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
                    b.wrappedValue.fork(copy)
                    b.wrappedValue.state.secondary = true
                    studio.book.open(b.wrappedValue)
                }
            }
    }
    var controls: some View {
        HStack {
            Menu("V\(n.version)" + (n.confirmed ? " 已确认" : " 草稿")) {
                ForEach(draft.state.notices) { v in
                    Button("V\(v.version) " + v.summary + (v.confirmed ? " 已确认" : "")) {
                        draft.state.noticeID = v.id
                    }
                }
                Divider()
                Button("从此版另起草稿") {
                    studio.checkpoint()
                    draft.fork(n)
                }
                Button(n.sent ? "取消已发标记" : "手工标记已发") { draft.editableNotice.sent.toggle() }.disabled(
                    !n.confirmed)
            }.fixedSize()
            if draft.kind == .plan {
                Button("有 \(changes.count) 处更新") { diff = true }
            } else {
                Menu("关联已有计划") {
                    ForEach(studio.book.group(.plan, draft.owner)) { d in Button(d.label) { target = d } }
                }.fixedSize()
            }
            if !n.confirmed { Button("确认版本") { confirm = true } }
            if n.sent { Text("已标记发送") }
            Spacer()
            if !n.confirmed {
                Button("AI 检查") {
                    var p = RequestPlan(
                        .check,
                        [
                            n.content.date, n.fields["全组集合时间"] ?? "",
                            n.content.lines.map { $0.time + " " + $0.event }.joined(separator: "\n"),
                        ].joined(separator: "\n"))
                    p.attach(draft, studio.book)
                    task = p
                }
            }
            Button("预览") { studio.preview(Paper(n.printable(), studio, .call)) }
            Button("打印") { Paper(n.printable(), studio, .call).output(printing: true) }
        }
    }
    var comparison: some View {
        VStack(alignment: .leading) {
            Text("计划更新 · 待处理 \(changes.count) · 已保留人工值 \(n.ignored.count)").font(.headline)
            if n.confirmed {
                Button("从 V\(n.version) 新建草稿再处理") {
                    studio.checkpoint()
                    draft.fork(n)
                }
            }
            List(changes) { c in
                VStack(alignment: .leading) {
                    Text(
                        c.key + (c.conflict ? " · 人工修改冲突" : "") + "　"
                            + (latest.lines.first { $0.id == c.row }?.event ?? "")
                    ).font(.headline)
                    if c.key == "顺序" {
                        Text("原稿　" + n.content.lines.map(\.event).joined(separator: " → "))
                        Text("计划　" + latest.lines.map(\.event).joined(separator: " → "))
                    } else {
                        Text("原始　" + c.old)
                        Text("人工　" + c.local)
                        Text("计划　" + c.incoming)
                    }
                    HStack {
                        Button("接受计划") { resolve(c, true) }
                        Button("保留人工值") { resolve(c, false) }
                    }.disabled(n.confirmed)
                }
            }
            Button("完成") { diff = false }
        }.padding().frame(width: 580, height: 440)
    }
    func resolve(_ c: NoticeChange, _ yes: Bool) {
        studio.checkpoint()
        draft.editableNotice.resolve(c, latest, accept: yes)
    }
}
