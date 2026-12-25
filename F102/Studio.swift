import SwiftUI
import UniformTypeIdentifiers

enum SectionID: String, CaseIterable, Codable {
    case writing = "创作"
    case board = "分镜"
    case day = "拍摄日"
    case media = "素材"
    var symbol: String {
        switch self {
        case .writing: "pencil.tip"
        case .board: "photo"
        case .day: "calendar"
        case .media: "film"
        }
    }
}
enum Kind: String, Codable {
    case text = "创作稿"
    case shots = "分镜表"
    case plan = "拍摄计划"
    case call = "通告单"
    var tab: SectionID {
        switch self {
        case .text: .writing
        case .shots: .board
        default: .day
        }
    }
}
struct Item: Codable, Identifiable, Equatable {
    var id = UUID()
    var text = "", image = "", size = "", motion = "", note = "", time = "", place = ""
    var source: UUID?
    var diagrams: [String] = []
    var alternatives: [String] = []
    var detail: Details?
}
struct Draft: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: Kind
    var title = "", project = "", date = "", meeting = "", address = "", contact = "", phone = "",
        schedule = "", notes = ""
    var items: [Item] = []
    var extra: DraftState?
    var label: String { title.isEmpty ? "未命名" + kind.rawValue : title }
}
struct Book: Codable {
    var drafts: [Draft] = []
    var selected: UUID?
    var tab: SectionID = .day
    var version: Int?
    var preferences: Preferences?
    var current: Int? { drafts.firstIndex { $0.id == selected && $0.kind.tab == tab } }
    var shots: [Item] { drafts.filter { $0.kind == .shots }.flatMap(\.items) }
    func shotName(_ id: UUID?) -> String {
        for draft in drafts where draft.kind == .shots {
            if let index = draft.items.firstIndex(where: { $0.id == id }) {
                return "\(draft.label) · \(draft.number(draft.items[index]))  \(draft.items[index].text)"
            }
        }
        return ""
    }
    func event(_ row: Item) -> String {
        row.source == nil
            ? row.text
            : [shotName(row.source).isEmpty ? row.info.snapshot : shotName(row.source), row.text].filter {
                !$0.isEmpty
            }.joined(separator: " · ")
    }
    mutating func open(_ draft: Draft) {
        if let selected { prefs.last[memoryKey] = selected }
        if prefs.scope != "*", scopeID != draft.owner { prefs.scope = draft.owner?.uuidString ?? "-" }
        tab = draft.kind.tab
        selected = draft.id
        prefs.last[memoryKey] = draft.id
    }
    mutating func add(_ draft: Draft) {
        drafts.insert(draft, at: 0)
        open(draft)
    }
    mutating func snapshot(_ draft: Draft) {
        let lines = draft.items.map {
            [$0.time, $0.place, event($0)].filter { !$0.isEmpty }.joined(separator: "　")
        }
        add(
            Draft(
                kind: .call, title: draft.label + " · 通告", project: draft.project, date: draft.date,
                schedule: lines.joined(separator: "\n")))
    }
    mutating func removeShot(_ id: UUID) { removeShots([id]) }
    mutating func removeShots(_ ids: Set<UUID>) {
        // Resolve all display numbers before deleting the first shot.
        for i in drafts.indices where drafts[i].kind == .plan {
            for j in drafts[i].items.indices {
                let row = drafts[i].items[j]
                guard let id = row.source, ids.contains(id) else { continue }
                let label = event(row)
                drafts[i].items[j].text = label
                drafts[i].items[j].source = nil
            }
        }
        for i in drafts.indices where drafts[i].kind == .shots {
            drafts[i].items.removeAll { ids.contains($0.id) }
        }
    }
}

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
enum Paths {
    static let isTest =
        NSClassFromString("XCTestCase") != nil
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    static let isolatedBuild =
        Bundle.main.bundlePath.contains("/Build/Products/") || Bundle.main.bundlePath.contains("/Previews/")
        || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    static let base: URL = {
        if isTest { return FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
        if let root = ProcessInfo.processInfo.environment["F102_HOME"] { return URL(fileURLWithPath: root) }
        if isolatedBuild {
            return FileManager.default.temporaryDirectory.appendingPathComponent("F102-Development")
        }
        return URL.applicationSupportDirectory.appendingPathComponent("F102")
    }()
}
@MainActor final class Studio: ObservableObject {
    let root: URL
    private var lastSaved: Data?
    var archive = Archive()
    @Published var savedOutput: URL?
    var previewWindow: NSPanel?
    var storage: URL { root.appendingPathComponent("drafts.json") }
    @Published var book = Book() { didSet { scheduleSave() } }
    @Published var error: String?
    @Published var locked = false
    @Published var dirty = false
    @Published var loading = false
    private var revision = 0
    private var lastEdit: Date?
    private var explicitStep = false
    @Published var settings = false
    @Published var history: [Book] = []
    @Published var future: [Book] = []
    @Published var trail: [(UUID, UUID?)] = []
    func checkpoint() {
        if history.count >= 40 { history.removeFirst() }
        history.append(book)
        future.removeAll()
        explicitStep = true
        Task { @MainActor [weak self] in self?.explicitStep = false }
        lastEdit = nil
    }
    func undo() {
        guard let previous = history.popLast() else { return }
        future.append(book)
        book = previous
    }
    func redo() {
        guard let next = future.popLast() else { return }
        history.append(book)
        book = next
    }
    func jump(_ id: UUID, _ item: UUID?, remember: Bool = true) {
        guard let i = book.drafts.firstIndex(where: { $0.id == id }) else {
            error = "来源已删除，快照仍保留"
            return
        }
        if remember, let current = book.current {
            let d = book.drafts[current]
            trail.append((d.id, d.state.focus))
        }
        if let scene = book.drafts[i].items.first(where: { $0.id == item })?.info.scene,
            let j = book.drafts[i].state.scenes.firstIndex(where: { $0.id == scene })
        {
            book.drafts[i].state.scenes[j].collapsed = false
        }
        book.drafts[i].state.focus = item
        if book.drafts[i].kind == .plan || book.drafts[i].kind == .text {
            book.drafts[i].state.secondary = false
        }
        book.open(book.drafts[i])
    }
    func binding(_ d: Draft) -> Binding<Draft> {
        Binding(
            get: { self.book.drafts.first { $0.id == d.id } ?? d },
            set: { value in
                if let i = self.book.drafts.firstIndex(where: { $0.id == d.id }) {
                    if !self.explicitStep {
                        if self.lastEdit.map({ Date().timeIntervalSince($0) > 0.7 }) ?? true {
                            self.checkpoint()
                        }
                        self.lastEdit = Date()
                    }
                    self.book.drafts[i] = value
                }
            })
    }
    var checkOutput: ((URL) throws -> Void)?
    var pending: Task<Void, Never>?
    init(root: URL = Paths.base, background: Bool = false) {
        self.root = root
        if background { loadInBackground() } else { load() }
    }
    @Published var needsUpgrade = false
    func loadInBackground(allowUpgrade: Bool = false) {
        guard !loading else { return }
        loading = true
        needsUpgrade = false
        locked = true
        let url = storage
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    () throws -> (Book, Archive, Data?) in
                    var archive = Archive()
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard FileManager.default.fileExists(atPath: url.path) else {
                        return (Book(), archive, nil)
                    }
                    let value = try archive.read(url, allowUpgrade: allowUpgrade)
                    return (value, archive, try Data(contentsOf: url))
                }.value
                archive = result.1
                lastSaved = result.2
                book = result.0
                dirty = false
                locked = false
                error = nil
            } catch is Archive.UpgradeRequired {
                needsUpgrade = true
            } catch { self.error = "资料库读取失败，已停止写入。\n" + error.localizedDescription }
            loading = false
        }
    }
    func load() {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: storage.path) {
                book = try archive.read(storage)
            }
            lastSaved =
                FileManager.default.fileExists(atPath: storage.path) ? try Data(contentsOf: storage) : nil
            error = nil
            locked = false
            dirty = false
        } catch {
            locked = true
            self.error = "资料库读取失败，已停止写入。\n" + error.localizedDescription
        }
    }
    func scheduleSave() {
        guard !locked && !loading else { return }
        revision += 1
        dirty = true
        pending?.cancel()
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
                guard let self, self.dirty, !self.locked else { return }
                let target = self.revision
                let snapshot = self.book
                let writer = self.archive
                let data = try await Task.detached(priority: .utility) { try writer.encode(snapshot) }.value
                guard !Task.isCancelled, target == self.revision, self.dirty else { return }
                try self.persist(data)
            } catch is CancellationError {} catch {
                self?.error = "自动保存未完成，编辑已保留。\n" + error.localizedDescription
            }
        }
    }
    private func persist(_ bytes: Data) throws {
        let disk = FileManager.default.fileExists(atPath: storage.path) ? try Data(contentsOf: storage) : nil
        guard disk == lastSaved else { throw Problem("另一个版本已修改资料。当前编辑仍在内存中，请先备份并核对磁盘资料。") }
        try bytes.write(to: storage, options: .atomic)
        lastSaved = bytes
        dirty = false
    }
    @discardableResult func save() -> Bool {
        guard !locked, dirty else { return true }
        do {
            try persist(archive.encode(book))
            return true
        } catch {
            self.error = "未能保存，请检查目录权限和可用空间，按 ⌘S 重试。\n" + error.localizedDescription
            return false
        }
    }
    func add(_ kind: Kind) { book.create(kind, owner: book.scopeID, items: kind == .text ? [Item()] : []) }
    func url(_ image: String) -> URL {
        // Resolve the existing parent first. For a new file macOS may otherwise
        // retain /private/var in the child path while returning /var for its parent.
        let dir = root.appendingPathComponent("Images").resolvingSymlinksInPath()
        guard !image.isEmpty, !image.contains("/"), ![".", ".."].contains(image) else {
            return dir.appendingPathComponent(".missing")
        }
        let file = dir.appendingPathComponent(image)
        guard file.resolvingSymlinksInPath().deletingLastPathComponent().path == dir.path
        else { return dir.appendingPathComponent(".missing") }
        return file
    }
    func newImageURL(_ name: String) throws -> URL {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Images"), withIntermediateDirectories: true)
        let destination = url(name)
        guard destination.lastPathComponent == name, name != ".missing" else {
            throw Problem("无法确认画面保存位置，未写入文件。")
        }
        return destination
    }
    func copyImage(_ file: URL) throws -> String {
        guard ["jpg", "jpeg", "png"].contains(file.pathExtension.lowercased()), NSImage(contentsOf: file) != nil
        else { throw Problem("请使用可读取的 PNG 或 JPEG 图片") }
        let name = UUID().uuidString + "." + file.pathExtension
        try FileManager.default.copyItem(at: file, to: newImageURL(name))
        return name
    }
}
