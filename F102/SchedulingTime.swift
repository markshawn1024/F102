import Foundation

// Times refer to the shooting day, not to the civil date of the containing draft.
// An unqualified backwards interval must be disambiguated by the operator.
enum ShootClock {
    static func parse(_ value: String) -> Int? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = text.wholeMatch(of: /(次日|\+1)?\s*([01]?\d|2[0-3]):([0-5]\d)/),
            let h = Int(m.2), let n = Int(m.3)
        else { return nil }
        return (m.1 == nil ? 0 : 1440) + h * 60 + n
    }
    static func format(_ minutes: Int) -> String {
        let day = minutes / 1440
        let prefix = day == 0 ? "" : (day == 1 ? "次日" : "+\(day) ")
        return prefix + String(format: "%02d:%02d", (minutes % 1440) / 60, minutes % 60)
    }
    static func duration(_ value: Int?) -> Int? {
        guard let value, (1...1440).contains(value) else { return nil }
        return value
    }
}
extension Item {
    private var timeComponents: [String] {
        time.components(separatedBy: CharacterSet(charactersIn: "–—-至~～"))
    }
    var startMinute: Int? { timeComponents.first.flatMap(ShootClock.parse) }
    var manualRange: Range<Int>? {
        let parts = timeComponents
        guard parts.count == 2, let start = ShootClock.parse(parts[0]), var end = ShootClock.parse(parts[1])
        else { return nil }
        if start >= 1440 && end < 1440 { end += 1440 }
        return end > start ? start..<end : nil
    }
    var detailMinutes: Int? {
        if info.calculated != true, let range = manualRange { return range.count }
        return ShootClock.duration(info.minutes)
    }
    // A single point participates in conflict checks but contributes no implicit work.
    var interval: Range<Int>? {
        if let range = manualRange { return range }
        guard timeComponents.count == 1, let start = startMinute else { return nil }
        return start..<(start + (detailMinutes ?? 1))
    }
    var schedulingAnchor: Bool {
        info.locked || info.status == "已完成" || (!time.isEmpty && info.calculated != true)
    }
}

struct WorkBlock: Identifiable, Equatable {
    var strip: Strip
    var rows: [Item]
    var day: UUID?
    var id: UUID { strip.id }
    var activeRows: [Item] { rows.filter { $0.info.status != "取消" } }
    var minutes: Int? {
        let active = activeRows
        guard !active.isEmpty else { return 0 }
        if let estimate = ShootClock.duration(strip.estimate) { return estimate }
        let known = active.compactMap(\.detailMinutes)
        return known.isEmpty ? nil : known.reduce(0, +)
    }
    var unknown: Int {
        ShootClock.duration(strip.estimate) == nil ? activeRows.filter { $0.detailMinutes == nil }.count : 0
    }
    var locked: Bool { rows.contains { $0.info.locked } }
    var completed: Bool { rows.contains { $0.info.status == "已完成" } }
}

struct DayTiming {
    var minutes = 0, unknown = 0, occupied = 0, end = ""
    var ranges = [UUID: Range<Int>]()
    var writes = [UUID: String]()

