import AVFoundation
import CoreImage
import Darwin
import SwiftUI
import UniformTypeIdentifiers

enum LUTInput: String, CaseIterable {
    case file = "按文件显示"
    case gamut3 = "S-Log3 / S-Gamut3"
    case cine = "S-Log3 / S-Gamut3.Cine"

    var cardName: String? {
        switch self {
        case .gamut3: return "SL3SG3tos709.cube"
        case .cine: return "SL3SG3Ctos709.cube"
        case .file: return nil
        }
    }
}

// Only accept the two known Sony profiles. No string from XML becomes a path.
private final class SonyRecording: NSObject, XMLParserDelegate {
    private var sony = false
    private var gamma = Set<String>(), primaries = Set<String>(), links = Set<String>()

    static func read(_ data: Data) -> (input: LUTInput, linked: Bool)? {
        guard let text = String(data: data, encoding: .utf8),
            !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY"), !text.contains("\0")
        else { return nil }
        let meta = SonyRecording()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = meta
        guard parser.parse(), meta.sony, meta.gamma == ["s-log3"], meta.primaries.count == 1 else { return nil }
        let input: LUTInput
        switch meta.primaries.first {
        case "s-gamut3": input = .gamut3
        case "s-gamut3.cine": input = .cine
        default: return nil
        }
        return (input, meta.links == [input.cardName?.lowercased() ?? ""])
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes a: [String: String]
    ) {
        switch name {
        case "Device": sony = a["manufacturer"]?.lowercased() == "sony"
        case "Item":
            let value = a["value"]?.lowercased() ?? ""
            if a["name"] == "CaptureGammaEquation" { gamma.insert(value) }
            if a["name"] == "CaptureColorPrimaries" { primaries.insert(value) }
        case "RelatedTo" where a["rel"]?.uppercased() == "LUT":
            links.insert(a["file"]?.lowercased() ?? "")
        default: break
        }
    }
}

private struct PreviewCube {
    let name: String
    let cube: Cube
    let id = UUID().uuidString
}

// Serialize decoding to avoid parsing a 33^3 table again for each clip during playback.
private actor CameraFiles {
    static let shared = CameraFiles()
    private var cached: (url: URL, stamp: Stamp, value: PreviewCube)?

    private func read(_ url: URL, under card: URL? = nil, limit: Int) throws -> Data {
        let badFile = Problem("LUT 文件不可读或过大")
        // System aliases such as /var can precede the card root. Do not follow
        // links from within the card or from the card directory itself.
        let fd: Int32
        let flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK
        if let card {
            let components = url.pathComponents
            guard components.starts(with: card.pathComponents) else { throw badFile }
            let relative = components.dropFirst(card.pathComponents.count)
            guard !relative.isEmpty, !relative.contains("..") else { throw badFile }
            let dir = Darwin.open(card.path, flags | O_DIRECTORY | O_NOFOLLOW)
            guard dir >= 0 else { throw badFile }
            defer { Darwin.close(dir) }
            fd = Darwin.openat(dir, relative.joined(separator: "/"), flags | O_NOFOLLOW_ANY)
        } else {
            fd = Darwin.open(url.path, flags | O_NOFOLLOW)
        }
        guard fd >= 0 else { throw badFile }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size <= limit,
            let data = try file.read(upToCount: limit + 1), data.count == info.st_size
        else { throw badFile }
        return data
    }

    func load(_ url: URL, under card: URL? = nil) throws -> PreviewCube {
        try Task.checkCancellation()
        guard url.pathExtension.lowercased() == "cube" else { throw Problem("请选择 .cube 文件") }
        let stamp = try Stamp(url)
        if let cached, cached.url == url, cached.stamp == stamp { return cached.value }
        let bytes = try read(url, under: card, limit: 128 * 1024 * 1024)
        guard let text = String(data: bytes, encoding: .utf8) else { throw Problem("无法读取 LUT 文本") }
        let result = PreviewCube(name: url.lastPathComponent, cube: try Cube(text))
        cached = (url, stamp, result)
        return result
    }

    func automatic(_ url: URL) -> (LUTInput, PreviewCube?, String) {
        let folder = url.deletingLastPathComponent()
        let card = folder.deletingLastPathComponent()
        let sidecar = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + "M01.XML")
        guard folder.lastPathComponent.uppercased() == "CLIP", card.lastPathComponent.uppercased() == "M4ROOT",
            !Task.isCancelled, let data = try? read(sidecar, under: card, limit: 2 * 1024 * 1024),
            let profile = SonyRecording.read(data)
        else { return (.file, nil, "") }
        guard profile.linked, let name = profile.input.cardName else {
            return (profile.input, nil, "没有匹配的相机 LUT")
        }
        let lut = card.appendingPathComponent("GENERAL/LUT").appendingPathComponent(name)
        guard let table = try? load(lut, under: card) else { return (profile.input, nil, "无法加载 " + name) }
        return (profile.input, table, "")
    }
}

@MainActor final class CameraLook: ObservableObject {
    private struct Settings {
        var input: LUTInput = .file
        var table: PreviewCube?
        var enabled = true
        var manual = false
        var message = ""
    }
    @Published private var state = Settings()
    @Published private(set) var pending = false
    private var current: Media?
    private var overrides: [UUID: Settings] = [:]
    private(set) var loading: Task<Void, Never>?
    var onChange: (() -> Void)?

