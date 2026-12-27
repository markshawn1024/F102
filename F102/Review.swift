import SwiftUI

struct Review: View {
    @Environment(\.dismiss) var dismiss
    @State var plan: RequestPlan
    var adopt: ([Proposal]) throws -> Void
    @StateObject private var suggestions = Suggestions()
    @State private var service = Service.saved
    @State private var extras = Set<String>()
    @State private var frozen: RequestPlan?
    @State private var error = ""
    @State private var configuring = false
    @State private var job: Task<Void, Never>?
    @State private var started = false
    @State private var authorizing = false
    @State private var confirmDiscard = false
    private var submitTitle: String {
        if started { return "仅重试未成功项" }
        if LocalSettings.isolated { return "运行本地模拟" }
        if plan.comparing { return "确认生成 2 张" }
        return "确认并发送 \(plan.inputs.count) 条"
    }
    private var adoptTitle: String {
        if plan.testing { return "完成测试" }
        if plan.purpose == .drawing { return "采用 \(suggestions.checked.count) 张画面" }
        return plan.purpose == .match ? "带回勾选，继续核对" : "采用勾选的建议"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SheetHeading(title: plan.comparing ? "同镜对比" : plan.purpose.rawValue)
                if plan.purpose == .drawing, let shot = plan.targets.first, let board = plan.version,
                    plan.comparing || plan.targets.count == 1
                {
                    Text("第 " + board.number(shot) + " 镜").font(.headline).foregroundStyle(.secondary)
                }
                Spacer()
                if !plan.testing { Button("服务设置") { configuring = true }.disabled(started || authorizing) }
                Button("关闭") {
                    if suggestions.running
                        || (plan.purpose == .drawing && !suggestions.results.isEmpty && !plan.testing)
                    {
                        confirmDiscard = true
                    } else {
                        dismiss()
                    }
                }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Text(
                    (service.region.isEmpty ? "地域未配置" : service.region) + " · " + plan.model(service)
                        + (plan.comparing ? " / " + service.detailed : ""))
                Spacer()
                if plan.comparing {
                    Text("1 镜 · 两次请求").fontWeight(.medium)
                } else if plan.purpose == .drawing {
                    Text(plan.kind + " · \(plan.inputs.count) 镜 / \(plan.inputs.count) 图 · " + plan.resolution)
                }
                if plan.purpose == .coverage {
                    Text("\(plan.targets.count) 镜 · 仅文字，已跳过无描述的镜头")
                }
            }
            Text(
                LocalSettings.isolated
                    ? "隔离试用 · 本地模拟使用预设候选与合成样张，不联网，不代表实际模型效果。" : "仅发送所示指令、文字与勾选图片。每次可能计费，暂无估价。人物、构图与空间延续仅作参考。"
            ).font(.caption)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading) {
                    Text(plan.comparing ? "共用画面描述" : "请求预览 · \(plan.inputs.count) 条").font(.headline)
                    ScrollView {
                        ForEach(0..<(plan.comparing ? 2 : 1), id: \.self) { i in
                            let step = plan.variant(i)
                            if plan.comparing {
                                Text(step.kind + " · " + step.resolution).font(.caption.bold())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Text(step.instructions).font(.caption).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(plan.inputs.indices.prefix(plan.comparing ? 1 : plan.inputs.count), id: \.self)
                        { i in
                            TextField(
                                "文字",
                                text: Binding(
                                    get: { plan.inputs[i] },
                                    set: {
                                        plan.inputs[i] = RequestPlan.clean($0)
                                        if plan.comparing { plan.inputs[1] = plan.inputs[0] }
                                    }),
                                axis: .vertical
                            )
                            .lineLimit(3...).textFieldStyle(.roundedBorder).disabled(
                                started || authorizing || plan.purpose == .match || plan.purpose == .planning)
                        }
                        ForEach(plan.context.keys.sorted(), id: \.self) { k in
                            Toggle(
                                k,
                                isOn: Binding(
                                    get: { extras.contains(k) },
                                    set: { v in if v { extras.insert(k) } else { extras.remove(k) } })
                            ).disabled(started || authorizing)
                            if extras.contains(k) {
                                TextField(
                                    "可删改上下文",
                                    text: Binding(
                                        get: { plan.context[k] ?? "" },
                                        set: { plan.context[k] = RequestPlan.clean($0) }
                                    ), axis: .vertical
                                ).font(.caption).disabled(started || authorizing)
                            }
                        }
                        if plan.purpose == .drawing || plan.purpose == .mood {
                            Text(
                                "已选 \(plan.images.filter{$0.checked}.count) 张，按序转为无定位 JPEG，长边 ≤1536，单张 ≤10 MB。每条最多 "
                                    + (plan.model(service).hasPrefix("qwen-image-2.1")
                                        && (!plan.comparing || service.detailed.hasPrefix("qwen-image-2.1"))
                                        ? "10 张" : "3 张")
                            ).font(.caption)
                            ForEach($plan.images) { $ref in
                                HStack {
                                    Toggle(ref.index.map { "第\($0+1)镜" } ?? "共用", isOn: $ref.checked)
                                    if let data = ref.data, let img = NSImage(data: data) {
                                        Image(nsImage: img).resizable().scaledToFit().frame(
                                            width: 68, height: 45)
                                    } else {
                                        Text("准备 / 缺图").font(.caption)
                                    }
                                    TextField("用途", text: $ref.use)
                                }.task(id: ref.id) {
                                    let copy = ref
                                    let bytes = await Task.detached { try? copy.derived() }.value
                                    if !Task.isCancelled { ref.data = bytes }
                                }.disabled(started || authorizing)
                            }
                            Button("添加指定参考…") {
                                for url in chooseImages() {
                                    plan.images.append(ReferenceInput(file: url, use: "构图"))
                                }
                            }.disabled(started || authorizing)
                        }
                    }
                }.frame(width: 321).disabled(authorizing)
                Divider()
                VStack(alignment: .leading) {
                    Text(plan.comparing ? "线稿与精绘" : "临时建议 · 已勾选 \(suggestions.checked.count) 条").font(.headline)
                    if plan.comparing {
                        Text("两张都采用时，以精绘为当前画面，线稿留在画面历史。").font(.caption)
                    }
                    ScrollView {
                        if !started {
                            ContentUnavailableView(
                                "等待确认",
                                systemImage: plan.purpose == .drawing
                                    ? "photo.on.rectangle" : "text.badge.checkmark",
                                description: Text("请核对左侧内容。结果将显示在这里，采用前不会改动原稿。"))
                        }
                        ForEach(plan.inputs.indices, id: \.self) { index in
                            if started && plan.purpose == .drawing {
                                let step = plan.variant(index)
                                Text(step.kind + " · " + step.resolution).font(.subheadline.bold())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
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
                if authorizing {
                    ProgressView().controlSize(.small)
                    Text("正在读取本机钥匙串，如有系统提示请在 macOS 中确认…")
                } else if suggestions.running {
                    ProgressView().controlSize(.small)
                    Text("已处理 \(suggestions.completed) / \(plan.inputs.count)")
                    Button("取消排队，保留成功项") {
                        job?.cancel()
                        error = "已中断，正在处理的请求可能已计费。"
                    }
                } else if suggestions.results.count < plan.inputs.count {
                    Button(submitTitle) { run() }.disabled(
                        job != nil || configuring)
                }
                Spacer()
                Button(adoptTitle) {
                    do {
                        try suggestions.adopt(adopt)
                        if suggestions.adopted { dismiss() }
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).disabled(
                    suggestions.running || suggestions.checked.isEmpty || suggestions.adopted)
            }
        }.padding(18).frame(width: 824, height: 510)
            .interactiveDismissDisabled(suggestions.running || !suggestions.results.isEmpty)
            .confirmationDialog(
                "放弃本次结果？已发出的请求仍可能计费。", isPresented: $confirmDiscard,
                titleVisibility: .visible
            ) {
                Button("放弃并关闭", role: .destructive) {
                    job?.cancel()
                    dismiss()
                }
                Button("继续查看", role: .cancel) {}
            }
            .sheet(isPresented: $configuring, onDismiss: { service = Service.saved }) { ServiceSettings() }
            .onDisappear { job?.cancel() }
    }
    func proposal(_ r: Binding<Proposal>) -> some View {
        VStack(alignment: .leading) {
            Toggle("采用", isOn: r.checked)
            if let target = r.wrappedValue.target, let shot = plan.targets.first(where: { $0.id == target }) {
                Text(shot.text).lineLimit(2)
            }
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
                } else if plan.purpose == .shots || plan.purpose == .coverage {
                    if plan.purpose == .shots {
                        TextField("建议场名", text: r.suggestedScene)
                        HStack {
                            TextField("焦段", text: r.lens)
                            TextField("角度", text: r.angle)
                        }
                        HStack {
                            TextField("方向", text: r.direction)
                            TextField("速度", text: r.speed)
                        }
                        TextField("推测和待核实信息", text: r.note, axis: .vertical)
                    }
                    HStack {
                        TextField("景别", text: r.size)
                        TextField("运镜", text: r.motion)
                    }
                }
            }
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
    func run() {
        guard job == nil else { return }
        let config = service
        var pending = frozen ?? plan
        if frozen == nil {
            let context = extras.sorted().map { "\n" + $0 + " " + (plan.context[$0] ?? "") }.joined()
            pending.inputs = pending.inputs.map { $0 + context }
        }
        error = ""
        authorizing = true
        job = Task {
            defer {
                job = nil
                authorizing = false
            }
            if LocalSettings.isolated {
                frozen = pending
                authorizing = false
                started = true
                await suggestions.previewLocally(pending)
                return
            }
            do {
                _ = try config.endpoint()
                let key = try await Task.detached { try Vault.get(config.account) }.value
                try Task.checkCancellation()
                for i in pending.inputs.indices { _ = try pending.request(config, token: key, index: i) }
                frozen = pending
                authorizing = false
                started = true
                suggestions.online = true
                await suggestions.run(pending, service: config, token: key, transport: Suggestions.send)
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
                if !plan.testing && !started && service.region.isEmpty { configuring = true }
            }
        }
    }
}
extension Studio {
    func useImage(_ bytes: Data, shot: UUID, credit: String = "") throws {
        guard let i = book.drafts.firstIndex(where: { $0.items.contains(where: { $0.id == shot }) }),
            let j = book.drafts[i].items.firstIndex(where: { $0.id == shot })
        else { throw Problem("找不到目标镜头") }
        let file = UUID().uuidString + ".png"
        try bytes.write(to: newImageURL(file), options: .atomic)
        var item = book.drafts[i].items[j]
        item.chooseImage(file)
        item.info.credits[file] = credit.isEmpty ? "AI · 千问" : credit
        book.drafts[i].items[j] = item
    }
}
