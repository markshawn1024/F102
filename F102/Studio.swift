import SwiftUI
import UniformTypeIdentifiers

enum SectionID: String, CaseIterable, Codable {
    case writing = "创作"
    case board = "分镜"
    case day = "拍摄日"
    case media = "素材"
    var symbol: String {
        switch self {
        case .writing: "text.alignleft"
        case .board: "rectangle.split.3x1"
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
struct Item: Codable, Identifiable {
    var id = UUID()
    var text = "", image = "", size = "", motion = "", note = "", time = "", place = ""
    var source: UUID?
    var diagrams: [String] = []
    var alternatives: [String] = []
}
struct Draft: Identifiable, Codable {
    var id = UUID()
    var kind: Kind
    var title = "", project = "", date = "", meeting = "", address = "", contact = "", phone = "",
        schedule = "", notes = ""
    var items: [Item] = []
    var label: String { title.isEmpty ? "未命名" + kind.rawValue : title }
}
struct Book: Codable {
    var drafts: [Draft] = []
    var selected: UUID?
    var tab: SectionID = .day
    var current: Int? { drafts.firstIndex { $0.id == selected && $0.kind.tab == tab } }
    var shots: [Item] { drafts.filter { $0.kind == .shots }.flatMap(\.items) }
    func shotName(_ id: UUID?) -> String {
        for draft in drafts where draft.kind == .shots {
            if let index = draft.items.firstIndex(where: { $0.id == id }) {
                return "\(draft.label) · \(index+1)  \(draft.items[index].text)"
            }
        }
        return ""
    }
    func event(_ row: Item) -> String {
        row.source == nil
            ? row.text : [shotName(row.source), row.text].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    mutating func open(_ draft: Draft) {
        tab = draft.kind.tab
        selected = draft.id
    }
    mutating func add(_ draft: Draft) {
        drafts.insert(draft, at: 0)
        open(draft)
    }
    mutating func snapshot(_ draft: Draft) {
        let lines = draft.items.map {
            [$0.time, $0.place, event($0), $0.note].filter { !$0.isEmpty }.joined(separator: "　")
        }
        add(
            Draft(
                kind: .call, title: draft.label + " · 通告", project: draft.project, date: draft.date,
                schedule: lines.joined(separator: "\n")))
    }
    mutating func removeShot(_ id: UUID) {
        let label = shotName(id)
        for i in drafts.indices where drafts[i].kind == .plan {
            for j in drafts[i].items.indices where drafts[i].items[j].source == id {
                drafts[i].items[j].source = nil
                drafts[i].items[j].text = label + " " + drafts[i].items[j].text
            }
        }
        for i in drafts.indices where drafts[i].kind == .shots { drafts[i].items.removeAll { $0.id == id } }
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
    static let base: URL = {
        if isTest { return FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
        if let root = ProcessInfo.processInfo.environment["F102_HOME"] { return URL(fileURLWithPath: root) }
        return URL.applicationSupportDirectory.appendingPathComponent("F102")
    }()
}
@MainActor final class Studio: ObservableObject {
    let root: URL
    var storage: URL { root.appendingPathComponent("drafts.json") }
    @Published var book = Book() { didSet { scheduleSave() } }
    @Published var error: String?
    @Published var locked = false
    @Published var dirty = false
    var checkOutput: ((URL) throws -> Void)?
    var pending: Task<Void, Never>?
    init(root: URL = Paths.base) {
        self.root = root
        load()
    }
    func load() {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: storage.path) {
                book = try JSONDecoder().decode(Book.self, from: Data(contentsOf: storage))
            }
            locked = false
            dirty = false
        } catch {
            locked = true
            self.error = "资料库读取失败，已停止写入。\n" + error.localizedDescription
        }
    }
    func scheduleSave() {
        dirty = true
        pending?.cancel()
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
                self?.save()
            } catch {}
        }
    }
    @discardableResult func save() -> Bool {
        guard !locked, dirty else { return true }
        do {
            try JSONEncoder().encode(book).write(to: storage, options: .atomic)
            dirty = false
            return true
        } catch {
            self.error = "未能保存，请检查目录权限和可用空间，按 ⌘S 重试。\n" + error.localizedDescription
            return false
        }
    }
    func add(_ kind: Kind) { book.add(Draft(kind: kind, items: kind == .text ? [Item()] : [])) }
    func url(_ image: String) -> URL { root.appendingPathComponent("Images").appendingPathComponent(image) }
    func copyImage(_ file: URL) throws -> String {
        guard ["jpg", "jpeg", "png"].contains(file.pathExtension.lowercased()), NSImage(contentsOf: file) != nil
        else { throw Problem("请使用可读取的 PNG 或 JPEG 图片") }
        let name = UUID().uuidString + "." + file.pathExtension
        try FileManager.default.createDirectory(
            at: url(name).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: url(name))
        return name
    }
}
