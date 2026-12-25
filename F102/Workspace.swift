import Foundation

struct Resource: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String, name: String
}
struct Look: Identifiable, Codable, Equatable {
    var id = UUID()
    var image: String, purpose = "整体风格", caption = "", group = ""
    static let types = ["整体风格", "人物", "场景", "服装", "道具", "光影", "构图", "色彩"]
}
struct Project: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String, archived = false
    var fields: [String: String] = [:]
    var resources: [Resource] = []
    var references: [UUID] = []
    static let headings = [
        "影片名称", "类型", "画幅", "目标时长", "目标受众", "主题", "主要人物", "叙事方式", "叙事风格", "视觉风格", "团队与分工", "地点", "相机器材", "可用焦段",
        "制作条件和限制",
    ]
}
struct SequenceScene: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = "", number = "", place = "", interior = "", period = "", info = ""
    var location: UUID?
    var people: [UUID] = [], references: [UUID] = []
    var collapsed = false
}
struct Origin: Codable, Equatable {
    var draft: UUID, blocks: [UUID], quote: String
}
struct Details: Codable, Equatable {
    var origin: Origin?
    var scene: UUID?, setup: UUID?, location: UUID?
    var heading = "", number = "", referenceMode = "继承", snapshot = "", status = "待拍"
    var personnel: [UUID] = [], photographers: [UUID] = [], references: [UUID] = []
    var camera = "", locked = false, accepted = false
    var fields: [String: String] = [:], credits: [String: String] = [:]
}
struct Element: Codable, Identifiable, Equatable {
    var id = UUID(), kind = "", label = "", color = "墨蓝"
    var x = 0.0, y = 0.0, w = 84.0, h = 60.0, rotation = 0.0, spread = 55.0, reach = 145.0
    var dashed = false, locked = false, group = "", image = ""
    var reference: UUID?
    var points: [CGPoint] = []
}
struct CanvasData: Codable, Equatable {
    var elements: [Element] = []
    var zoom = 1.0, pan = CGPoint.zero, snap = false, grid = true
}
struct Setup: Identifiable, Codable, Equatable {
    var id = UUID(), name = ""
    var drawing = CanvasData(), history: [CanvasData] = []
}
struct NoticeLine: Identifiable, Codable, Equatable {
    var id: UUID
    var time: String, place: String, event: String
    var line: String { [time, place, event].filter { !$0.isEmpty }.joined(separator: "　") }
}
struct NoticeBase: Codable, Equatable {
    var title = "", date = "", lines: [NoticeLine] = []
}
struct Notice: Codable, Identifiable, Equatable {
    var id = UUID(), version = 1, confirmed = false, sent = false, summary = ""
    var base: NoticeBase?, content = NoticeBase()
    var fields: [String: String] = [:], ignored: [String] = []
}
struct SheetLayout: Codable, Equatable {
    var name = "精简"
    var columns = ["镜号", "画面", "描述", "景别", "运镜", "备注"]
    var widths: [String: Double] = [:]
}
struct DraftState: Codable, Equatable {
    var emoji = "", tint = "", pinned = false, secondary = false
    var focus: UUID?, owner: UUID?
    var scenes: [SequenceScene] = [], setups: [Setup] = []
    var references: [Look] = []
    var mood = CanvasData(), style = ""
    var notices: [Notice] = [], noticeID: UUID?
    var layout = SheetLayout()
}
struct Preferences: Codable {
    var scope = "*", last: [String: UUID] = [:]
    var projects: [Project] = []
    var legacy: [String] = []
    var layouts: [SheetLayout] = []
    var recent: [String: [String]] = [:], custom: [String: [String]] = [:], hidden: [String: [String]] = [:]
    var presets: [String: [String: String]] = [:]
}
extension Draft {
    var state: DraftState {
        get { extra ?? DraftState() }
        set { extra = newValue }
    }
    var owner: UUID? { state.owner }
}
extension Item {
    var info: Details {
        get { detail ?? Details() }
        set { detail = newValue }
    }
}
extension Book {
    var prefs: Preferences {
        get { preferences ?? Preferences() }
        set { preferences = newValue }
    }
}

