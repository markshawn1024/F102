import Foundation

struct BreakdownFilter: Codable, Equatable {
    var byLocation = false
    var search = "", period = "", person = "", progress = ""
    var set: UUID?, location: UUID?
    var sceneFocus: UUID?, setFocus: String?
    var active: Bool {
        !search.isEmpty || !period.isEmpty || !person.isEmpty || !progress.isEmpty || set != nil
            || location != nil
    }
}

extension Sequence where Element == String {
    fileprivate var uniqueText: [String] {
        var names = Set<String>()
        return filter { !$0.isEmpty && names.insert($0).inserted }
    }
}

// A projection of the same execution rows used by the Stripboard. The day and
// location are read from execution, never from the scene's old place hint.
struct BreakdownTake: Identifiable {
    var row: Item
    var block: WorkBlock
    var dayTitle: String
    var id: UUID { row.id }
    var pending: Bool { block.day == nil }
    var active: Bool { row.info.status != "取消" }
    var destination: String {
        [dayTitle, row.time, row.place, row.info.status].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct BreakdownScene: Identifiable {
    var board: Draft
    var scene: SequenceScene?
    var shots: [Item]
    var takes: [BreakdownTake]
    var setName: String
    var people: [String]
    var equipment: [String]
    var labels: ShotLabels
    var canUseSceneEstimate: Bool
    var id: UUID { scene?.id ?? board.id }
    var number: String { scene.map { board.sceneNumber($0) } ?? "独立" }
    var title: String {
        guard let scene else { return "独立镜头" }
        return scene.name.isEmpty ? "未命名场次" : scene.name
    }
    var synopsis: String {
        let summary = scene?.info ?? ""
        return summary.isEmpty ? (shots.first?.text ?? "") : summary
    }
    var light: String {
        [scene?.interior.replacingOccurrences(of: "景", with: "") ?? "", scene?.period ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var storyDay: String { scene?.breakdown?["故事日"] ?? "" }
    var resources: [String] {
        let other = ["服装", "道具", "美术", "特殊拍摄要求"].compactMap { scene?.breakdown?[$0] }
        return (equipment + other).uniqueText
    }
    var omitted: Bool { scene?.omitted == true }
    var liveShots: [Item] { omitted ? [] : shots.filter { $0.info.omitted != true } }
    var scheduled: [BreakdownTake] { takes.filter { $0.active && !$0.pending } }
    var waiting: [BreakdownTake] { takes.filter { $0.active && $0.pending } }
    var hasWhole: Bool { scheduled.contains { $0.row.source == nil } }
    var covered: Set<UUID> {
        Set(scheduled.compactMap(\.row.source)).intersection(liveShots.map(\.id))
    }
    var pendingShots: Set<UUID> {
        Set(waiting.compactMap(\.row.source)).intersection(liveShots.map(\.id))
    }
    var progress: String {
        if omitted { return "已删减" }
        if hasWhole && covered.isEmpty { return "已排整场" }
        if scheduled.isEmpty { return waiting.isEmpty ? "尚未建条" : "待排" }
        if covered.count < liveShots.count { return "部分已排" }
        return scheduled.allSatisfy { $0.row.info.status == "已完成" } ? "执行完成" : "已排"
    }
    var coverage: String {
        if progress == "已排整场" {
            return shots.isEmpty ? "已安排整场 · 镜头待细化" : "已排整场 · 可补入 \(liveShots.count) 镜"
        }
        if omitted { return scheduled.isEmpty ? "已删减" : "已删减 · \(scheduled.count) 次排拍待核对" }
        return "\(covered.count)/\(liveShots.count) 镜 · \(progress)"
    }
    var pendingNames: String {
        let planned = covered
        return liveShots.filter { !planned.contains($0.id) }.map { labels[$0.id] }.joined(separator: "、")
    }

    // Each physical location receives only this scene's matching executions.
    // A new shot without an assignment appears under 待确认. The script set
    // view still sees the complete scene once, regardless of location count.
    func locations(known: Set<UUID>) -> [UUID?: BreakdownScene] {
        let execution = takes.filter(\.active)
        let linked = Set(execution.compactMap(\.row.source))
        let unplaced = shots.filter { !linked.contains($0.id) }
        var pieces = Dictionary(grouping: execution) {
            $0.row.info.location.flatMap { known.contains($0) ? $0 : nil }
        }
        if (execution.isEmpty || !unplaced.isEmpty) && pieces[nil] == nil { pieces[nil] = [] }
        var result: [UUID?: BreakdownScene] = [:]
        for (key, subset) in pieces {
            var copy = self
            copy.takes = subset
            let shotsHere = Set(subset.compactMap(\.row.source))
            copy.shots = shots.filter { shotsHere.contains($0.id) || (key == nil && !linked.contains($0.id)) }
            result[key] = copy
        }
        return result
    }
}

struct BreakdownGroup: Identifiable {
    var resource: Resource?
    var name: String
    var byLocation: Bool
    var members: [BreakdownScene]
    var id: String { (byLocation ? "L/" : "S/") + (resource?.id.uuidString ?? "-") }
    var numbers: String { members.map(\.number).joined(separator: "、") }
    var people: [String] { members.flatMap(\.people).uniqueText }
    var resources: [String] { members.flatMap(\.resources).uniqueText }
    var light: String { members.map(\.light).uniqueText.joined(separator: "、") }
    var sceneCount: Int { Set(members.compactMap(\.scene?.id)).count }
    var shotCount: Int { Set(members.flatMap(\.liveShots).map(\.id)).count }
    var covered: Int { Set(members.flatMap(\.covered)).count }
    var schedules: Int { members.flatMap(\.scheduled).filter { $0.row.source != nil }.count }
    var active: [BreakdownTake] { members.flatMap(\.takes).filter(\.active) }
    var waiting: Int { active.filter(\.pending).count }
    var timing: (minutes: Int, unknown: Int) {
        var total = 0
        var unknown = 0
        for parts in Dictionary(grouping: active, by: \.block.id).values {
            guard let block = parts.first?.block else { continue }
            if parts.count == block.activeRows.count {
                total += block.minutes ?? 0
                unknown += block.unknown
            } else if block.strip.estimate != nil {
                // Never assign a whole-strip estimate to each location.
                unknown += 1
            } else {
                for part in parts {
                    if let minutes = part.row.detailMinutes { total += minutes } else { unknown += 1 }
                }
            }
        }
        for member in members where !member.omitted && member.canUseSceneEstimate {
            if let minutes = ShootClock.duration(Int(member.scene?.breakdown?["预计拍摄分钟"] ?? "")) {
                total += minutes
            } else {
                unknown += 1
            }
        }
        return (total, unknown)
    }
    var duration: String {
        let (minutes, unknown) = timing
        if unknown == 0 { return "\(minutes) 分" }
        return (minutes == 0 ? "" : "\(minutes) 分 + ") + "\(unknown) 待定"
    }
}

struct BreakdownIndex {
    let owner: UUID?
    let filter: BreakdownFilter
    let boards: [Draft]
    let sets: [Resource]
    let locations: [Resource]
    let all: [BreakdownScene]
    let scenes: [BreakdownScene]
    let groups: [BreakdownGroup]
    let sourceNames: [UUID: String]
    let resourceNames: [UUID: String]
    var people: [String] { all.flatMap(\.people).uniqueText }
    var periods: [String] { all.compactMap(\.scene?.period).uniqueText }
    var progress: [String] { all.map(\.progress).uniqueText }
    var criteria: String {
        let names = [filter.set, filter.location].compactMap { id in id.flatMap { resourceNames[$0] } }
        let items = [filter.search, filter.person, filter.period, filter.progress] + names
        return items.uniqueText.joined(separator: " · ")
    }

    init(_ book: Book, owner: UUID?, publicOnly: Bool = false) {
        self.owner = owner
        let plan = book.production(owner)
        let filter = plan.breakdownFilter ?? BreakdownFilter()
        self.filter = filter
        let boards = book.boards(owner)
        self.boards = boards
        let sets = plan.sets
        self.sets = sets
        let resources = book.resources(owner)
        let locations = resources.filter { $0.kind == "地点" }
        self.locations = locations
        let known = Set(locations.map(\.id))
        let setIDs = Set(sets.map(\.id))
        var names: [UUID: String] = [:]
        for group in Dictionary(grouping: sets + resources, by: { $0.kind + "/" + $0.name }).values {
            for r in group {
                names[r.id] =
                    (r.name.isEmpty ? "未命名" : r.name)
                    + (group.count > 1 ? " · \(r.id.uuidString.prefix(5))" : "")
            }
        }
        resourceNames = names
        var sources: [UUID: String] = [:]
        for board in boards {
            let duplicates = boards.filter { $0.label == board.label }.count
            sources[board.id] = board.label + (duplicates > 1 ? " · \(board.id.uuidString.prefix(5))" : "")
        }
        sourceNames = sources

        var shotParents = [UUID: UUID]()
        for board in boards {
            let ids = Set(board.state.scenes.map(\.id))
            for shot in board.items {
                shotParents[shot.id] = shot.info.scene.flatMap { ids.contains($0) ? $0 : nil } ?? board.id
            }
        }
        var linked = [UUID: [BreakdownTake]]()
        var previouslyPlanned = Set<UUID>()
        let days = book.days(owner)
        let order =
            days.enumerated().map { i, d -> (UUID?, String) in
                return (d.id, book.dayDisplay(d))
            } + [(nil, "待排区")]
        for (day, name) in order {
            for block in book.blocks(owner, day: day) {
                for row in block.rows {
                    guard row.info.detachedShot != true else { continue }
                    // Only an explicit scene-level strip may have no source shot.
                    let parent = row.source == nil ? block.strip.scene : row.source.flatMap { shotParents[$0] }
                    guard let parent else { continue }
                    previouslyPlanned.insert(parent)
                    if publicOnly && row.info.internalOnly == true { continue }
                    linked[parent, default: []].append(BreakdownTake(row: row, block: block, dayTitle: name))
                }
            }
        }
        var records: [BreakdownScene] = []
        for board in boards {
            let labels = ShotLabels(board)
            let shots = Dictionary(grouping: board.items) { shotParents[$0.id] ?? board.id }
            let scenes = board.state.scenes.map(Optional.some) + [nil]
            for scene in scenes {
                let id = scene?.id ?? board.id
                let items = shots[id] ?? []
                if scene == nil && items.isEmpty { continue }
                let setName = scene?.setID.flatMap { setIDs.contains($0) ? names[$0] : nil } ?? "待确认"
                let people = (scene?.people ?? []).compactMap { names[$0] }
                let others = Vocabulary.tags(scene?.breakdown?["人物"] ?? "")
                let gear = (scene?.equipment ?? []).compactMap { names[$0] }
                let extra = Vocabulary.tags(scene?.breakdown?["设备"] ?? "") + items.map { $0["设备"] }
                records.append(
                    BreakdownScene(
                        board: board, scene: scene, shots: items, takes: linked[id] ?? [],
                        setName: setName, people: (people + others).uniqueText,
                        equipment: (gear + extra).uniqueText, labels: labels,
                        canUseSceneEstimate: !previouslyPlanned.contains(id)))
            }
        }
        all = records
        let filtered = records.filter { row in
            if let id = filter.set, row.scene?.setID != id { return false }
            if let id = filter.location, !row.takes.contains(where: { $0.active && $0.row.info.location == id })
            {
                return false
            }
            if !filter.person.isEmpty && !row.people.contains(filter.person) { return false }
            if !filter.period.isEmpty && filter.period != row.scene?.period { return false }
            if !filter.progress.isEmpty && filter.progress != row.progress { return false }
            guard !filter.search.isEmpty else { return true }
            let key = filter.search
            let text =
                [
                    row.title, row.synopsis, row.number, row.light, row.storyDay, row.setName,
                    row.board.label, row.progress, row.scene?.place ?? "",
                ] + row.resources + row.people
            if text.contains(where: { $0.localizedCaseInsensitiveContains(key) }) { return true }
            if row.takes.contains(where: { $0.destination.localizedCaseInsensitiveContains(key) }) {
                return true
            }
            return row.shots.contains {
                row.labels[$0.id].localizedCaseInsensitiveContains(key)
                    || $0.text.localizedCaseInsensitiveContains(key)
            }
        }
        scenes = filtered
        var members: [UUID?: [BreakdownScene]] = [:]
        for row in filtered {
            if filter.byLocation {
                for (id, piece) in row.locations(known: known)
                where filter.location == nil || filter.location == id {
                    members[id, default: []].append(piece)
                }
            } else {
                let id = row.scene?.setID.flatMap { setIDs.contains($0) ? $0 : nil }
                members[id, default: []].append(row)
            }
        }
        let resourcesInOrder = (filter.byLocation ? locations : sets).map(Optional.some) + [nil]
        groups = resourcesInOrder.compactMap { resource in
            guard let rows = members[resource?.id], !rows.isEmpty else { return nil }
            return BreakdownGroup(
                resource: resource, name: resource.flatMap { names[$0.id] } ?? "待确认",
                byLocation: filter.byLocation, members: rows)
        }
    }
}

struct BreakdownNumbers {
    var conflicts: [String]
    var preview: [String]

    init(_ drafts: [Draft]) {
        var lookup: [String: [String]] = [:]
        var list: [String] = []
        for d in drafts {
            let source = "\(d.label) · \(d.id.uuidString.prefix(5))"
            let labels = ShotLabels(d)
            let grouped = Dictionary(grouping: d.items, by: \.info.scene)
            for scene in d.state.scenes {
                let key = d.sceneNumber(scene)
                lookup["场 " + key, default: []].append(source)
                let numbers = (grouped[scene.id] ?? []).map { labels[$0.id] }
                list.append("\(key)  \(scene.name)　\(numbers.joined(separator: "、"))")
            }
            for shot in d.items { lookup["镜 " + labels[shot.id], default: []].append(source) }
            if let independent = grouped[nil] {
                list.append("独立镜头　" + independent.map { labels[$0.id] }.joined(separator: "、"))
            }
        }
        preview = list
        conflicts = lookup.filter { $0.value.count > 1 }.map { $0.key + "　" + $0.value.joined(separator: "、") }
            .sorted()
    }
}

extension Book {
    /// Called on an ephemeral copy by Studio.perform, so a validation failure
    /// at any point leaves neither partial schedules nor an extra undo step.
    mutating func scheduleBreakdown(
        _ owner: UUID?, rows: [BreakdownScene], selectedShots: Set<UUID>,
        day: UUID?, repeatShoot: Bool
    ) throws -> [UUID] {
        var ids: [UUID] = []
        var seen = Set<UUID>()
        for row in rows where !row.omitted {
            let explicit = !selectedShots.isEmpty
            if row.shots.isEmpty && !explicit && row.scene != nil {
                if !repeatShoot && (row.hasWhole || day == nil && !row.waiting.isEmpty) { continue }
                ids.append(try schedule(owner, shots: [], scene: row.id, to: day, repeatShoot: repeatShoot))
                continue
            }
            let covered = row.covered
            let pending = row.pendingShots
            let shots = row.liveShots.map(\.id).filter {
                (!explicit || selectedShots.contains($0)) && (repeatShoot || !covered.contains($0))
                    && (repeatShoot || day != nil || !pending.contains($0))
                    && seen.insert($0).inserted
            }
            if !shots.isEmpty {
                ids.append(
                    try schedule(owner, shots: shots, scene: row.scene?.id, to: day, repeatShoot: repeatShoot))
            }
        }
        if ids.isEmpty { throw Problem("所选内容已安排或已删减。需要重复拍摄时，请明确选择「另排补拍」。") }
        return ids
    }
}