    init(blocks: [WorkBlock], start: String?) {
        var cursor = start.flatMap(ShootClock.parse)
        var windows: [Range<Int>] = []
        var lastEnd: Int?
        for block in blocks {
            minutes += block.minutes ?? 0
            unknown += block.unknown
            let active = block.activeRows
            let estimate = ShootClock.duration(block.strip.estimate)
            for (i, row) in active.enumerated() {
                // A whole-strip estimate occupies one interval. Its children remain unallocated.
                if i > 0 && estimate != nil {
                    if let first = active.first { ranges[row.id] = ranges[first.id] }
                    if !row.schedulingAnchor { writes[row.id] = "" }
                    continue
                }
                if row.schedulingAnchor { cursor = row.interval?.lowerBound }
                guard let begin = cursor else {
                    if !row.schedulingAnchor { writes[row.id] = "" }
                    continue
                }
                guard let length = estimate ?? row.detailMinutes else {
                    if !row.schedulingAnchor { writes[row.id] = ShootClock.format(begin) }
                    ranges[row.id] = begin..<(begin + 1)
                    cursor = nil
                    continue
                }
                let finish = begin + length
                let range = begin..<finish
                windows.append(range)
                ranges[row.id] = range
                if !row.schedulingAnchor {
                    writes[row.id] = ShootClock.format(begin) + "–" + ShootClock.format(finish)
                }
                cursor = finish
                lastEnd = max(lastEnd ?? finish, finish)
            }
        }
        if cursor != nil, let finish = lastEnd { end = ShootClock.format(finish) }
        var high = 0
        for interval in windows.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            occupied += max(0, interval.upperBound - max(interval.lowerBound, high))
            high = max(high, interval.upperBound)
        }
    }
}

extension Book {
    func timing(_ owner: UUID?, day: UUID?) -> DayTiming {
        let start = drafts.first { $0.id == day && $0.kind == .plan && $0.owner == owner }?.state.startTime
        return DayTiming(blocks: blocks(owner, day: day), start: start)
    }
    func scheduleChanges(from old: Book, owner: UUID?) -> [String] {
        let prior = old.days(owner).flatMap(\.items) + old.production(owner).pending
        let previous = Dictionary(prior.map { ($0.id, $0.time) }, uniquingKeysWith: { first, _ in first })
        var changes: [String] = []
        let destinations: [(String, [Item])] =
            days(owner).map { (dayDisplay($0), $0.items) } + [("待排", production(owner).pending)]
        for (day, items) in destinations {
            for row in items {
                let original = previous[row.id] ?? ""
                guard row.time != original else { continue }
                let content = row.text.isEmpty ? row.info.snapshot : row.text
                changes.append(
                    "\(day) · \(content)　\(original.isEmpty ? "待定" : original) → \(row.time.isEmpty ? "待定" : row.time)"
                )
            }
        }
        return changes
    }

    mutating func calculateDay(_ id: UUID) throws {
        guard let i = drafts.firstIndex(where: { $0.id == id && $0.kind == .plan }) else {
            throw Problem("找不到拍摄日。")
        }
        let d = drafts[i]
        if let start = d.state.startTime, !start.isEmpty, ShootClock.parse(start) == nil {
            throw Problem("请按 08:30 的格式输入开工时间。")
        }
        let timeline = timing(d.owner, day: id)
        if timeline.ranges.values.contains(where: { $0.upperBound >= 2880 }) {
            throw Problem("排期超过次日 23:59，请另建拍摄日。")
        }
        for j in drafts[i].items.indices {
            if let time = timeline.writes[drafts[i].items[j].id] {
                drafts[i].items[j].time = time
                drafts[i].items[j].info.calculated = true
            }
        }
    }
}

struct DayConflict: Identifiable {
    let id: String
    let first: UUID, second: UUID
    let message: String
    let accepted: Bool
}

