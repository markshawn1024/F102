import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Library: ObservableObject {
    var db: IndexDB?
    @Published var catalog = Catalog() {
        didSet {
            if !loading {
                catalogDirty = true
                commit()
            }
        }
    }
    @Published var files: [UUID: Media] = [:]
    @Published var error: String?
    @Published var progress = ""
    @Published var scanning = false
    @Published var filter = Rule()
    @Published var selection: Set<UUID> = []
    @Published var locked = false
    @Published var undoFiles: [Media] = []
    @Published var undoLinks: Shoot?
    var scanJob: Task<Void, Never>?
    var pending: Set<UUID> = []
    var loading = true
    var catalogDirty = false
    init(_ path: URL = Paths.base, deferred: Bool = false) {
        if !deferred { openIndex(path) }
    }
    func openIndex(_ path: URL) {
        guard db == nil, !locked else { return }
        do {
            let db = try IndexDB(path)
            let library = try db.all("catalog", Catalog.self).first ?? Catalog()
            guard library.reels.indices.contains(library.reel) else { throw Problem("清单索引损坏") }
            catalog = library
            for m in try db.all("media", Media.self) { files[m.id] = m }
            self.db = db
            loading = false
            if let last = catalog.last { selection = [last] }
        } catch {
            locked = true
            self.error = "读取失败，已锁定索引 · " + error.localizedDescription
        }
    }
    var members: [Media] {
        let roots = Set(catalog.roots.filter(\.active).map(\.id))
        return files.values.filter { roots.contains($0.root) && $0.cardRole != .preview }.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }
    var results: [Media] { members.filter { filter.matches($0) } }
    var selected: Media? { catalog.last.flatMap { files[$0] } }
    @discardableResult func commit() -> Bool {
        guard !loading, let db else { return !locked }
        do {
            try db.transaction {
                if catalogDirty { try db.put(catalog, "catalog") }
                for id in pending { if let file = files[id] { try db.put(file, "media", id.uuidString) } }
            }
            catalogDirty = false
            pending.removeAll()
            return true
        } catch {
            self.error = error.localizedDescription + "。保留了编辑，按 ⌘S 重试。"
            return false
        }
    }
    func update(_ values: [Media]) {
        guard !locked, !values.isEmpty else { return }
        for m in values {
            files[m.id] = m
            pending.insert(m.id)
        }
        commit()
    }
    func undoBatch() {
        update(
            undoFiles.compactMap { old in
                guard var m = files[old.id] else { return nil }
                m.scene = old.scene
                m.tags = old.tags
                return m
            })
        undoFiles = []
    }
    func batch(_ tags: String, _ scene: String) {
        undoFiles = selection.compactMap { files[$0] }
        update(
            undoFiles.map { m in
                var copy = m
                if !scene.isEmpty { copy.scene = scene }
                if !tags.isEmpty {
                    copy.tags = Set(terms(m.tags) + terms(tags)).sorted().joined(separator: " ")
                }
                return copy
            })
    }
    func associate(_ shoot: Shoot, _ ids: Set<UUID>) {
        guard let i = catalog.records.firstIndex(where: { $0.id == shoot.id }),
            ids.allSatisfy({ files[$0] != nil })
        else { return }
        undoLinks = catalog.records[i]
        catalog.records[i].links = ids
    }
    func choose(_ ids: Set<UUID>) {
        let added = ids.subtracting(selection)
        selection = ids
        let focus = added.first ?? ids.first
        if catalog.last != focus {
            var next = catalog
            next.lastChoice = nil
            next.last = focus
            catalog = next
        }
    }
    func start(_ url: URL, as previous: Source? = nil) {
        guard !scanning, !locked else { return }
        var source = Source(url)
        if let old = previous {
            if old.path != source.path {
                let items = files.values.filter { $0.root == old.id }
                guard !items.isEmpty,
                    items.allSatisfy({ m in
                        var copy = m
                        copy.path = source.url.appendingPathComponent(m.relative).path
                        return copy.verify() == .ready
                    })
                else {
                    error = "所选目录和历史文件身份不符，未重连。可作为新来源打开。"
                    return
                }
                update(
                    items.map { m in
                        var copy = m
                        copy.path = source.url.appendingPathComponent(m.relative).path
                        return copy
                    })
            }
            source.id = old.id
        } else if let same = catalog.roots.first(where: { $0.path == source.path }) {
            source.id = same.id
        }
        catalog.roots.removeAll { $0.id == source.id }
        catalog.roots.insert(source, at: 0)
        scanning = true
        progress = "正在扫描…"
        let existing = files.values.filter { $0.root == source.id }
        scanJob = Task {
            do {
                try await scan(source, existing)
                progress = "已扫描 · \(members.count) 个文件"
            } catch is CancellationError { progress = "已暂停 · 再次扫描可继续" } catch {
                self.error = error.localizedDescription
                progress = "请重新选择来源"
            }
            scanning = false
        }
    }
    nonisolated func scan(_ source: Source, _ existing: [Media]) async throws {
        guard let folder = source.resolve(),
            let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else {
            await refresh()
            throw Problem("目录离线或没有读取权限")
        }
        var old = Dictionary(uniqueKeysWithValues: existing.map { ($0.relative, $0) })
        var n = 0
        var buffer: [Media] = []
        var last = Date()
        while let url = walker.nextObject() as? URL {
            try Task.checkCancellation()
            guard
                ["mp4", "mov", "m4v", "jpg", "jpeg", "png", "heif", "heic", "arw"].contains(
                    url.pathExtension.lowercased()),
                let flags = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                flags.isRegularFile == true, flags.isSymbolicLink != true,
                let stamp = try? Stamp(url)
            else { continue }
            // The enumerator may canonicalize /var to /private/var even when the input URL does not.
            let relative = url.pathComponents.suffix(walker.level).joined(separator: "/")
            let preview = Media.cameraThumbnail(url, depth: walker.level)
            var previous = old.removeValue(forKey: relative)
            if previous == nil, url.pathComponents.count != folder.pathComponents.count + walker.level {
                let legacy = url.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
                if old[legacy]?.path == url.path { previous = old.removeValue(forKey: legacy) }
            }
            if preview && previous == nil { continue }
            n += 1
            if let m = previous {
                let state: Availability = stamp == m.stamp ? .ready : .conflict
                if state == .ready && (m.cardRole == nil || (m.cardRole == .preview) != preview) {
                    let photo = m.cardRole == nil && !m.video && !preview ? await Probe.metadata(m) : nil
                    try Task.checkCancellation()
                    await refreshCard(m.id, preview: preview, photo: photo)
                } else if state != m.status { await status(m.id, state) }
            } else {
                var m = Media(root: source.id, path: url.path, relative: relative, stamp: stamp)
                m.batch()
                m.tech = await Probe.metadata(m)
                m.indexCard(preview: false)
                try Task.checkCancellation()
                buffer.append(m)
                if n == 1 || buffer.count >= 64 || Date().timeIntervalSince(last) > 0.25 {
                    await update(buffer)
                    buffer.removeAll(keepingCapacity: true)
                    last = Date()
                }
            }
            if n % 10 == 0 || n == 1 { await count(n) }
        }
        try Task.checkCancellation()
        await update(buffer)
        await applyStatus(old.values.map { ($0.id, .lost) })
    }
    private func refreshCard(_ id: UUID, preview: Bool, photo: Tech?) {
        // Merge into the live row, preserving changes made while the scan was in progress.
        guard var m = files[id] else { return }
        m.status = .ready
        if let photo, photo.issue.isEmpty { m.tech = photo }
        var hide = preview
        if preview {
            var defaults = m
            defaults.project = ""
            defaults.person = ""
            defaults.date = ""
            defaults.batch()
            let annotated = !m.name.isEmpty || !m.tags.isEmpty || !m.note.isEmpty || !m.camera.isEmpty
                || !m.scene.isEmpty || m.pick != "未评" || m.rating != 0 || m.project != defaults.project
                || m.person != defaults.person || m.date != defaults.date
            hide = !annotated && !catalog.records.contains { $0.links.contains(id) }
                && !catalog.points.contains { $0.media == id }
        }
        m.indexCard(preview: hide)
        if hide && (selection.contains(id) || catalog.last == id) { choose(selection.subtracting([id])) }
        update([m])
    }
    func count(_ n: Int) { progress = "已检查 \(n) 个文件" }
    func status(_ id: UUID, _ status: Availability) {
        if var m = files[id], m.status != status {
            m.status = status
            update([m])
        }
    }
    func refresh() async {
        let values = Array(files.values)
        let statuses = await Task.detached { values.map { ($0.id, $0.verify()) } }.value
        applyStatus(statuses)
    }
    func applyStatus(_ states: [(UUID, Availability)]) {
        update(
            states.compactMap { id, state in
                guard var m = files[id], m.status != state else { return nil }
                m.status = state
                return m
            })
    }
    func selectFolder(_ old: Source? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { start(url, as: old) }
    }
    func remove(_ source: Source) {
        if let i = catalog.roots.firstIndex(where: { $0.id == source.id }) { catalog.roots[i].active = false }
        if selected?.root == source.id { choose([]) }
    }
    func addChoice(_ file: Media, _ a: CMTime, _ b: CMTime, include: Bool) throws {
        try saveChoice(file, a, b, name: "", replacing: nil, include: include)
    }
    func nextChoiceName(_ file: Media) -> String {
        let names = Set(catalog.choices.filter { $0.media == file.id }.map(\.name))
        let prefix = (file.name.isEmpty ? file.url.deletingPathExtension().lastPathComponent : file.name) + " · "
        var number = names.count + 1
        while names.contains(prefix + String(format: "%02d", number)) { number += 1 }
        return prefix + String(format: "%02d", number)
    }
    @discardableResult
    func saveChoice(_ file: Media, _ a: CMTime, _ b: CMTime, name: String, replacing id: UUID?, include: Bool)
        throws -> Choice
    {
        guard !locked, let current = files[file.id], current.stamp == file.stamp, current.video,
            current.status == .ready, current.verify() == .ready
        else { throw Problem("原片离线或身份变化，请重新核对后保存选段") }
        var choice = try Choice(current, a, b)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = catalog
        if let id {
            guard let i = next.choices.firstIndex(where: { $0.id == id && $0.media == file.id }) else {
                throw Problem("找不到要更新的选段，请重新选择")
            }
            next.choices[i].start = choice.start
            next.choices[i].end = choice.end
            if !title.isEmpty { next.choices[i].name = title }
            choice = next.choices[i]
        } else {
            choice.name = title.isEmpty ? nextChoiceName(current) : title
            next.choices.append(choice)
        }
        next.lastChoice = choice.id
        if include && !next.reels[next.reel].order.contains(choice.id) {
            next.reels[next.reel].order.append(choice.id)
        }
        catalog = next
        return choice
    }
    func append(_ ids: [UUID]) {
        let index = catalog.reel
        catalog.reels[index].order += ids
    }
    func fromResults() {
        var next = catalog
        for file in results where file.video {
            guard let end = file.tech.duration?.cm, var c = try? Choice(file, .zero, end) else { continue }
            c.name = file.label
            next.choices.append(c)
            next.reels[next.reel].order.append(c.id)
        }
        catalog = next
    }
    func safeDestination(_ url: URL) throws {
        let path = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(
            url.lastPathComponent
        ).resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        guard
            !catalog.roots.contains(where: {
                $0.path == "/" || path == $0.path.lowercased() || path.hasPrefix($0.path.lowercased() + "/")
            })
        else { throw Problem("请选择原片目录以外的导出位置") }
    }
    func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "精选.csv"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try safeDestination(dest)
            try CSV.reel(catalog.ordered, files).write(to: dest, atomically: true, encoding: .utf8)
        } catch { self.error = error.localizedDescription }
    }
}
enum CSV {
    static func encode(_ rows: [[String]]) -> String {
        "\u{feff}"
            + rows.map {
                $0.map { cell in
                    let clean = cell.trimmingCharacters(in: .whitespacesAndNewlines)
                    let prefix =
                        clean.first.map { "=+-@".contains($0) } == true || cell.hasPrefix("\t") ? "'" : ""
                    return "\"" + prefix + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }.joined(separator: ",")
            }.joined(separator: "\r\n") + "\r\n"
    }
    static func reel(_ choices: [Choice], _ files: [UUID: Media]) -> String {
        var rows = [
            [
                "顺序", "素材 ID", "选段 ID", "源路径", "真实文件名", "日期", "摄影师", "机位", "场景", "入点", "入点时间基", "出点（不含）",
                "出点时间基", "选段标签", "选段备注", "状态", "显示名", "选段名", "星级", "文件标签", "文件备注", "源起始码", "帧时长",
            ]
        ]
        for (i, c) in choices.enumerated() {
            guard let m = files[c.media] else { continue }
            rows.append([
                "\(i+1)", m.id.uuidString, c.id.uuidString, m.path, m.file, m.date, m.person, m.camera, m.scene,
                "\(c.start.value)", "1/\(c.start.scale)", "\(c.end.value)", "1/\(c.end.scale)", c.tags, c.note,
                m.verify().rawValue, m.label, c.name, "\(c.rating)", m.tags, m.note,
                m.tech.sourceFrame == nil ? "相对" : m.tech.timecode(0), m.tech.frame?.string ?? "",
            ])
        }
        return encode(rows)
    }
}
