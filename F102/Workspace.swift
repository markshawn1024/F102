import Foundation

struct Resource: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String, name: String
    var address: String?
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
    var setID: UUID?, breakdown: [String: String]?, omitted: Bool?, equipment: [UUID]?
}
struct Origin: Codable, Equatable {
    var draft: UUID, blocks: [UUID], quote: String

    // Older libraries require a non-optional draft ID. An archived quote has
    // no block targets and must never follow the old draft into another project.
    var archived: Origin {
        Origin(draft: UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)), blocks: [], quote: quote)
    }
}
struct Details: Codable, Equatable {
    var origin: Origin?
    var scene: UUID?, setup: UUID?, location: UUID?
    var heading = "", number = "", referenceMode = "继承", snapshot = "", status = "待拍"
    var personnel: [UUID] = [], photographers: [UUID] = [], references: [UUID] = []
    var camera = "", locked = false, accepted = false
    var fields: [String: String] = [:], credits: [String: String] = [:]
    var stripID: UUID?, minutes: Int?, internalOnly: Bool?, calculated: Bool?
    var overlapKeys: [String]?, omitted: Bool?, frozenNumber: String?
    // Keep an imported execution readable offline without reusing it in AI prompts.
    var privateSource: Bool?
    var releasedNumber: String?
    var detachedShot: Bool?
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
    var privateSource: Bool?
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
    var numberLocked: Bool?, startTime: String?, unit: String?, strips: [Strip]?
    var issuedNumbers: [String]?, boardFilter: String?
    var privateSource: Bool?
}
struct Preferences: Codable, Equatable {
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

    // Never dereference another project's shot. A snapshot already stored on
    // this execution remains available to the user even if the source is gone.
    fileprivate mutating func detachUnavailableSource() {
        text = [info.snapshot, text].filter { !$0.isEmpty }.joined(separator: " · ")
        if text.isEmpty { text = "原镜头已断开" }
        source = nil
        info.detachedShot = true
        info.privateSource = true
    }
}
extension Book {
    // Legacy single-row strips reuse their execution's ID. Check strip IDs
    // against other strips only. Consecutive rows may share one strip.
    fileprivate func validateStripIDs() throws {
        var seen = Set<UUID>()
        func check(_ rows: [Item], _ metadata: [Strip]) throws {
            var segments = Set<UUID>()
            var previous: UUID?
            for row in rows where row.stripID != previous {
                guard segments.insert(row.stripID).inserted else {
                    throw Problem("同一拍摄条的明细不连续，已停止写入。请核对原资料或从备份恢复。")
                }
                previous = row.stripID
            }
            let ids = Set(metadata.map(\.id))
            let current = segments.union(ids)
            guard ids.count == metadata.count, seen.isDisjoint(with: current) else {
                throw Problem("排期内拍摄条标识重复，已停止写入。请核对原资料或从备份恢复。")
            }
            seen.formUnion(current)
        }
        for day in drafts where day.kind == .plan { try check(day.items, day.state.strips ?? []) }
        for plan in productions ?? [] { try check(plan.pending, plan.strips) }
    }

    /// Only restore live links whose targets are in the same project. Keep
    /// execution IDs, user text, times, drawings and historical notices intact.
    fileprivate mutating func isolateReferences() {
        var shotsByOwner: [UUID?: Set<UUID>] = [:]
        var scenesByOwner: [UUID?: Set<UUID>] = [:]
        var texts: [UUID: (owner: UUID?, blocks: Set<UUID>)] = [:]
        for d in drafts {
            if d.kind == .shots {
                shotsByOwner[d.owner, default: []].formUnion(d.items.map(\.id))
                scenesByOwner[d.owner, default: []].formUnion(d.state.scenes.map(\.id))
            } else if d.kind == .text {
                texts[d.id] = (d.owner, Set(d.items.map(\.id)))
            }
        }
        func clean(_ rows: inout [Item], _ strips: inout [Strip], _ owner: UUID?) -> Bool {
            var detached = Set<UUID>()
            for i in rows.indices {
                guard let id = rows[i].source, shotsByOwner[owner]?.contains(id) != true else { continue }
                detached.insert(rows[i].stripID)
                rows[i].detachUnavailableSource()
            }
            for i in strips.indices {
                guard let scene = strips[i].scene else { continue }
                if scenesByOwner[owner]?.contains(scene) != true || detached.contains(strips[i].id) {
                    strips[i].scene = nil
                }
            }
            return !detached.isEmpty
        }
        for i in drafts.indices {
            let owner = drafts[i].owner
            switch drafts[i].kind {
            case .shots:
                for j in drafts[i].items.indices {
                    guard let origin = drafts[i].items[j].info.origin else { continue }
                    if !origin.blocks.isEmpty, let doc = texts[origin.draft], doc.owner == owner {
                        let valid = origin.blocks.filter(doc.blocks.contains)
                        if valid.count == origin.blocks.count { continue }
                        if !valid.isEmpty {
                            drafts[i].items[j].info.origin?.blocks = valid
                            continue
                        }
                    }
                    if origin != origin.archived { drafts[i].items[j].info.origin = origin.archived }
                }
            case .plan:
                var strips = drafts[i].state.strips ?? []
                if clean(&drafts[i].items, &strips, owner) { drafts[i].state.privateSource = true }
                if drafts[i].state.strips != nil { drafts[i].state.strips = strips }
            default: break
            }
        }
        for var plan in productions ?? [] {
            _ = clean(&plan.pending, &plan.strips, plan.owner)
            let days = Set(group(.plan, plan.owner).map(\.id))
            plan.dayOrder.removeAll { !days.contains($0) }
            let boards = Set(group(.shots, plan.owner).map(\.id))
            plan.boards?.removeAll { !boards.contains($0) }
            setProduction(plan)
        }
    }

