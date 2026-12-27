import ImageIO
import Security
import SwiftUI

enum LocalSettings {
    static let isolated =
        Paths.isTest || Paths.isolatedBuild || ProcessInfo.processInfo.environment["F102_HOME"] != nil
    static let defaults: UserDefaults = {
        if !isolated { return .standard }
        if !Paths.isTest, CommandLine.arguments.contains("--isolated-trial") {
            let key = Paths.base.standardizedFileURL.path.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
            return UserDefaults(suiteName: "studio.markshawn.F102.trial." + String(key))!
        }
        return UserDefaults(suiteName: "studio.markshawn.F102.tests." + UUID().uuidString)!
    }()
}
struct Service: Codable, Equatable {
    var region = "", workspace = ""
    var text = "qwen3.7-plus", vision = "qwen3.7-plus", image = "qwen-image-2.1-turbo",
        detailed = "qwen-image-3.0-pro"
    static let regions = [
        "北京": "cn-beijing", "新加坡": "ap-southeast-1", "弗吉尼亚": "us-east-1", "法兰克福": "eu-central-1",
        "东京": "ap-northeast-1",
    ]
    static let models = ["qwen3.7-plus", "qwen4-max"]
    static let pictures = [
        "qwen-image-2.1-turbo", "qwen-image-2.1-pro", "qwen-image-3.0", "qwen-image-3.0-pro",
    ]
    static let preference = "bailian.service.v1"
    static var saved: Service {
        guard let d = LocalSettings.defaults.data(forKey: preference),
            let value = try? JSONDecoder().decode(Service.self, from: d)
        else { return Service() }
        return value
    }
    var account: String { region.isEmpty ? Vault.pending : region + "." + workspace }
    var nativeImages: Bool { region == "北京" && workspace.isEmpty }
    func imageEndpoint() throws -> URL {
        let base = try endpoint()
        if nativeImages {
            return base.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("api/v1/services/aigc/multimodal-generation/generation")
        }
        return base.appendingPathComponent("images/generations")
    }
    func endpoint() throws -> URL {
        guard let code = Self.regions[region] else { throw Problem("请先核对并选择百炼服务地域") }
        let host: String
        if workspace.isEmpty {
            guard ["北京", "新加坡"].contains(region) else { throw Problem("此地域需要业务空间 ID") }
            host = region == "北京" ? "dashscope.aliyuncs.com" : "dashscope-intl.aliyuncs.com"
        } else {
            guard workspace.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,61}[a-z0-9]/) != nil else {
                throw Problem("业务空间 ID 格式不正确")
            }
            host = workspace + "." + code + ".maas.aliyuncs.com"
        }
        guard let url = URL(string: "https://" + host + "/compatible-mode/v1") else { throw Problem("地域配置错误") }
        return url
    }
    func save(_ token: String) throws {
        _ = try endpoint()
        if !token.isEmpty { try Vault.put(try Vault.candidate(token), account) }
        LocalSettings.defaults.set(try JSONEncoder().encode(self), forKey: Self.preference)
    }
}
enum Vault {
    static let pending = "unbound"
    static let identity = "studio.markshawn.F102.bailian.v1"
    private static var testStore: [String: String] = [:]
    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: identity,
            kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false,
        ]
    }
    static func read(_ account: String) throws -> String? {
        if LocalSettings.isolated { return testStore[account] }
        var q = query(account)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &result)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let d = result as? Data, let token = String(data: d, encoding: .utf8),
            !token.isEmpty
        else { throw Problem("钥匙串不可读，请检查授权或重新导入") }
        return token
    }
    static func get(_ account: String) throws -> String {
        guard let token = try read(account) else { throw Problem("此地域与业务空间尚未绑定密钥") }
        return token
    }
    static func put(_ value: String, _ account: String, replace: Bool = true) throws {
        let previous = try read(account)
        if previous == value { return }
        if previous != nil && !replace { throw Problem("存在不同的百炼凭证，未覆盖") }
        if LocalSettings.isolated {
            testStore[account] = value
            return
        }
        let q = query(account)
        let change = [kSecValueData as String: Data(value.utf8)]
        let code =
            previous == nil
            ? SecItemAdd(q.merging(change) { _, b in b } as CFDictionary, nil)
            : SecItemUpdate(q as CFDictionary, change as CFDictionary)
        guard code == errSecSuccess, try get(account) == value else { throw Problem("钥匙串写入或核验失败，请检查本机权限") }
    }
    static func clear(_ account: String) throws {
        if LocalSettings.isolated {
            testStore[account] = nil
            return
        }
        let code = SecItemDelete(query(account) as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw Problem("移除失败，请检查钥匙串权限") }
    }
    static func candidate(_ input: String) throws -> String {
        let count = input.components(separatedBy: "sk-").count - 1
        guard count != 0 else { throw Problem("文件中未识别到百炼 API Key，请核对是否为纯文本。") }
        guard count == 1 else { throw Problem("检测到多组密钥候选，已停止导入。请在本机设置中选用单一凭证。") }
        // Accept a whole bearer token only. Never trim a masked or broken credential to a usable-looking prefix.
        let match = try NSRegularExpression(
            pattern: #"(?<![A-Za-z0-9_-])sk-[A-Za-z0-9._~+/-]{16,1024}={0,2}(?=$|[\s"'’”`，。；、,;）)】}\]])"#)
        let matches = match.matches(in: input, range: NSRange(input.startIndex..., in: input))
        guard matches.count == 1, let value = matches.first else {
            throw Problem("没有符合完整 Bearer 格式的单一凭证，请使用本机设置核对。")
        }
        let token = (input as NSString).substring(with: value.range)
        guard !token.contains(".."), !token.hasSuffix("."), !token.hasPrefix("sk-sp-") else {
            throw Problem("凭证被截断或属于专属套餐，未作为按量百炼凭证导入。")
        }
        return token
    }
    static func decode(_ data: Data) throws -> String {
        let encoding: String.Encoding
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            encoding = .utf16
        } else if data.contains(0) {
            encoding = data.first == 0 ? .utf16BigEndian : .utf16LittleEndian
        } else {
            encoding = .utf8
        }
        guard let input = String(data: data, encoding: encoding) else {
            throw Problem("文件编码不支持，请选择 UTF-8 或 UTF-16 纯文本。")
        }
        return input
    }
    static func importFile(_ file: URL, account: String) throws {
        guard file.lastPathComponent == "API key.txt", file.isFileURL else { throw Problem("请选择 API key.txt") }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Problem("文件无法安全打开") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
            info.st_size <= 16384,
            let data = try handle.read(upToCount: 16385), data.count == info.st_size
        else { throw Problem("文件格式不支持") }
        try put(candidate(decode(data)), account, replace: false)
    }
}
@main enum Launcher {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.contains("--isolated-trial") {
            guard let demo = ProcessInfo.processInfo.environment["F102_HOME"], demo.hasPrefix("/"),
                FileManager.default.fileExists(
                    atPath: URL(fileURLWithPath: demo).appendingPathComponent("drafts.json").path)
            else { return }
        }
        if args.count > 1 && ["--import-bailian", "--verify-bailian"].contains(args[1]) {
            guard !LocalSettings.isolated else {
                print("ISOLATED")
                return
            }
            let service = Service.saved
            do {
                if args[1] == "--import-bailian" {
                    guard args.count == 3 else { throw Problem("缺少本机路径") }
                    let file = URL(fileURLWithPath: args[2]).standardizedFileURL
                    let folder = file.deletingLastPathComponent()
                    guard folder.resolvingSymlinksInPath().path == folder.path,
                        FileManager.default.fileExists(
                            atPath: folder.appendingPathComponent("F102.xcodeproj/project.pbxproj").path)
                    else { throw Problem("非项目根目录") }
                    try Vault.importFile(file, account: service.account)
                }
                _ = try Vault.get(service.account)
                print(service.region.isEmpty ? "READABLE_UNBOUND" : "READABLE_BOUND")
            } catch let p as Problem { print(p.message) } catch { print("本机导入未完成") }
            return
        }
        Application.main()
    }
}
struct Meter: Codable, Identifiable {
    var id = UUID(), date = Date(), model = "", status = "", account = "", kind = ""
    var tokens: Int?, images = 0
    static var all: [Meter] {
        get {
            guard let d = LocalSettings.defaults.data(forKey: "bailian.usage") else { return [] }
            return (try? JSONDecoder().decode([Meter].self, from: d)) ?? []
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) {
                LocalSettings.defaults.set(d, forKey: "bailian.usage")
            }
        }
    }
}
struct ServiceSettings: View {
    @Environment(\.dismiss) var dismiss
    @State var service = Service.saved
    @State var token = ""
    @State var message = ""
    @State var removing = false
    @State var pending = false
    @State var plan: RequestPlan?
    @State var meters = Meter.all
    var body: some View {
        VStack {
            HStack {
                SheetHeading(title: "设置 · 阿里云百炼")
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Form {
                if LocalSettings.isolated {
                    Label("隔离模式 · 模拟建议仅在本地运行，不读取正式钥匙串。", systemImage: "lock.shield")
                        .foregroundStyle(.secondary)
                }
                Section("本机配置 · 只使用百炼官方地址") {
                    Picker("地域", selection: $service.region) {
                        Text("待核对").tag("")
                        ForEach(Service.regions.keys.sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    TextField("业务空间 ID", text: $service.workspace, prompt: Text("北京、新加坡可留空"))
                    Text((try? service.endpoint().absoluteString) ?? "请核对服务地域及业务空间").font(.caption)
                    if service.nativeImages {
                        Text("北京默认空间 · 文字使用兼容接口，出图使用原生 DashScope 接口。").font(.caption)
                    }
                    Text(message).foregroundStyle(.secondary)
                    SecureField("更新密钥", text: $token, prompt: Text("留空不变更"))
                    HStack {
                        Button("本机导入…") {
                            let p = NSOpenPanel()
                            p.allowedContentTypes = [.plainText]
                            if p.runModal() == .OK, let url = p.url {
                                attempt { try Vault.importFile(url, account: service.account) }
                            }
                        }
                        if pending && !service.region.isEmpty {
                            Button("确认绑定至所选地域") {
                                attempt {
                                    try service.save("")
                                    try Vault.put(Vault.get(Vault.pending), service.account, replace: false)
                                    try Vault.clear(Vault.pending)
                                }
                            }
                        }
                        Button("移除密钥") { removing = true }
                    }
                }
                Section("模型 ID · 权限以当前地域实测为准") {
                    model("文字", $service.text, false)
                    model("读图", $service.vision, false)
                    model("线稿", $service.image, true)
                    model("精绘", $service.detailed, true)
                    Button("保存配置") {
                        attempt {
                            try service.save(token)
                            token = ""
                        }
                    }.buttonStyle(.borderedProminent)
                }
                Section("连接测试 · 需再次确认，可能计费") {
                    HStack {
                        ForEach(["文字", "读图", "线稿", "精绘"], id: \.self) { name in
                            Button(name) { test(name) }.disabled(
                                service != Service.saved || service.region.isEmpty)
                        }
                    }
                    Text("读图测试请在预览中添加一张非敏感图片。").font(.caption)
                }
                Section("本机用量 · 暂无估价，不等同账单") {
                    ForEach(Set(meters.map(\.model)).sorted(), id: \.self) { key in
                        let rows = meters.filter { $0.model == key }
                        let reported = rows.compactMap(\.tokens)
                        let usage = reported.isEmpty ? "未返回 token 用量" : "已返回 \(reported.reduce(0,+)) tokens"
                        Text(
                            key
                                + " · \(rows.count) 次，成功 \(rows.filter{$0.status == "成功"}.count)，失败 \(rows.filter{$0.status == "失败"}.count)，取消 \(rows.filter{$0.status == "取消"}.count) · \(usage) / \(rows.map(\.images).reduce(0,+)) 图"
                        )
                    }
                    ForEach(meters.suffix(15).reversed()) { m in
                        Text(m.date.formatted() + " " + m.kind + " " + m.model + " " + m.status).font(.caption)
                    }
                }
            }.formStyle(.grouped)
        }.padding(16).frame(width: 620, height: 536)
            .onAppear { refresh() }.onChange(of: service.account) { _, _ in
                token = ""
                refresh()
            }
            .sheet(item: $plan, onDismiss: { meters = Meter.all }) { p in Review(plan: p) { _ in } }
            .confirmationDialog("移除当前 1 项凭证？重启不会自动导入。", isPresented: $removing, titleVisibility: .visible) {
                Button("移除", role: .destructive) { attempt { try Vault.clear(service.account) } }
            }
    }
    func model(_ title: String, _ value: Binding<String>, _ image: Bool) -> some View {
        HStack {
            TextField(title, text: value)
            Menu("选择") {
                ForEach(image ? Service.pictures : Service.models, id: \.self) { v in
                    Button(v) { value.wrappedValue = v }
                }
            }.fixedSize()
            Text(
                meters.contains {
                    $0.model == value.wrappedValue && $0.kind == title && $0.account == service.account
                        && $0.status == "成功"
                } ? "曾在线通过" : "未验证"
            ).font(.caption)
        }
    }
    func refresh() {
        do {
            pending = try Vault.read(Vault.pending) != nil
            message =
                try Vault.read(service.account) != nil
                ? (service.region.isEmpty ? "已导入，待核对地域并绑定" : "本机钥匙串可读") : pending ? "有待绑定凭证" : "尚未配置"
        } catch { message = "钥匙串不可读" }
    }
    func attempt(_ action: () throws -> Void) {
        do {
            try action()
            refresh()
        } catch { message = (error as? Problem)?.message ?? "未能保存，请核对本机权限" }
    }
    func test(_ name: String) {
        var p = RequestPlan(
            name == "文字" ? .writing : name == "读图" ? .mood : .drawing,
            name == "文字" ? "用中文回答连接正常" : name == "读图" ? "描述色彩" : "简洁的白色茶杯")
        p.detailed = name == "精绘"
        p.testing = true
        plan = p
    }
}