extension Book {
    func conflicts(_ day: Draft) -> [DayConflict] {
        let blocks = groupWork(day.items, strips: day.state.strips ?? [], day: day.id, owner: day.owner)
        let ranges = DayTiming(blocks: blocks, start: day.state.startTime).ranges
        let grouped = Set(blocks.filter { $0.strip.estimate != nil }.map(\.id))
        let entries: [(Item, Range<Int>)] = day.items.compactMap { row in
            guard row.info.status != "取消" else { return nil }
            let range = grouped.contains(row.stripID) ? ranges[row.id] : (row.interval ?? ranges[row.id])
            guard let range else { return nil }
            return (row, range)
        }.sorted { $0.1.lowerBound < $1.1.lowerBound }
        var active: [(Item, Range<Int>)] = []
        var result: [DayConflict] = []
        func fingerprint(_ row: Item, _ range: Range<Int>) -> String {
            let people = (row.info.personnel + row.info.photographers).map(\.uuidString).sorted()
            let camera = Vocabulary.tags(row.info.camera).sorted().joined(separator: "、")
            return [
                row.id.uuidString, String(range.lowerBound), String(range.upperBound), people.joined(), camera,
                row.info.locked ? "锁" : "",
            ].joined(separator: "/")
        }
        for (row, range) in entries {
            active.removeAll { $0.1.upperBound <= range.lowerBound }
            for (prev, last) in active {
                if prev.stripID == row.stripID && grouped.contains(row.stripID) { continue }
                let people = Set(row.info.personnel + row.info.photographers)
                let samePeople = !people.isDisjoint(with: prev.info.personnel + prev.info.photographers)
                let sameCamera = !Set(Vocabulary.tags(row.info.camera)).isDisjoint(
                    with: Vocabulary.tags(prev.info.camera))
                var labels: [String] = []
                if samePeople { labels.append("人员") }
                if sameCamera { labels.append("机号") }
                if row.info.locked || prev.info.locked { labels.append("锁定") }
                labels.append("时段重叠")
                let pair = [fingerprint(row, range), fingerprint(prev, last)].sorted().joined(separator: "|")
                let key = day.id.uuidString + "|" + day.date + "|" + pair
                let accepted =
                    row.info.overlapKeys?.contains(key) == true && prev.info.overlapKeys?.contains(key) == true
                let context = ShootClock.format(last.lowerBound) + " · " + ShootClock.format(range.lowerBound)
                result.append(
                    DayConflict(
                        id: key, first: prev.id, second: row.id,
                        message: labels.joined(separator: " ") + " · " + context, accepted: accepted))
            }
            active.append((row, range))
        }
        return result
    }
    mutating func acceptParallel(_ dayID: UUID, conflict: String, accept: Bool) throws {
        guard let i = drafts.firstIndex(where: { $0.kind == .plan && $0.id == dayID }),
            let match = conflicts(drafts[i]).first(where: { $0.id == conflict })
        else {
            throw Problem("时段或人员已变，请重新核对重叠。")
        }
        for j in drafts[i].items.indices where [match.first, match.second].contains(drafts[i].items[j].id) {
            var keys = drafts[i].items[j].info.overlapKeys ?? []
            keys.removeAll { $0 == conflict }
            if accept { keys.append(conflict) }
            drafts[i].items[j].info.overlapKeys = keys
        }
    }
    func issues(_ day: Draft) -> [(UUID, String)] {
        var result: [(UUID, String)] = []
        let blocks = groupWork(day.items, strips: day.state.strips ?? [], day: day.id, owner: day.owner)
        var lastTime = day.state.startTime.flatMap(ShootClock.parse)
        for block in blocks {
            for (offset, row) in block.activeRows.enumerated() {
                if row.place.isEmpty && row.info.location == nil { result.append((row.id, "地点待填")) }
                if row.text.isEmpty && row.source == nil { result.append((row.id, "事项待填")) }
                if offset > 0 && block.strip.estimate != nil && row.time.isEmpty { continue }
                if let stamp = row.startMinute {
                    if row.schedulingAnchor, stamp < 1440, let previous = lastTime, previous - stamp > 720 {
                        result.append((row.id, "手填时间早于前项，请核对是否应标为次日。"))
                    }
                    lastTime = stamp
                }
                if row.interval == nil {
                    let hint = row.startMinute == nil ? "时段待确认" : "请确认跨午夜时间，例如 23:30–次日00:20"
                    result.append((row.id, row.info.locked ? "已锁定 · " + hint : hint))
                } else if block.strip.estimate == nil && row.detailMinutes == nil {
                    result.append((row.id, "时长待定"))
                }
            }
        }
        for conflict in conflicts(day) where !conflict.accepted {
            result.append((conflict.second, conflict.message))
        }
        return result
    }
}
