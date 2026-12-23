import SwiftUI

struct Review: View {
    @Environment(\.dismiss) var dismiss
    @State var plan: RequestPlan
    var adopt: ([Proposal]) throws -> Void
    @StateObject private var suggestions = Suggestions()
    @State private var service = Service.saved
    @State private var token = ""
    @State private var error = ""
    @State private var configuring = false
    @State private var job: Task<Void, Never>?
    @State private var started = false
    @State private var deleting = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan.purpose.rawValue).font(.title2.bold())
                Spacer()
                Button("服务设置") { configuring.toggle() }.disabled(suggestions.running)
                Button("取消") {
                    job?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            if configuring { settings }
            HStack {
                Text(service.base).lineLimit(1)
                Text(plan.purpose == .drawing ? service.image : service.text)
                Spacer()
                if plan.purpose == .drawing { Toggle("精细图（默认线稿）", isOn: $plan.detailed).disabled(started) }
            }.font(.callout)
            Text("仅发送左栏文字和任务指令，每条请求可能计费。发送前请移除私人信息。不会发送原片或图片。").foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    Text("待发送 · \(plan.inputs.count) 条").font(.headline)
                    ScrollView {
                        ForEach(plan.inputs.indices, id: \.self) { i in
                            TextField(
                                "文字",
                                text: Binding(
                                    get: { plan.inputs[i] }, set: { plan.inputs[i] = RequestPlan.clean($0) }),
                                axis: .vertical
                            )
                            .lineLimit(3...).textFieldStyle(.roundedBorder).disabled(
                                started || plan.purpose == .match)
                        }
                    }
                }.frame(width: 285)
                Divider()
                VStack(alignment: .leading) {
                    Text("临时建议 · 已勾选 \(suggestions.checked.count) 条").font(.headline)
                    ScrollView {
                        ForEach(plan.inputs.indices, id: \.self) { index in
                            if let failure = suggestions.failures[index] {
                                Text("第 \(index+1) 条 · " + failure).foregroundStyle(.orange)
                            }
                            if let rows = suggestions.results[index] {
                                if rows.isEmpty { Text("没有合适建议") }
                                ForEach(rows.indices, id: \.self) { j in
                                    proposal(
                                        Binding(
                                            get: { suggestions.results[index]?[j] ?? rows[j] },
                                            set: { suggestions.results[index]?[j] = $0 }))
                                }
                            }
                        }
                    }
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.orange) }
            HStack {
                if suggestions.running {
                    ProgressView().controlSize(.small)
                    Text("请求中…")
                } else if suggestions.results.count < plan.inputs.count {
                    Button(started ? "仅重试未成功项" : "确认并发送 \(plan.inputs.count) 条") { run() }.disabled(
                        job != nil || configuring)
                }
                Spacer()
                Button(plan.purpose == .match ? "带回勾选，继续核对" : "采用勾选的建议") {
                    do {
                        try suggestions.adopt(adopt)
                        if suggestions.adopted { dismiss() }
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).disabled(
                    suggestions.running || suggestions.checked.isEmpty || suggestions.adopted)
            }
        }.padding(22).frame(width: 780, height: 600)
            .onAppear { configuring = service.text.isEmpty && service.image.isEmpty }
            .onDisappear {
                job?.cancel()
                token = ""
            }
    }
    var settings: some View {
        VStack {
            TextField("服务根地址，含 /v1", text: $service.base).onChange(of: service.base) { _, _ in token = "" }
            HStack {
                TextField("文本模型 · Responses", text: $service.text)
                TextField("图片模型 · Images", text: $service.image)
            }
            HStack {
                SecureField("密钥 · 留空沿用该地址的钥匙串项", text: $token)
                Button("移除密钥") { deleting = true }
                Button("保存设置") {
                    do {
                        try service.save(token)
                        token = ""
                        configuring = false
                        error = ""
                    } catch { self.error = error.localizedDescription }
                }
            }
        }.confirmationDialog("从钥匙串移除此服务的 F102 密钥？", isPresented: $deleting, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                do {
                    try Vault.clear(service.endpoint().absoluteString)
                    token = ""
                } catch { self.error = error.localizedDescription }
            }
        }
    }
    func proposal(_ r: Binding<Proposal>) -> some View {
        VStack(alignment: .leading) {
            Toggle("采用", isOn: r.checked)
            if let data = r.wrappedValue.picture, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                if let id = r.wrappedValue.reference { Text(id.uuidString).font(.caption.monospaced()) }
                TextField("内容", text: r.text, axis: .vertical)
                if plan.purpose == .notes {
                    HStack {
                        TextField("日期", text: r.date)
                        TextField("时间", text: r.time)
                        TextField("摄影师", text: r.person)
                        TextField("机位", text: r.camera)
                    }
                    HStack {
                        TextField("文件号", text: r.range)
                        TextField("Take", text: r.take)
                        TextField("备注", text: r.note)
                    }
                } else if plan.purpose != .match {
                    HStack {
                        TextField("景别", text: r.size)
                        TextField("运镜", text: r.motion)
                    }
                }
            }
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
    func run() {
        do {
            let key = try Vault.get(service.endpoint().absoluteString)
            let model = plan.purpose == .drawing ? service.image : service.text
            guard !model.isEmpty else { throw Problem("请先填写对应的模型名称") }
            started = true
            error = ""
            job = Task {
                await suggestions.run(plan, service: service, token: key, transport: Suggestions.send)
                job = nil
            }
        } catch {
            self.error = error.localizedDescription
            configuring = true
        }
    }
}
extension Studio {
    func useImage(_ bytes: Data, shot: UUID) throws {
        guard let i = book.drafts.firstIndex(where: { $0.items.contains(where: { $0.id == shot }) }),
            let j = book.drafts[i].items.firstIndex(where: { $0.id == shot })
        else { throw Problem("找不到目标镜头") }
        let file = UUID().uuidString + ".png"
        try FileManager.default.createDirectory(
            at: url(file).deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url(file), options: .atomic)
        var item = book.drafts[i].items[j]
        if !item.image.isEmpty { item.alternatives.append(item.image) }
        item.image = file
        book.drafts[i].items[j] = item
    }
}