// Keep opaque legacy keys attached to their stable IDs, including on later saves.
struct Archive {
    typealias Object = [String: Any]
    var unknown: [String: Object] = [:]
    mutating func capture(_ data: Data, known: Book) throws {
        let src = try JSONSerialization.jsonObject(with: data) as? Object
        let dst = try JSONSerialization.jsonObject(with: JSONEncoder().encode(known)) as? Object
        func walk(_ src: Object, _ dst: Object) {
            let extra = src.filter { dst[$0.key] == nil && !($0.value is NSNull) }
            if !extra.isEmpty { unknown[src["id"] as? String ?? "root"] = extra }
            for key in ["drafts", "items"] {
                for (a, b) in zip(src[key] as? [Object] ?? [], dst[key] as? [Object] ?? []) { walk(a, b) }
            }
        }
        if let src, let dst { walk(src, dst) }
    }
    func encode(_ book: Book) throws -> Data {
        var copy = book
        copy.version = 1
        let raw = try JSONEncoder().encode(copy)
        guard !unknown.isEmpty, let object = try JSONSerialization.jsonObject(with: raw) as? Object else {
            return raw
        }
        func overlay(_ o: Object) -> Object {
            var result = o.merging(unknown[o["id"] as? String ?? "root"] ?? [:]) { a, _ in a }
            for key in ["drafts", "items"] {
                if let rows = o[key] as? [Object] { result[key] = rows.map(overlay) }
            }
            return result
        }
        return try JSONSerialization.data(withJSONObject: overlay(object))
    }
    struct UpgradeRequired: Error {}
    mutating func read(_ url: URL, allowUpgrade: Bool = true, beforeSwitch: () throws -> Void = {}) throws
        -> Book
    {
        let fm = FileManager.default
        let bytes = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        struct Header: Decodable { var version: Int? }
        let version = try decoder.decode(Header.self, from: bytes).version ?? 0
        guard (0...1).contains(version) else { throw Problem("资料来自更新版本，请使用相应版本打开。") }
        let old = try decoder.decode(Book.self, from: bytes)
        let identifiers = old.drafts.map(\.id) + old.drafts.flatMap { $0.items.map(\.id) }
        guard Set(identifiers).count == identifiers.count else { throw Problem("存在重复标识，无法安全区分引用。") }
        unknown.removeAll()
        try capture(bytes, known: old)
        if version == 1 { return old }
        guard allowUpgrade else { throw UpgradeRequired() }
        let root = url.deletingLastPathComponent()
        let backup = root.appendingPathComponent(
            "Backups/\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString)")
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        for name in ["drafts.json", "Images"] {
            let src = root.appendingPathComponent(name)
            let dest = backup.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                try fm.copyItem(at: src, to: dest)
                guard fm.contentsEqual(atPath: src.path, andPath: dest.path) else {
                    throw Problem("备份核验失败，已中止升级。")
                }
            }
        }
        var new = old
        new.version = 1
        for i in old.drafts.indices {
            let d = old.drafts[i]
            if !d.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let project =
                    new.prefs.projects.first { $0.name.utf8.elementsEqual(d.project.utf8) }
                    ?? Project(name: d.project)
                if !new.prefs.projects.contains(project) { new.prefs.projects.append(project) }
                new.drafts[i].state.owner = project.id
            }
            for image in d.items.flatMap(\.diagrams) where !image.isEmpty && !new.prefs.legacy.contains(image) {
                new.prefs.legacy.append(image)
            }
        }
        let file = root.appendingPathComponent(".upgrade-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: file) }
        try encode(new).write(to: file, options: .withoutOverwriting)
        let verified = try decoder.decode(Book.self, from: Data(contentsOf: file))
        guard verified.drafts == new.drafts, verified.drafts.flatMap(\.items) == old.drafts.flatMap(\.items),
            verified.selected == old.selected, verified.tab == old.tab
        else { throw Problem("升级核对失败") }
        try beforeSwitch()
        guard try Data(contentsOf: url) == bytes else { throw Problem("原资料发生变化，请关闭另一个窗口后重试") }
        try Data(contentsOf: file).write(to: url, options: .atomic)
        return verified
    }
}

