import AVFoundation
import Foundation
import ImageIO
import SQLite3

// All index writes are individual SQLite rows. Source URLs are never write destinations.
final class IndexDB {
    private var db: OpaquePointer?
    init(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard sqlite3_open(folder.appendingPathComponent("index.sqlite").path, &db) == SQLITE_OK else {
            throw Problem("无法打开素材索引")
        }
        try run(
            "CREATE TABLE IF NOT EXISTS entry (kind TEXT, id TEXT, payload BLOB NOT NULL, PRIMARY KEY(kind,id))"
        )
    }
    deinit { sqlite3_close(db) }
    func run(_ sql: String, _ args: [String] = [], data: Data? = nil, read: ((Data) throws -> Void)? = nil)
        throws
    {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        func failure() -> Problem { Problem("素材索引 · " + String(cString: sqlite3_errmsg(db))) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw failure() }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, arg) in args.enumerated() { sqlite3_bind_text(stmt, Int32(i + 1), arg, -1, copy) }
        if let data {
            _ = data.withUnsafeBytes {
                sqlite3_bind_blob(stmt, Int32(args.count + 1), $0.baseAddress, Int32(data.count), copy)
            }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return
            case SQLITE_ROW:
                guard let bytes = sqlite3_column_blob(stmt, 0) else { throw failure() }
                try read?(Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0))))
            default: throw failure()
            }
        }
    }
    func put<T: Encodable>(_ value: T, _ key: String, _ id: String = "1") throws {
        try run("INSERT OR REPLACE INTO entry VALUES (?,?,?)", [key, id], data: JSONEncoder().encode(value))
    }
    func all<T: Decodable>(_ key: String, _ type: T.Type) throws -> [T] {
        var values: [T] = []
        try run("SELECT payload FROM entry WHERE kind=? ORDER BY rowid", [key]) {
            values.append(try JSONDecoder().decode(type, from: $0))
        }
        return values
    }
    func transaction(_ action: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try action()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }
}
struct Source: Codable, Identifiable {
    var id = UUID(), path: String, bookmark: Data?, volume: String?
    var active = true
    init(_ url: URL) {
        let url = url.standardizedFileURL.resolvingSymlinksInPath()
        path = url.path
        volume = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        bookmark = try? url.bookmarkData(
            options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    func resolve() -> URL? {
        var stale = false
        if let bookmark,
            let result = try? URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil,
                bookmarkDataIsStale: &stale), !stale, result.path == path
        {
            return result
        }
        return FileManager.default.isReadableFile(atPath: path) ? url : nil
    }
}
struct Stamp: Codable, Equatable {
    let bytes: Int64, modified: Date, inode: UInt64, volume: String?
    init(_ url: URL) throws {
        let a = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date,
            let no = a[.systemFileNumber] as? NSNumber
        else { throw Problem("无法核对原片身份") }
        bytes = size.int64Value
        modified = date
        inode = no.uint64Value
        volume = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }
}
struct Tick: Codable, Hashable {
    let value: Int64, scale: Int32
    init(_ time: CMTime) {
        value = time.value
        scale = time.timescale
    }
    var cm: CMTime { CMTime(value: value, timescale: scale) }
    var string: String { "\(value)/\(scale)" }
}
struct Tech: Codable {
    var width = 0, height = 0, details = "", created = ""
    var duration: Tick?, frame: Tick?, sourceFrame: Int64?, drop = false, variable = false, channels = 0, hz = 0
    var issue = ""
    // EXIF stores yyyy:MM:dd, AVFoundation dates are formatted as yyyyMMdd.
    var captureDay: String? {
        guard let prefix = created.split(separator: " ").first,
            prefix.wholeMatch(of: /(?:[0-9]{4}:[0-9]{2}:[0-9]{2}|[0-9]{8})/) != nil
        else { return nil }
        let day = prefix.filter { $0 != ":" }
        guard let year = Int(day.prefix(4)), year > 0,
            let month = Int(day.dropFirst(4).prefix(2)), let number = Int(day.suffix(2)),
            DateComponents(year: year, month: month, day: number).isValidDate(in: Calendar(identifier: .gregorian))
        else { return nil }
        return String(day)
    }
    func timecode(_ offset: Int64) -> String {
        guard let frame, frame.cm.seconds > 0 else { return "—" }
        let fps = Int64((1 / frame.cm.seconds).rounded())
        guard fps > 0 else { return "—" }
        var f = (sourceFrame ?? 0) + offset
        if drop && (fps == 30 || fps == 60) {
            let skipped = fps / 15
            let minute = fps * 60 - skipped
            let block = minute * 10 + skipped
            f += skipped * (9 * (f / block) + max(0, (f % block - skipped) / minute))
        }
        return String(
            format: "%02lld:%02lld:%02lld%@%02lld", f / fps / 3600, (f / fps / 60) % 60, (f / fps) % 60,
            drop ? ";" : ":", f % fps)
    }
    var origin: CMTime { CMTimeMultiplyByFloat64(frame?.cm ?? .zero, multiplier: Double(sourceFrame ?? 0)) }
}
enum Availability: String, Codable {
    case ready = "在线"
    case lost = "离线"
    case conflict = "身份待核对"
}
struct Media: Codable, Identifiable {
    var id = UUID()
    var root: UUID, path: String, relative: String, stamp: Stamp
    var status: Availability = .ready
    var project = "", date = "", person = "", camera = "", scene = "", tags = "", note = "", name = "",
        rating = 0, pick = "未评"
    var tech = Tech()
    // nil for older indexes. Keep pre-existing camera thumbnails and their edits recoverable.
    enum CardRole: String, Codable { case original, preview }
    var cardRole: CardRole?
    var url: URL { URL(fileURLWithPath: path) }
    var file: String { url.lastPathComponent }
    var label: String { name.isEmpty ? file : name }
    var video: Bool { ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) }
    static func cameraThumbnail(_ url: URL, depth: Int) -> Bool {
        // A direct scan of THMBNL is explicit. Never inspect a sibling outside the selected folder.
        guard depth >= 2, url.pathExtension.lowercased() == "jpg",
            let match = url.deletingPathExtension().lastPathComponent.wholeMatch(of: /([Cc][0-9]{4})[Tt][0-9]{2}/)
        else { return false }
        let parent = url.deletingLastPathComponent()
        let card = parent.deletingLastPathComponent()
        guard parent.lastPathComponent.uppercased() == "THMBNL", card.lastPathComponent.uppercased() == "M4ROOT"
        else { return false }
        let clips = card.appendingPathComponent("CLIP", isDirectory: true)
        guard (try? clips.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return false }
        let clip = clips.appendingPathComponent(String(match.1) + ".MP4")
        guard let flags = try? clip.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return flags.isRegularFile == true && flags.isSymbolicLink == false
    }
    mutating func indexCard(preview: Bool) {
        if cardRole == nil, date.isEmpty, !preview { date = tech.captureDay ?? "" }
        cardRole = preview ? .preview : .original
    }
    func verify() -> Availability {
        guard let current = try? Stamp(url), FileManager.default.isReadableFile(atPath: path) else {
            return .lost
        }
        return current == stamp ? .ready : .conflict
    }
    mutating func batch() {
        for part in url.deletingLastPathComponent().pathComponents.reversed() {
            if let m = part.wholeMatch(of: /^(.+)-([0-9]{8})-([^-]+)$/) {
                project = String(m.1)
                date = String(m.2)
                person = String(m.3)
                break
            }
        }
    }
}
struct Choice: Identifiable, Codable {
    var id = UUID()
    var media: UUID, start: Tick, end: Tick, name = "", rating = 0, tags = "", note = ""
    var length: CMTime { end.cm - start.cm }
    init(_ file: Media, _ a: CMTime, _ b: CMTime) throws {
        guard let full = file.tech.duration?.cm, a.isNumeric, b.isNumeric, a >= .zero, b > a, b <= full else {
            throw Problem("请选择有效范围，出点必须晚于入点且不超过原片")
        }
        media = file.id
        start = Tick(a)
        end = Tick(b)
    }
}
struct Point: Identifiable, Codable {
    var id = UUID()
    var media: UUID, time: Tick, text: String
}
struct Reel: Identifiable, Codable {
    var id = UUID(), title = "精选", order: [UUID] = []
}
func terms(_ text: String) -> [String] {
    text.components(separatedBy: CharacterSet(charactersIn: " ,，、\n")).filter { !$0.isEmpty }
}
struct Rule: Identifiable, Codable {
    var id = UUID(), title = "", query = "", values: [String: Set<String>] = [:]
    static let fields = ["日期", "摄影师", "机位", "场景", "类型", "星级", "评价", "标签", "状态"]
    static func facets(_ m: Media) -> [String: [String]] {
        [
            "日期": [m.date], "摄影师": [m.person], "机位": [m.camera], "场景": [m.scene], "类型": [m.video ? "视频" : "照片"],
            "星级": ["\(m.rating)"], "评价": [m.pick], "标签": terms(m.tags), "状态": [m.status.rawValue],
        ]
    }
    func matches(_ m: Media, _ choice: Choice? = nil) -> Bool {
        let f = Self.facets(m)
        for (k, v) in values where !v.isEmpty && v.isDisjoint(with: f[k] ?? []) { return false }
        let fields = [
            m.file, m.name, m.tags, m.note, m.date, m.project, m.person, m.camera, m.scene,
            choice?.name ?? "", choice?.tags ?? "", choice?.note ?? "",
        ]
        return query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
struct Shoot: Identifiable, Codable {
    var id = UUID(), date = "", time = "", person = "", camera = "", text = "", range = "", take = "",
        note = "", links: Set<UUID> = []
    static func split(_ raw: String) -> [Shoot] {
        raw.components(separatedBy: CharacterSet(charactersIn: "。\n")).filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }.map { s in
            var row = Shoot(text: s)
            if let m = s.firstMatch(of: /\d{1,2}:\d{2}/) { row.time = String(m.0) }
            if let m = s.firstMatch(of: /\b([A-Za-z]{2,})/) { row.person = String(m.1) }
            if let m = s.firstMatch(of: /[A-Za-z]\d{3,}(?:\s*(?:到|-|至)\s*[A-Za-z]?\d{3,})?/) {
                row.range = String(m.0)
            }
            if let m = s.firstMatch(of: /第[一二三四五六七八九十0-9]+遍/) { row.take = String(m.0) }
            return row
        }
    }
    func reasons(_ m: Media) -> (score: Int, reason: String) {
        var score = 0
        var r: [String] = []
        for (key, x, y) in [("摄影师", person, m.person), ("日期", date, m.date), ("机位", camera, m.camera)]
        where !x.isEmpty && !y.isEmpty {
            if x == y {
                score += 3
                r.append(key + "相符")
            } else {
                score -= 10
                r.append(key + "冲突")
            }
        }
        if !range.isEmpty {
            let parts = range.matches(of: /[0-9]+/).compactMap { Int($0.0) }
            let stem = m.url.deletingPathExtension().lastPathComponent
            if let n = stem.firstMatch(of: /[0-9]+$/).flatMap({ Int($0.0) }), let a = parts.first,
                let b = parts.last, n >= a && n <= b,
                stem.hasPrefix(String(range.prefix(while: { $0.isLetter })))
            {
                score += 4
                r.append("文件号相符")
            } else {
                score -= 6
                r.append("文件号冲突")
            }
        }
        if !time.isEmpty && !m.tech.created.isEmpty {
            if m.tech.created.contains(time) {
                score += 2
                r.append("拍摄时间相符")
            } else {
                r.append("拍摄时间待核对")
            }
        }
        r.append(m.relative)
        return (score, r.joined(separator: " · "))
    }
}
struct Catalog: Codable {
    var roots: [Source] = [], choices: [Choice] = [], points: [Point] = [], reels: [Reel] = [Reel()],
        rules: [Rule] = [], records: [Shoot] = []
    var raw = "", reel = 0, last: UUID?, lastChoice: UUID?
    var ordered: [Choice] { reels[reel].order.compactMap { id in choices.first { $0.id == id } } }
}
