import Foundation

extension Draft {
    var availableShots: [Item] {
        let omitted = Set(state.scenes.filter { $0.omitted == true }.map(\.id))
        return items.filter { $0.info.omitted != true && $0.info.scene.map(omitted.contains) != true }
    }
}

extension Book {
    // Validate against the current production scope at commit time, including
    // historical rows whose original board has since been excluded or omitted.
    private func validateProduction(_ owner: UUID?, rows: [Item], scenes ids: Set<UUID>) throws {
        let source = boards(owner)
        let possible = Set(source.flatMap(\.availableShots).map(\.id))
        let scenes = Set(source.flatMap { $0.state.scenes }.filter { $0.omitted != true }.map(\.id))
        guard Set(rows.compactMap(\.source)).isSubset(of: possible), ids.isSubset(of: scenes) else {
            throw Problem("所选场镜已删减、移除或不在当前制作用稿内。请先恢复或在制片统筹中核对用稿。")
        }
    }

    // Presentation uses the production order. Neither renaming a draft nor
    // changing its shooting date can change a day's identity or old notices.
    func dayDisplay(_ day: Draft) -> String {
        guard day.kind == .plan, let n = days(day.owner).firstIndex(where: { $0.id == day.id }) else {
            return day.label
        }
        let number = String(format: "DAY %02d", n + 1)
        let custom = day.title.wholeMatch(of: /DAY [0-9]+/) == nil ? day.title : ""
        return [number, custom, day.state.unit ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // A strip is a contiguous run of authoritative execution rows plus one
    // metadata record. The projection is transient and never serialized.
    func blocks(_ owner: UUID?, day: UUID?) -> [WorkBlock] {
        if let day {
            guard let d = drafts.first(where: { $0.id == day && $0.owner == owner && $0.kind == .plan }) else {
                return []
            }
            return groupWork(d.items, strips: d.state.strips ?? [], day: day, owner: owner)
        }
        let p = production(owner)
        return groupWork(p.pending, strips: p.strips, day: nil, owner: owner)
    }
    func groupWork(_ rows: [Item], strips: [Strip], day: UUID?, owner: UUID?) -> [WorkBlock] {
        let byID = Dictionary(strips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [WorkBlock] = []
        var shots: [UUID: Item]?
        for row in rows {
            let id = row.stripID
            if let last = result.indices.last, result[last].id == id {
                result[last].rows.append(row)
                continue
            }
            var metadata = byID[id] ?? Strip(id: id, title: row.text)
            if metadata.scene == nil, let source = row.source {
                if shots == nil {
                    shots = Dictionary(
                        group(.shots, owner).flatMap(\.items).map { ($0.id, $0) },
                        uniquingKeysWith: { a, _ in a })
                }
                if let shot = shots?[source] {
                    metadata.scene = shot.info.scene
                    if metadata.title.isEmpty { metadata.title = shot.text }
                }
            }
            result.append(WorkBlock(strip: metadata, rows: [row], day: day))
        }
        return result
    }
}

// Changes are prepared off-book. No history, UI or disk state is changed
// until all source IDs, time locks and destination constraints are checked.
private struct WorkOrder {
    var owner: UUID?
    var order: [UUID?]
    var groups: [UUID?: [WorkBlock]] = [:]
    var setups: [UUID?: [Setup]] = [:]
    var touched = Set<UUID?>()
    var all: [WorkBlock] { order.flatMap { groups[$0] ?? [] } }

    init(_ book: Book, _ owner: UUID?) {
        self.owner = owner
        let days = book.days(owner)
        order = days.map(\.id) + [nil]
        for day in days {
            groups[day.id] = book.blocks(owner, day: day.id)
            setups[day.id] = day.state.setups
        }
        groups[nil] = book.blocks(owner, day: nil)
        setups[nil] = book.production(owner).setups
    }
    func selected(_ ids: Set<UUID>) throws -> [WorkBlock] {
        let result = all.filter { ids.contains($0.id) }
        guard !ids.isEmpty, Set(result.map(\.id)) == ids, result.count == ids.count else {
            throw Problem("所选拍摄条已变化或不在当前项目，请重新选择。")
        }
        return result
    }
    mutating func save(_ book: inout Book) throws {
        var next = book
        for dest in touched {
            let blocks = groups[dest] ?? []
            let rows = blocks.flatMap(\.rows)
            let metadata = blocks.map(\.strip)
            guard Set(rows.map(\.id)).count == rows.count, Set(metadata.map(\.id)).count == metadata.count
            else {
                throw Problem("排拍标识重复，未更改计划。")
            }
            if let dest {
                guard
                    let i = next.drafts.firstIndex(where: {
                        $0.id == dest && $0.kind == .plan && $0.owner == owner
                    })
                else {
                    throw Problem("目标拍摄日不在当前项目。")
                }
                let refresh = (next.drafts[i].items + rows).contains { $0.info.calculated == true }
                next.drafts[i].items = rows
                next.drafts[i].state.strips = metadata
                next.drafts[i].state.setups = setups[dest] ?? []
                if let focus = next.drafts[i].state.focus, !rows.contains(where: { $0.id == focus }) {
                    next.drafts[i].state.focus = rows.first?.id
                }
                if refresh { try next.calculateDay(dest) }
            } else {
                var p = next.production(owner)
                p.pending = rows
                p.strips = metadata
                p.setups = setups[nil] ?? []
                next.setProduction(p)
            }
        }
        book = next
    }
    mutating func put(_ work: [WorkBlock], into day: UUID?, before: UUID? = nil) throws {
        guard var target = groups[day] else { throw Problem("只能安排在当前项目的拍摄日。") }
        var index = target.count
        if let before {
            guard let i = target.firstIndex(where: { $0.id == before }) else { throw Problem("无效的插入位置。") }
            index = i
        }
        target.insert(contentsOf: work, at: index)
        if target != groups[day] { touched.insert(day) }
        groups[day] = target
    }
    mutating func move(_ ids: Set<UUID>, day: UUID?, before: UUID?, repeatShoot: Bool = false) throws {
        var work = try selected(ids)
        guard before.map(ids.contains) != true else { throw Problem("请投放到其他位置。") }
        if !repeatShoot {
            guard !work.contains(where: { $0.locked }) else { throw Problem("所选拍摄条含锁定时段，请先解锁。") }
            guard !work.contains(where: { $0.day != day && $0.completed }) else {
                throw Problem("已完成的现场工作保留在原日，请使用另排补拍。")
            }
        }
        // Within this transaction each source day has exactly one current
        // version of a setup ID. All moving rows from it share the same copy.
        var copied: [UUID?: [UUID: UUID]] = [:]
        let previous = groups
        for i in work.indices {
            let from = work[i].day
            work[i].day = day
            if repeatShoot { work[i].strip.id = UUID() }
            for j in work[i].rows.indices {
                var row = work[i].rows[j]
                if repeatShoot {
                    let length = row.detailMinutes
                    row.id = UUID()
                    row.info.stripID = work[i].id
                    row.info.status = "待拍"
                    row.info.locked = false
                    row.info.minutes = length
                    row.info.calculated = nil
                    row.note = ""
                    row.time = ""
                }
                if repeatShoot || day != from {
                    row.info.overlapKeys = nil
                    row.info.accepted = false
                    if day == nil, row.info.calculated == true { row.time = "" }
                }
                if day != from, let setup = row.info.setup {
                    if let existing = copied[from]?[setup] {
                        row.info.setup = existing
                    } else {
                        guard var copy = setups[from]?.first(where: { $0.id == setup }) else {
                            throw Problem("有布置引用缺失。请在原拍摄日核对或解除关联后再移动。")
                        }
                        copy.id = UUID()
                        copied[from, default: [:]][setup] = copy.id
                        setups[day, default: []].append(copy)
                        row.info.setup = copy.id
                    }
                }
                work[i].rows[j] = row
            }
        }
        if !repeatShoot {
            for d in order {
                groups[d]?.removeAll { ids.contains($0.id) }
                if groups[d] != previous[d] { touched.insert(d) }
            }
        }
        try put(work, into: day, before: before)
        guard groups != previous else { throw Problem("拍摄条已在该位置。") }
    }
}

extension Book {
    @discardableResult mutating func addWork(_ owner: UUID?, title: String, minutes: Int?, to day: UUID?) throws
        -> UUID
    {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem("请填写事项名称。") }
        guard ShootClock.duration(minutes) == minutes else { throw Problem("请填写 1–1440 分钟或留空。") }
        let strip = Strip(title: name)
        let row = Item(text: name, detail: Details(stripID: strip.id, minutes: minutes))
        var order = WorkOrder(self, owner)
        try order.put([WorkBlock(strip: strip, rows: [row], day: day)], into: day)
        try order.save(&self)
        return strip.id
    }

    @discardableResult mutating func schedule(
        _ owner: UUID?, shots ids: [UUID], scene: UUID?, to day: UUID?, repeatShoot: Bool = false
    ) throws -> UUID {
        let drafts = boards(owner)
        let scenes = drafts.flatMap { $0.state.scenes }
        let requested = Set(ids)
        let available = drafts.flatMap(\.items).filter { requested.contains($0.id) }
        guard available.count == requested.count,
            scene == nil
                || (scenes.contains { $0.id == scene } && available.allSatisfy { $0.info.scene == scene }),
            !ids.isEmpty || scene != nil
        else { throw Problem("场次或镜头已变更，请核对当前制作用稿范围。") }
        let omitted = Set(scenes.filter { $0.omitted == true }.map(\.id))
        guard
            !available.contains(where: {
                $0.info.omitted == true || $0.info.scene.map(omitted.contains) == true
            }),
            scene.map(omitted.contains) != true
        else { throw Problem("所选场镜已删减，请先恢复。") }
        var order = WorkOrder(self, owner)
        var covered = Set<UUID>()
        var pending = Set<UUID>()
        var hasScene = false
        if !repeatShoot {
            for block in order.all {
                let active = block.activeRows
                guard !active.isEmpty else { continue }
                let members = Set(active.compactMap(\.source))
                let emptyScene =
                    ids.isEmpty && block.strip.scene == scene && members.isEmpty
                    && active.contains { $0.info.detachedShot != true }
                hasScene = hasScene || emptyScene
                if block.day == nil && day != nil && (!members.isDisjoint(with: requested) || emptyScene) {
                    guard members.isSubset(of: requested) else {
                        throw Problem("所选镜头属于同一待排条，请先在排期板拆条并分配工时。")
                    }
                    pending.insert(block.id)
                }
                covered.formUnion(members)
            }
        }
        let moving = order.all.first { pending.contains($0.id) }?.id
        if !pending.isEmpty { try order.move(pending, day: day, before: nil) }
        let fresh = available.filter { !covered.contains($0.id) }
        var targets: [UUID?] = []
        if ids.isEmpty && !hasScene { targets.append(scene) }
        for shot in fresh where !targets.contains(shot.info.scene) { targets.append(shot.info.scene) }
        var created: [WorkBlock] = []
        for target in targets {
            let current = scenes.first { $0.id == target }
            let members = fresh.filter { $0.info.scene == target }
            let groups = target == nil ? members.map { [$0] } : [members]
            for shots in groups {
                let held = order.all.contains {
                    $0.strip.scene == target
                        && $0.activeRows.contains { $0.source == nil && $0.info.detachedShot != true }
                }
                let isWhole =
                    target != nil && !held
                    && drafts.flatMap(\.items).filter { $0.info.scene == target }.count == shots.count
                let estimate =
                    isWhole ? ShootClock.duration(current?.breakdown?["预计拍摄分钟"].flatMap(Int.init)) : nil
                var title = shots.count == 1 ? shots[0].text : (current?.info ?? "")
                if title.isEmpty { title = current?.name ?? "现场拍摄" }
                let metadata = Strip(
                    id: UUID(), title: title, scene: target, estimate: estimate,
                    priority: shots.first?["优先级"] ?? "")
                var rows = shots.map { shot in
                    Item(
                        source: shot.id,
                        detail: Details(
                            snapshot: shotName(shot.id), personnel: current?.people ?? [], stripID: metadata.id)
                    )
                }
                if rows.isEmpty {
                    rows.append(
                        Item(
                            text: title, detail: Details(personnel: current?.people ?? [], stripID: metadata.id)
                        ))
                }
                created.append(WorkBlock(strip: metadata, rows: rows, day: day))
            }
        }
        guard let result = moving ?? created.first?.id else { throw Problem("已有有效安排。需要再次拍摄时请选择「另排补拍」。") }
        if !created.isEmpty { try order.put(created, into: day) }
        try order.save(&self)
        return result
    }

    mutating func moveStrips(_ owner: UUID?, ids: Set<UUID>, to day: UUID?, before: UUID? = nil) throws {
        var order = WorkOrder(self, owner)
        if day != nil {
            let incoming = try order.selected(ids).filter { $0.day != day }
            try validateProduction(
                owner, rows: incoming.flatMap(\.rows), scenes: Set(incoming.compactMap { $0.strip.scene }))
        }
        try order.move(ids, day: day, before: before)
        try order.save(&self)
    }
    mutating func repeatStrips(_ owner: UUID?, ids: Set<UUID>, to day: UUID?) throws {
        var order = WorkOrder(self, owner)
        let work = try order.selected(ids)
        try validateProduction(
            owner, rows: work.flatMap(\.rows), scenes: Set(work.compactMap { $0.strip.scene }))
        try order.move(ids, day: day, before: nil, repeatShoot: true)
        try order.save(&self)
    }
    mutating func editStrips(_ owner: UUID?, ids: Set<UUID>, edit: (inout Strip, inout [Item]) -> Void) throws {
        var order = WorkOrder(self, owner)
        for original in try order.selected(ids) {
            var block = original
            edit(&block.strip, &block.rows)
            guard block.id == original.id, block.rows.map(\.id) == original.rows.map(\.id),
                ShootClock.duration(block.strip.estimate) == block.strip.estimate
            else {
                throw Problem("不能改动标识，预计时长应为 1–1440 分钟或留空。")
            }
            for j in block.rows.indices {
                let a = original.rows[j]
                let b = block.rows[j]
                guard a.source == b.source, b.stripID == block.id,
                    ShootClock.duration(b.info.minutes) == b.info.minutes
                else {
                    throw Problem("请核对排拍来源、拍摄条及分钟数。")
                }
                guard
                    !a.info.locked
                        || (a.time == b.time && a.info.minutes == b.info.minutes
                            && original.strip.estimate == block.strip.estimate)
                else {
                    throw Problem("所选记录含锁定时段，请先解锁。")
                }
                if a.info.setup != b.info.setup, let setup = b.info.setup,
                    order.setups[block.day]?.contains(where: { $0.id == setup }) != true
                {
                    throw Problem("此布置不属于该拍摄日。")
                }
                if a.info.status == "取消" && b.info.status != "取消" {
                    try validateProduction(owner, rows: [b], scenes: Set([block.strip.scene].compactMap { $0 }))
                }
                if a.time != b.time { block.rows[j].info.calculated = false }
                if a.time != b.time || a.info.camera != b.info.camera
                    || a.info.photographers != b.info.photographers || a.info.personnel != b.info.personnel
                {
                    block.rows[j].info.overlapKeys = nil
                    block.rows[j].info.accepted = false
                }
            }
            if let estimate = block.strip.estimate, original.strip.estimate != estimate {
                guard !block.activeRows.dropFirst().contains(where: { $0.schedulingAnchor }),
                    !(block.activeRows.first.map {
                        $0.info.calculated != true && $0.manualRange != nil && $0.manualRange?.count != estimate
                    } ?? false)
                else { throw Problem("手填时段与整条耗时冲突，请先在单日计划核对手填时段。") }
            }
            if block != original, let i = order.groups[block.day]?.firstIndex(where: { $0.id == block.id }) {
                order.groups[block.day]?[i] = block
                order.touched.insert(block.day)
            }
        }
        try order.save(&self)
    }

    mutating func splitStrip(_ owner: UUID?, id: UUID, rows: Set<UUID>, firstMinutes: Int? = nil) throws {
        var order = WorkOrder(self, owner)
        guard let block = try order.selected([id]).first, !block.locked, !rows.isEmpty,
            rows.count < block.rows.count, rows.isSubset(of: Set(block.rows.map(\.id))),
            let index = order.groups[block.day]?.firstIndex(where: { $0.id == id })
        else {
            throw Problem("请先解锁，并选择部分排拍记录拆到第二条。")
        }
        var a = block
        var b = block
        a.rows.removeAll { rows.contains($0.id) }
        b.rows.removeAll { !rows.contains($0.id) }
        b.strip.id = UUID()
        for i in b.rows.indices { b.rows[i].info.stripID = b.id }
        if let estimate = block.strip.estimate {
            guard let firstMinutes, firstMinutes > 0, firstMinutes < estimate else {
                throw Problem("请先确定两条的用时分配，总数需为 \(estimate) 分钟。")
            }
            a.assign(firstMinutes)
            b.assign(estimate - firstMinutes)
        }
        order.groups[block.day]?.replaceSubrange(index...index, with: [a, b])
        order.touched.insert(block.day)
        try order.save(&self)
    }

    mutating func mergeStrips(_ owner: UUID?, ids: Set<UUID>) throws {
        var order = WorkOrder(self, owner)
        let selected = try order.selected(ids)
        guard var first = selected.first, ids.count >= 2, let scene = first.strip.scene,
            selected.allSatisfy({
                $0.day == first.day && $0.strip.scene == scene && !$0.locked && !$0.activeRows.isEmpty
            }),
            let index = order.groups[first.day]?.firstIndex(where: { $0.id == first.id }),
            order.groups[first.day]?.dropFirst(index).prefix(ids.count).map(\.id) == selected.map(\.id)
        else {
            throw Problem("只能合并同日、同场、相邻的有效拍摄条。请核对锁定、取消和中间的自由事项。")
        }
        let locations = Set(selected.flatMap(\.activeRows).compactMap { $0.info.location })
        guard locations.count <= 1 else { throw Problem("实际拍摄地不同，请先核对。") }
        if selected.contains(where: { $0.strip.estimate != nil }) {
            if selected.dropFirst().flatMap(\.rows).contains(where: { $0.schedulingAnchor }) {
                throw Problem("整条估算会遮住后续手填时段。请先把整条耗时分配至明细。")
            }
            let total = selected.compactMap(\.minutes).reduce(0, +)
            guard selected.allSatisfy({ $0.unknown == 0 }), ShootClock.duration(total) != nil else {
                throw Problem("包含整条估算，请先补全工时并核对合计。")
            }
            first.strip.estimate = total
        }
        first.rows = selected.flatMap(\.rows)
        for i in first.rows.indices { first.rows[i].info.stripID = first.id }
        order.groups[first.day]?.replaceSubrange(index..<(index + ids.count), with: [first])
        order.touched.insert(first.day)
        try order.save(&self)
    }

    mutating func reorderDay(_ id: UUID, before: UUID?) throws {
        guard let day = drafts.first(where: { $0.id == id && $0.kind == .plan }), id != before else {
            throw Problem("无效的拍摄日位置。")
        }
        var p = production(day.owner)
        var list = days(day.owner).map(\.id).filter { $0 != id }
        if let before, !list.contains(before) { throw Problem("目标日期不在该项目。") }
        list.insert(id, at: list.firstIndex { $0 == before } ?? list.count)
        p.dayOrder = list
        setProduction(p)
    }
    mutating func removeDay(_ id: UUID, to target: UUID?) throws {
        guard let day = drafts.first(where: { $0.id == id && $0.kind == .plan }), id != target,
            target == nil || days(day.owner).contains(where: { $0.id == target })
        else {
            throw Problem("请选择同项目的另一拍摄日或退回待排。")
        }
        var next = self
        if !day.items.isEmpty {
            try next.moveStrips(day.owner, ids: Set(day.items.map(\.stripID)), to: target)
        }
        var p = next.production(day.owner)
        p.dayOrder.removeAll { $0 == id }
        next.setProduction(p)
        if let i = next.drafts.firstIndex(where: { $0.id == id }) {
            if !day.state.notices.isEmpty {
                // Retain the exact notice snapshots as a standalone call sheet.
                next.drafts[i].kind = .call
                next.drafts[i].title = day.label + " · 历史通告"
                next.drafts[i].state.secondary = true
            } else {
                // Unlinked artwork stays available in the pending Setup library.
                // Linked drawings have already been copied with the moved rows.
                let linked = Set(day.items.compactMap { $0.info.setup })
                p.setups += day.state.setups.filter { !linked.contains($0.id) }
                next.setProduction(p)
                next.drafts.remove(at: i)
                if next.selected == id { next.selected = next.visible.first?.id }
            }
        }
        self = next
    }
}
extension WorkBlock {
    fileprivate mutating func assign(_ length: Int) {
        if rows.count == 1 {
            strip.estimate = nil
            rows[0].info.minutes = length
        } else {
            strip.estimate = length
        }
    }
}

// Day editing routes through the same validation and timeline writer as the
// Stripboard. A discontinuity splits a strip; an explicit allocation is
// required before an aggregate estimate may become separate durations.
struct SplitAllocation: Error {
    var blocks: [WorkBlock]
}
extension Book {
    mutating func resequence(
        _ dayID: UUID, rows ids: [UUID], allocations: [UUID: Int] = [:], remove: Set<UUID> = []
    ) throws {
        guard let day = drafts.first(where: { $0.id == dayID && $0.kind == .plan }) else {
            throw Problem("拍摄日已变更。")
        }
        var ledger = WorkOrder(self, day.owner)
        let byID = Dictionary(day.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard ids.count == Set(ids).count, Set(ids).isDisjoint(with: remove),
            Set(ids).union(remove) == Set(byID.keys)
        else { throw Problem("明细有变动，请重新核对。") }
        for (i, row) in day.items.enumerated() {
            if row.info.locked && (i >= ids.count || ids[i] != row.id) { throw Problem("此操作会移动锁定时段，请先解锁。") }
            if row.info.status == "已完成" && remove.contains(row.id) { throw Problem("已完成的记录保留在原日。") }
        }
        let blocks = ledger.groups[dayID] ?? []
        let byStrip = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var segments = [[Item]]()
        var hits = [UUID: Int]()
        for id in ids {
            guard let row = byID[id] else { throw Problem("排拍记录已移除。") }
            if segments.last?.last?.stripID == row.stripID {
                let last = segments.count - 1
                segments[last].append(row)
            } else {
                segments.append([row])
                hits[row.stripID, default: 0] += 1
            }
        }
        let split = blocks.filter { block in
            if block.strip.estimate == nil || block.rows.count < 2 { return false }
            return (hits[block.id] ?? 0) > 1
                || (hits[block.id] != nil && block.rows.contains { remove.contains($0.id) })
        }
        if !split.isEmpty && allocations.isEmpty { throw SplitAllocation(blocks: split) }
        for block in split {
            let lengths = block.activeRows.compactMap { ShootClock.duration(allocations[$0.id]) }
            guard lengths.count == block.activeRows.count, lengths.reduce(0, +) == block.strip.estimate else {
                throw Problem("请给每条有效明细分配分钟数，合计应等于整条估算。")
            }
        }
        var seen = Set<UUID>()
        let divided = Set(split.map(\.id))
        var ordered: [WorkBlock] = []
        for segment in segments {
            guard let key = segment.first?.stripID, var block = byStrip[key] else { throw Problem("拍摄条标识无效。") }
            if !seen.insert(key).inserted { block.strip.id = UUID() }
            block.rows = segment
            if divided.contains(key) { block.strip.estimate = nil }
            for j in block.rows.indices {
                block.rows[j].info.stripID = block.id
                if divided.contains(key) { block.rows[j].info.minutes = allocations[block.rows[j].id] }
            }
            ordered.append(block)
        }
        ledger.groups[dayID] = ordered
        ledger.touched.insert(dayID)
        try ledger.save(&self)
    }
    mutating func moveRows(_ dayID: UUID, ids: Set<UUID>, before: UUID?, allocations: [UUID: Int] = [:]) throws
    {
        guard let day = drafts.first(where: { $0.id == dayID && $0.kind == .plan }),
            !ids.isEmpty, before.map(ids.contains) != true
        else { throw Problem("无效的插入位置。") }
        let moving = day.items.map(\.id).filter(ids.contains)
        var remaining = day.items.map(\.id).filter { !ids.contains($0) }
        guard moving.count == ids.count, before == nil || remaining.contains(where: { $0 == before }) else {
            throw Problem("安排已变化，请重选。")
        }
        remaining.insert(contentsOf: moving, at: remaining.firstIndex { $0 == before } ?? remaining.count)
        if remaining != day.items.map(\.id) { try resequence(dayID, rows: remaining, allocations: allocations) }
    }
    mutating func insertWork(
        _ dayID: UUID, title: String, minutes: Int?, before: UUID?, allocations: [UUID: Int] = [:]
    ) throws {
        guard let d = drafts.first(where: { $0.id == dayID && $0.kind == .plan }) else {
            throw Problem("拍摄日已变动。")
        }
        var next = self
        let sid = try next.addWork(d.owner, title: title, minutes: minutes, to: dayID)
        if let i = next.drafts.firstIndex(where: { $0.id == dayID }),
            let row = next.drafts[i].items.first(where: { $0.stripID == sid })
        {
            try next.moveRows(dayID, ids: [row.id], before: before, allocations: allocations)
            next.drafts[i].state.focus = row.id
        }
        self = next
    }
    mutating func setDetailMinutes(_ dayID: UUID, id: UUID, minutes: Int?, allocations: [UUID: Int] = [:])
        throws
    {
        guard let d = drafts.first(where: { $0.id == dayID && $0.kind == .plan }),
            let block = blocks(d.owner, day: dayID).first(where: { $0.rows.contains { $0.id == id } }),
            ShootClock.duration(minutes) == minutes
        else { throw Problem("请输入 1–1440 分钟，或留空。") }
        let split = block.rows.count > 1 && block.strip.estimate != nil
        if split {
            if allocations.isEmpty { throw SplitAllocation(blocks: [block]) }
            let lengths = block.activeRows.compactMap { ShootClock.duration(allocations[$0.id]) }
            guard lengths.count == block.activeRows.count, lengths.reduce(0, +) == block.strip.estimate else {
                throw Problem("请先完整分配整条用时。")
            }
        }
        try editStrips(d.owner, ids: [block.id]) { metadata, rows in
            metadata.estimate = nil
            for j in rows.indices where rows[j].id == id || split {
                rows[j].info.minutes = split ? allocations[rows[j].id] : minutes
                if rows[j].info.calculated != true, let start = rows[j].manualRange?.lowerBound {
                    rows[j].time = ShootClock.format(start)
                }
            }
        }
    }
}

extension Book {
    mutating func repeatRow(_ id: UUID, from dayID: UUID, to day: UUID) throws {
        guard let source = drafts.first(where: { $0.id == dayID && $0.kind == .plan }),
            let block = blocks(source.owner, day: dayID).first(where: { $0.rows.contains { $0.id == id } }),
            var row = block.rows.first(where: { $0.id == id })
        else { throw Problem("原排拍已变动。") }
        try validateProduction(source.owner, rows: [row], scenes: Set([block.strip.scene].compactMap { $0 }))
        if block.rows.count == 1 {
            try repeatStrips(source.owner, ids: [block.id], to: day)
            return
        }
        var order = WorkOrder(self, source.owner)
        var strip = block.strip
        strip.id = UUID()
        strip.title =
            row.source.flatMap { ref in
                group(.shots, source.owner).flatMap(\.items).first { $0.id == ref }?.text
            } ?? row.text
        strip.estimate = nil
        row.id = UUID()
        row.info.stripID = strip.id
        row.info.status = "待拍"
        row.info.locked = false
        row.info.accepted = false
        row.info.overlapKeys = nil
        row.info.minutes = row.detailMinutes
        row.info.calculated = nil
        row.time = ""
        row.note = ""
        if day != dayID, let setup = row.info.setup {
            guard var copy = source.state.setups.first(where: { $0.id == setup }) else {
                throw Problem("原布置缺失，请先解除关联。")
            }
            copy.id = UUID()
            order.setups[day, default: []].append(copy)
            row.info.setup = copy.id
        }
        try order.put([WorkBlock(strip: strip, rows: [row], day: day)], into: day)
        try order.save(&self)
    }
}

extension Book {
    // Expand a placeholder only at the operator's request. Keep the first
    // execution ID (and therefore its notice diff), setup and overall time.
    mutating func expandScene(_ owner: UUID?, block id: UUID, shots ids: [UUID]) throws {
        var order = WorkOrder(self, owner)
        guard var block = try order.selected([id]).first, let scene = block.strip.scene,
            block.rows.count == 1, var original = block.rows.first, original.source == nil,
            original.info.detachedShot != true,
            !block.completed, !block.locked, original.info.status != "取消",
            let index = order.groups[block.day]?.firstIndex(where: { $0.id == id })
        else {
            throw Problem("仅能细化未锁定、尚未完成的有效整场安排。")
        }
        let sources = boards(owner)
        let requested = Set(ids)
        let shots = sources.flatMap(\.items).filter {
            requested.contains($0.id) && $0.info.scene == scene && $0.info.omitted != true
        }
        guard !shots.isEmpty, shots.count == requested.count,
            sources.contains(where: { $0.state.scenes.contains { $0.id == scene && $0.omitted != true } })
        else {
            throw Problem("请重新核对场次以及补入的镜头。")
        }
        let covered = Set(order.all.flatMap(\.activeRows).compactMap(\.source))
        guard requested.isDisjoint(with: covered) else { throw Problem("已存在这些镜头的工作条，请先核对安排。") }
        if block.strip.estimate == nil { block.strip.estimate = original.detailMinutes }
        original.info.minutes = nil
        if original.text == block.strip.title { original.text = "" }
        block.rows = shots.enumerated().map { offset, shot in
            var row = original
            if offset > 0 {
                row.id = UUID()
                row.time = ""
                row.info.calculated = nil
                row.info.status = "待拍"
                row.note = ""
                row.text = ""
            }
            row.info.stripID = block.id
            row.info.snapshot = shotName(shot.id)
            row.source = shot.id
            return row
        }
        order.groups[block.day]?[index] = block
        order.touched.insert(block.day)
        try order.save(&self)
    }
}