    var input: LUTInput { state.input }
    var name: String? { state.table?.name }
    var message: String { state.message }
    var manual: Bool { state.manual }
    var active: Bool { state.enabled && state.table != nil }
    var token: String { active ? (state.table?.id ?? "") + input.rawValue : "original" }

    func reset() {
        loading?.cancel()
        loading = nil
        current = nil
        pending = false
        update(Settings())
    }

    private func update(_ value: Settings, remember: Bool = false) {
        let before = token
        state = value
        if remember, let id = current?.id { overrides[id] = value }
        if before != token { onChange?() }
    }

    func open(_ file: Media) {
        guard file.video, file.status == .ready else {
            reset()
            return
        }
        if current?.id == file.id && current?.path == file.path && current?.stamp == file.stamp { return }
        reset()
        current = file
        if let saved = overrides[file.id] {
            update(saved)
            return
        }
        pending = true
        loading = Task { [weak self] in
            let (input, table, reason) = await CameraFiles.shared.automatic(file.url)
            guard !Task.isCancelled, let self else { return }
            pending = false
            update(Settings(input: input, table: table, message: reason))
        }
    }

    func toggle() {
        guard name != nil else { return }
        var value = state
        value.enabled.toggle()
        update(value, remember: true)
    }

    func setInput(_ input: LUTInput) {
        guard manual else { return }
        var value = state
        value.input = input
        update(value, remember: true)
    }

    func automatic() {
        guard let file = current else { return }
        overrides.removeValue(forKey: file.id)
        reset()
        open(file)
    }

    func importCube() {
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: "cube") { panel.allowedContentTypes = [type] }
        panel.prompt = "导入 LUT"
        if panel.runModal() == .OK, let url = panel.url { loadManual(url) }
    }

    func loadManual(_ url: URL) {
        guard current != nil else { return }
        loading?.cancel()
        pending = true
        loading = Task { [weak self] in
            do {
                let cube = try await CameraFiles.shared.load(url)
                guard !Task.isCancelled, let self else { return }
                let profile = LUTInput.allCases.first {
                    $0.cardName?.lowercased() == cube.name.lowercased()
                }
                pending = false
                update(Settings(input: profile ?? input, table: cube, manual: true), remember: true)
            } catch {
                guard !Task.isCancelled, let self else { return }
                pending = false
                state.message = "导入失败 · " + error.localizedDescription
            }
        }
    }

    func composition(for asset: AVAsset) -> AVVideoComposition? {
        guard active, let cube = state.table?.cube else { return nil }
        // Sony camera cubes consume the encoded log values, not linear-light RGB.
        let context = input == .file ? Self.managed : Self.log
        return AVVideoComposition(
            asset: asset,
            applyingCIFiltersWithHandler: { request in
                request.finish(with: cube.apply(request.sourceImage), context: context)
            })
    }
    private static let managed = CIContext()
    private static let log = CIContext(options: [.workingColorSpace: NSNull()])
}

struct CameraLookBar: View {
    @ObservedObject var look: CameraLook
    var body: some View {
        HStack(spacing: 6) {
            if look.pending {
                ProgressView().controlSize(.small)
                Text("正在读取 LUT…")
            } else if look.name != nil {
                Toggle(isOn: Binding(get: { look.active }, set: { if $0 != look.active { look.toggle() } })) {
                    Text(look.active ? "已启用" : "原片")
                }.toggleStyle(.switch).fixedSize().help("切换原片与 LUT 预览")
                    .accessibilityLabel("LUT 预览")
            } else {
                Text("原片").fixedSize().foregroundStyle(.secondary)
            }
            if !look.pending {
                ViewThatFits(in: .horizontal) {
                    Text(status).fixedSize()
                    Text(look.message.isEmpty ? look.name ?? status : look.message)
                        .lineLimit(1).truncationMode(.middle)
                }
                .help(status)
                .foregroundStyle(look.message.isEmpty ? Color.secondary : Color.orange)
            }
            Spacer(minLength: 0)
            if look.name == nil && !look.pending {
                Button("导入 LUT…") { look.importCube() }.fixedSize()
            }
            Menu {
                Text(status)
                Divider()
                Button("根据相机记录自动匹配") { look.automatic() }
                Button("导入 LUT…") { look.importCube() }
                if look.manual {
                    Picker("输入", selection: Binding(get: { look.input }, set: { look.setInput($0) })) {
                        ForEach(LUTInput.allCases, id: \.self) { input in Text(input.rawValue).tag(input) }
                    }
                }
                Divider()
                Text("仅影响预览，原片与剪辑交接均不写入 LUT")
            } label: {
                Label("LUT", systemImage: "slider.horizontal.3")
            }.fixedSize().disabled(look.pending)
        }.font(.caption).controlSize(.small)
    }

    private var status: String {
        if !look.message.isEmpty { return look.input.rawValue + " · " + look.message }
        guard let name = look.name else { return "未加载 LUT" }
        let mode = look.manual ? "手动" : "相机"
        return mode + " · " + look.input.rawValue + " → " + name
    }
}