extension Book {
    var scopeID: UUID? { UUID(uuidString: prefs.scope) }
    func project(_ id: UUID?) -> Project? { prefs.projects.first { $0.id == id } }
    func name(_ id: UUID?) -> String { project(id)?.name ?? "未归组" }
    var scopeName: String { prefs.scope == "*" ? "全部项目" : name(scopeID) }
    var memoryKey: String { prefs.scope + tab.rawValue }
    var visible: [Draft] {
        drafts.filter {
            $0.kind.tab == tab
                && (prefs.scope == "*" ? project($0.owner)?.archived != true : $0.owner == scopeID)
        }
        .sorted { $0.state.pinned && !$1.state.pinned }
    }
    func group(_ kind: Kind, _ owner: UUID?) -> [Draft] {
        drafts.filter { $0.kind == kind && $0.owner == owner }
    }
    mutating func navigate(_ to: SectionID, scope: String? = nil) {
        if let selected { prefs.last[memoryKey] = selected }
        if let scope { prefs.scope = scope }
        tab = to
        let options = visible
        selected = options.first { $0.id == prefs.last[memoryKey] }?.id ?? options.first?.id
    }
    mutating func create(_ kind: Kind, owner: UUID?, title: String = "", items: [Item] = []) {
        var d = Draft(kind: kind, title: title, project: project(owner)?.name ?? "", items: items)
        d.state.owner = owner
        if kind == .plan && d.title.isEmpty {
            d.title = String(format: "DAY %02d", group(.plan, owner).count + 1)
        }
        add(d)
    }
    func uses(_ id: UUID) -> [(Draft, Item)] {
        drafts.filter { $0.kind == .plan }.flatMap { d in d.items.filter { $0.source == id }.map { (d, $0) } }
    }
    func impact(_ d: Draft) -> String {
        let ids = Set(d.items.map(\.id))
        let dependent = drafts.flatMap(\.items).compactMap(\.source).filter { ids.contains($0) }
        let derived = shots.filter { $0.info.origin?.draft == d.id }
        return
            "\(d.items.count) 项、\(d.state.notices.count) 版通告、\(d.state.references.count) 张参考。关联 \(dependent.count) 条排拍、\(derived.count) 个衍生镜头。排拍转为自由事项，衍生镜头保留原文快照。"
    }
    mutating func delete(_ d: Draft) {
        if d.kind == .shots { removeShots(Set(d.items.map(\.id))) }
        if d.kind == .text {
            for ref in d.state.references { removeLook(ref) }
        }
        drafts.removeAll { $0.id == d.id }
        if selected == d.id { selected = visible.first?.id }
    }
    mutating func updateProject(_ p: Project, dissolve: Bool = false) {
        prefs.projects.removeAll { $0.id == p.id }
        if !dissolve { prefs.projects.append(p) }
        for i in drafts.indices where drafts[i].owner == p.id {
            if dissolve { drafts[i].state.owner = nil }
            drafts[i].project = dissolve ? "" : p.name
        }
        navigate(tab, scope: dissolve || p.archived ? "*" : p.id.uuidString)
    }
    func referenceSummary(_ d: Draft) -> [String] {
        let ids = Set(d.items.map(\.id))
        var result: [String] = []
        for other in drafts where other.id != d.id {
            let rows = other.items.filter { row in
                row.source.map(ids.contains) == true || row.info.origin?.draft == d.id
            }
            let upstream = d.items.filter { row in
                row.info.origin?.draft == other.id || other.items.contains { $0.id == row.source }
            }
            if !rows.isEmpty { result.append(other.label + " · 引用了本稿 \(rows.count) 次") }
            if !upstream.isEmpty { result.append(other.label + " · 本稿引用 \(upstream.count) 次") }
        }
        if !d.state.references.isEmpty || !d.state.mood.elements.isEmpty {
            result.append("本稿视觉参考 \(d.state.references.count) 张，画板 \(d.state.mood.elements.count) 项")
        }
        if !d.state.notices.isEmpty || !d.state.setups.isEmpty {
            result.append("通告 \(d.state.notices.count) 版，布置 \(d.state.setups.count) 个")
        }
        return result
    }
    mutating func relocate(_ source: Draft, to owner: UUID?, copy: Bool) {
        guard copy || source.owner != owner else { return }
        var d = source
        if !copy { delete(source) }
        // Keep the draft's own artwork. Remove links to other drafts' resources.
        var lookIDs: [UUID: UUID] = [:]
        for i in d.state.references.indices {
            let old = d.state.references[i].id
            let new = copy ? UUID() : old
            d.state.references[i].id = new
            lookIDs[old] = new
        }
        for i in d.state.mood.elements.indices {
            let link = d.state.mood.elements[i].reference
            d.state.mood.elements[i].reference = link.flatMap { lookIDs[$0] }
            if copy { d.state.mood.elements[i].id = UUID() }
        }
        if copy {
            d.id = UUID()
            d.title = source.label + " 副本"
            d.remapPlanIDs()
        }
        d.project = project(owner)?.name ?? ""
        d.state.owner = owner
        d.state.focus = nil
        for i in d.state.scenes.indices {
            d.state.scenes[i].references = []
            d.state.scenes[i].people = []
            d.state.scenes[i].location = nil
        }
        for i in d.items.indices {
            var item = d.items[i]
            if item.source != nil {
                item.text = event(item)
                item.source = nil
            }
            item.info.references = []
            item.info.personnel = []
            item.info.photographers = []
            item.info.location = nil
            item.info.origin = nil
            d.items[i] = item
        }
        navigate(d.kind.tab, scope: owner?.uuidString ?? "-")
        add(d)
    }
}

extension Draft {
    // A copy owns new IDs. Use the same mapping in the working plan and every frozen snapshot.
    mutating func remapPlanIDs() {
        var map: [UUID: UUID] = [:]
        func mapped(_ id: UUID) -> UUID {
            if let existing = map[id] { return existing }
            let value = UUID()
            map[id] = value
            return value
        }
        func remap(_ base: NoticeBase) -> NoticeBase {
            var copy = base
            for i in copy.lines.indices { copy.lines[i].id = mapped(base.lines[i].id) }
            return copy
        }
        for i in state.scenes.indices { state.scenes[i].id = mapped(state.scenes[i].id) }
        for i in state.setups.indices { state.setups[i].id = mapped(state.setups[i].id) }
        for i in items.indices {
            items[i].id = mapped(items[i].id)
            if let s = items[i].info.scene { items[i].info.scene = mapped(s) }
            if let s = items[i].info.setup { items[i].info.setup = mapped(s) }
        }
        state.notices = state.notices.map { previous in
            var n = previous
            n.id = mapped(n.id)
            n.base = previous.base.map(remap)
            n.content = remap(previous.content)
            n.ignored = previous.ignored.map { key in
                guard let id = UUID(uuidString: String(key.suffix(36))) else { return key }
                return String(key.dropLast(36)) + mapped(id).uuidString
            }
            return n
        }
        state.noticeID = state.noticeID.map(mapped)
    }
}