    var prefs: Preferences {
        get { preferences ?? Preferences() }
        set { preferences = newValue }
    }
}

// Keep opaque legacy keys attached to their stable IDs, including on later saves.
struct Archive {
    typealias Object = [String: Any]
    var unknown: [String: Object] = [:]
    // A missing encoded key can mean an optional property was nil. Preserve
    // explicit nulls, but always let a known property win if it becomes non-nil.
    private var nullFields: [String: [String]] = [:]
    private(set) var loadedBytes: Data?
    // IDs stay meaningful when a row moves to a different day or to pending.
    // Notice lines, however, intentionally reuse an execution ID across snapshots.
    private func path(_ parent: String, _ key: String, _ row: Object, _ index: Int) -> String {
        guard let value = row["id"] as? String else { return parent + "/" + key + "/#\(index)" }
        let id = UUID(uuidString: value)?.uuidString ?? value
        if key == "lines" || key == "elements" { return parent + "/" + key + "/" + id }
        switch key {
        case "pending": return "items/" + id
        case "localResources": return "resources/" + id
        default: return key + "/" + id
        }
    }
    mutating func capture(_ data: Data, known: Book) throws {
        let src = try JSONSerialization.jsonObject(with: data) as? Object
        let dst = try JSONSerialization.jsonObject(with: JSONEncoder().encode(known)) as? Object
        func walk(_ src: Object, _ dst: Object, _ at: String) {
            let extra = src.filter { dst[$0.key] == nil && !($0.value is NSNull) }
            if !extra.isEmpty { unknown[at] = extra }
            for (key, v) in src {
                if v is NSNull { nullFields[at, default: []].append(key) }
                if let a = v as? Object, let b = dst[key] as? Object {
                    walk(a, b, at + "/" + key)
                } else if let rows = v as? [Object], let knownRows = dst[key] as? [Object] {
                    for (index, pair) in zip(rows, knownRows).enumerated() {
                        walk(pair.0, pair.1, path(at, key, pair.0, index))
                    }
                }
            }
        }
        if let src, let dst { walk(src, dst, "root") }
    }
    func encode(_ book: Book) throws -> Data {
        try book.validateStripIDs()
        var copy = book
        copy.version = 2
        let raw = try JSONEncoder().encode(copy)
        guard !unknown.isEmpty || !nullFields.isEmpty,
              let object = try JSONSerialization.jsonObject(with: raw) as? Object else {
            return raw
        }
        func overlay(_ o: Object, _ at: String) -> Object {
            var result = o.merging(unknown[at] ?? [:]) { a, _ in a }
            for key in nullFields[at] ?? [] where result[key] == nil { result[key] = NSNull() }
            for (key, v) in o {
                if let child = v as? Object { result[key] = overlay(child, at + "/" + key) }
                else if let rows = v as? [Object] {
                    result[key] = rows.enumerated().map { index, row in
                        overlay(row, path(at, key, row, index))
                    }
                }
            }
            return result
        }
        return try JSONSerialization.data(withJSONObject: overlay(object, "root"))
    }
    struct UpgradeRequired: Error {}
    mutating func read(_ url: URL, allowUpgrade: Bool = true, beforeSwitch: () throws -> Void = {}) throws
        -> Book
    {
        loadedBytes = nil
        let fm = FileManager.default
        let bytes = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        struct Header: Decodable { var version: Int? }
        let version = try decoder.decode(Header.self, from: bytes).version ?? 0
        guard (0...2).contains(version) else { throw Problem("资料来自更新版本，请使用相应版本打开。") }
        let old = try decoder.decode(Book.self, from: bytes)
        var identifiers = old.drafts.map(\.id) + old.drafts.flatMap { $0.items.map(\.id) }
        identifiers += (old.productions ?? []).flatMap { $0.pending.map(\.id) }
        identifiers += old.drafts.flatMap { $0.state.scenes.map(\.id) }
        identifiers += old.prefs.projects.map(\.id)
        guard Set((old.productions ?? []).map(\.owner)).count == (old.productions ?? []).count else {
            throw Problem("同一项目有多份排期，已停止写入。")
        }
        guard Set(identifiers).count == identifiers.count else { throw Problem("存在重复标识，无法安全区分引用。") }
        try old.validateStripIDs()
        unknown.removeAll()
        nullFields.removeAll()
        try capture(bytes, known: old)
        if version == 2 {
            var book = old
            book.isolateReferences()
            loadedBytes = bytes
            return book
        }
        guard allowUpgrade else { throw UpgradeRequired() }
        let root = url.deletingLastPathComponent()
        let backup = root.appendingPathComponent(
            "Backups/\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString)")
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        for name in ["drafts.json", "Images"] {
            let src = name == "drafts.json" ? url : root.appendingPathComponent(name)
            let dest = backup.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) {
                try fm.copyItem(at: src, to: dest)
                guard fm.contentsEqual(atPath: src.path, andPath: dest.path) else {
                    throw Problem("备份核验失败，已中止升级。")
                }
            }
        }
        var new = old
        new.version = 2
        for i in old.drafts.indices {
            let d = old.drafts[i]
            if version == 0 && d.owner == nil && !d.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        // Resolve owners first. Legacy drafts may acquire their project above.
        new.isolateReferences()
        for i in new.drafts.indices where new.drafts[i].kind == .plan {
            let day = new.drafts[i]
            var p = new.production(day.owner)
            if !p.dayOrder.contains(day.id) { p.dayOrder.append(day.id) }
            new.setProduction(p)
            // Neither matching titles nor coincident calendar dates establishes a relationship.
            let source = new.group(.shots, day.owner).flatMap(\.items)
            let scene = Dictionary(uniqueKeysWithValues: source.map { ($0.id, $0.info.scene) })
            if day.state.strips == nil {
                new.drafts[i].state.strips = day.items.map { row in
                    Strip(id: row.id, title: row.text, scene: row.source.flatMap { scene[$0] ?? nil })
                }
            }
        }
        let file = root.appendingPathComponent(".upgrade-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: file) }
        let candidate = try encode(new)
        try candidate.write(to: file, options: .withoutOverwriting)
        let staged = try Data(contentsOf: file)
        let verified = try decoder.decode(Book.self, from: staged)
        guard staged == candidate, verified == new,
            verified.drafts.map(\.id) == old.drafts.map(\.id),
            verified.drafts.flatMap(\.items).map(\.id) == old.drafts.flatMap(\.items).map(\.id),
            verified.selected == old.selected, verified.tab == old.tab
        else { throw Problem("升级核对失败") }
        var check = Archive()
        try check.capture(staged, known: verified)
        guard NSDictionary(dictionary: unknown).isEqual(to: check.unknown) else { throw Problem("升级扩展字段核验失败") }
        try beforeSwitch()
        try withLibraryLock(url) {
            guard try Data(contentsOf: url) == bytes else { throw Problem("原资料发生变化，请关闭另一个窗口后重试") }
            let images = root.appendingPathComponent("Images")
            let copied = backup.appendingPathComponent("Images")
            if fm.fileExists(atPath: images.path) || fm.fileExists(atPath: copied.path) {
                guard fm.contentsEqual(atPath: images.path, andPath: copied.path) else {
                    throw Problem("参考图片发生变化，已停止升级。")
                }
            }
            guard try Data(contentsOf: backup.appendingPathComponent("drafts.json")) == bytes,
                try Data(contentsOf: file) == staged, try Data(contentsOf: url) == bytes else {
                throw Problem("升级文件或备份发生变化，已停止升级。")
            }
            try staged.write(to: url, options: .atomic)
        }
        loadedBytes = staged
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
        let list = drafts.filter {
            $0.kind.tab == tab
                && (prefs.scope == "*" ? project($0.owner)?.archived != true : $0.owner == scopeID)
        }
        let ordered = tab == .day && prefs.scope != "*" ? days(scopeID) + list.filter { $0.kind == .call } : list
        return ordered.sorted { $0.state.pinned && !$1.state.pinned }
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
        guard let board = drafts.first(where: { $0.kind == .shots && $0.items.contains { $0.id == id } })
        else { return [] }
        return group(.plan, board.owner).flatMap { d in d.items.filter { $0.source == id }.map { (d, $0) } }
    }
    func impact(_ d: Draft) -> String {
        let ids = Set(d.items.map(\.id))
        let rows = drafts.flatMap(\.items) + production(d.owner).pending
        let dependent = rows.compactMap(\.source).filter { ids.contains($0) }
        if d.kind == .plan { return "\(d.items.count) 条安排将退回待排，已确认通告和布置保留。锁定或已完成事项请先核对。" }
        let derived = shots.filter { $0.info.origin?.draft == d.id }
        return
            "\(d.items.count) 项、\(d.state.notices.count) 版通告、\(d.state.references.count) 张参考。关联 \(dependent.count) 条排拍、\(derived.count) 个衍生镜头。排拍转为自由事项，衍生镜头保留原文快照。"
    }
    mutating func delete(_ d: Draft) {
        if d.kind == .shots { removeShots(Set(d.items.map(\.id))) }
        if d.kind == .text {
            for ref in d.state.references { removeLook(ref) }
            for i in drafts.indices where drafts[i].kind == .shots {
                for j in drafts[i].items.indices {
                    guard let origin = drafts[i].items[j].info.origin, origin.draft == d.id else { continue }
                    drafts[i].items[j].info.origin = origin.archived
                }
            }
        }
        forgetDraft(d)
        drafts.removeAll { $0.id == d.id }
        if selected == d.id { selected = visible.first?.id }
    }
    mutating func updateProject(_ p: Project, dissolve: Bool = false) {
        if dissolve { dissolveProduction(p) }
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
        for other in drafts where other.id != d.id && other.owner == d.owner {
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
        let imported = owner != source.owner
        let known = Set(group(.shots, source.owner).flatMap { $0.items.map(\.id) })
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
        func localDrawing(_ old: CanvasData) -> CanvasData {
            var drawing = old
            for i in old.elements.indices {
                drawing.elements[i].reference = old.elements[i].reference.flatMap { lookIDs[$0] }
            }
            return drawing
        }
        for i in d.state.setups.indices {
            let original = d.state.setups[i]
            d.state.setups[i].drawing = localDrawing(original.drawing)
            d.state.setups[i].history = original.history.map(localDrawing)
        }
        if copy {
            d.id = UUID()
            d.title = source.label + " 副本"
            d.remapPlanIDs()
        }
        d.project = project(owner)?.name ?? ""
        d.state.owner = owner
        d.state.focus = nil
        if imported { d.state.privateSource = true }
        for i in d.state.scenes.indices {
            d.state.scenes[i].references = []
            d.state.scenes[i].people = []
            d.state.scenes[i].location = nil
            d.state.scenes[i].equipment = nil
            if owner != source.owner { d.state.scenes[i].setID = nil }
        }
        d.state.boardFilter = nil
        if d.kind == .plan {
            d.state.strips = d.state.strips?.map { original in
                var strip = original
                strip.scene = nil
                return strip
            }
        }
        for i in d.items.indices {
            var item = d.items[i]
            item.info.overlapKeys = nil
            item.info.accepted = false
            if imported && (d.kind == .plan || d.kind == .call) { item.info.privateSource = true }
            if let id = item.source {
                if known.contains(id) {
                    item.text = event(item)
                    item.source = nil
                    item.info.detachedShot = true
                } else {
                    item.detachUnavailableSource()
                    d.state.privateSource = true
                }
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
        func remapDrawing(_ old: CanvasData) -> CanvasData {
            var drawing = old
            for i in old.elements.indices { drawing.elements[i].id = mapped(old.elements[i].id) }
            return drawing
        }
        for i in state.setups.indices {
            let original = state.setups[i]
            state.setups[i].id = mapped(original.id)
            state.setups[i].drawing = remapDrawing(original.drawing)
            state.setups[i].history = original.history.map(remapDrawing)
        }
        for i in items.indices {
            items[i].id = mapped(items[i].id)
            if let s = items[i].info.scene { items[i].info.scene = mapped(s) }
            if let s = items[i].info.setup { items[i].info.setup = mapped(s) }
            if let s = items[i].info.stripID { items[i].info.stripID = mapped(s) }
        }
        state.strips = state.strips?.map { value in
            var copy = value
            copy.id = mapped(value.id)
            return copy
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
