import SwiftUI

extension Studio {
    func adoptPictures(_ plan: RequestPlan, _ results: [Proposal]) throws {
        try plan.validate(book)
        let old = book
        checkpoint()
        do {
            for result in results {
                guard let id = result.target, let data = result.picture,
                    let item = plan.targets.first(where: { $0.id == id }), old.shots.contains(item)
                else { throw Problem("目标分镜已改变，未采用") }
                try useImage(data, shot: id, credit: result.pictureCredit)
            }
        } catch {
            book = old
            throw error
        }
    }
    func writeResult(_ text: String, draft: Draft, origin: Origin?, range: NSRange?, mode: String) throws {
        guard let i = book.current, book.drafts[i] == draft else { throw Problem("原稿已变更，请重新核对") }
        var value = draft
        if mode == "新建草稿" {
            checkpoint()
            book.create(.text, owner: draft.owner, title: draft.label + " · 候选", items: [Item(text: text)])
            return
        }
        if mode == "替换选区" {
            guard let origin, let range, draft.origin(Set(origin.blocks), range: range) == origin,
                let j = value.items.firstIndex(where: { $0.id == origin.blocks.first }),
                let r = Range(range, in: value.items[j].text)
            else { throw Problem("选区已失效") }
            value.items[j].text.replaceSubrange(r, with: text)
        } else {
            let block = Item(text: text)
            let index =
                value.items.lastIndex(where: { $0.id == (origin?.blocks.last ?? draft.state.focus) }).map {
                    $0 + 1
                } ?? value.items.count
            value.items.insert(block, at: index)
            value.state.focus = block.id
        }
        checkpoint()
        book.drafts[i] = value
    }
}
extension Writing {
    static let tasks = [
        "创意发散", "切入角度", "叙事整理", "人物资料梳理", "生成脚本", "采访问题与追问", "润色", "精简", "扩写", "语气调整", "旁白", "拆成 Beat", "剧本分析",
    ]
    func prepare(_ name: String) {
        let quote = origin?.quote ?? ""
        var plan = RequestPlan(name == "拆成 Beat" ? .narrative : name == "拆分镜头" ? .shots : .writing, quote)
        plan.taskName = name == "剧本分析" ? "逐段标出事实缺口、叙事断点、缺失画面和对应段落，待核实引语单列。" : name
        if name == "拆分镜头" { plan.taskName += "。场次只作建议，推测与缺失列在备注。" }
        plan.attach(draft, studio.book)
        captured = origin
        selectedRange = range
        task = plan
    }
    var resultSheet: some View {
        VStack(alignment: .leading) {
            Text("写作候选 · 选择采纳位置").font(.headline)
            HStack {
                ScrollView { Text(captured?.quote ?? "空白创意").textSelection(.enabled) }.frame(width: 250)
                TextEditor(text: $result)
            }
            HStack {
                Button("取消") { showResult = false }
                Spacer()
                ForEach(["替换选区", "插入下方", "新建草稿"], id: \.self) { mode in
                    Button(mode) {
                        do {
                            try studio.writeResult(
                                result, draft: draft, origin: captured, range: selectedRange, mode: mode)
                            showResult = false
                        } catch { studio.error = error.localizedDescription }
                    }
                    .disabled(mode == "替换选区" && selectedRange == nil)
                }
            }
        }.padding().frame(width: 650, height: 380)
    }
}
extension Board {
    var drawable: [Item] { active.filter(\.hasDescription) }
    var ai: some View {
        Menu("AI 分镜", systemImage: "sparkles") {
            Button("生成黑白线稿 · \(drawable.count) 张") {
                task = RequestPlan.drawing(draft, drawable, studio, detailed: false)
            }.disabled(drawable.isEmpty)
            Button("生成电影感精绘 · \(drawable.count) 张") {
                task = RequestPlan.drawing(draft, drawable, studio, detailed: true)
            }.disabled(drawable.isEmpty)
            Button("同镜对比 · 线稿与精绘各 1 张") {
                if let shot = drawable.first { task = RequestPlan.comparison(draft, shot, studio) }
            }.disabled(drawable.count != 1)
            Divider()
            Button("检查镜头覆盖") {
                let plan = RequestPlan.coverage(draft, active, studio.book)
                guard !plan.targets.isEmpty else {
                    studio.error = "请至少选择一个有文字描述的镜头。覆盖检查不会上传画面。"
                    return
                }
                task = plan
            }.disabled(
                drawable.isEmpty || Set(drawable.map { $0.info.scene }).count > 1)
        }.fixedSize()
    }
    func adopt(_ p: RequestPlan, _ results: [Proposal]) throws {
        try p.validate(studio.book)
        if p.purpose == .drawing {
            try studio.adoptPictures(p, results)
        } else {
            studio.checkpoint()
            for r in results {
                var shot = r.shot
                shot.info.scene = p.targets.first?.info.scene
                draft.items.append(shot)
            }
            draft.orderScenes()
        }
    }
}
extension Book {
    func dayRequest(_ action: Purpose, for draft: Draft) -> RequestPlan {
        var p = RequestPlan(action, "")
        let selected = boards(draft.owner)
        let ids = Set(selected.map(\.id))
        let shots = selected.flatMap(\.availableShots)
        let eligible = Set(shots.map(\.id))
        var scoped = self
        scoped.drafts.removeAll { d in
            d.state.privateSource == true || (d.kind == .shots && !ids.contains(d.id))
        }
        p.attach(draft, scoped)
        func privateRow(_ row: Item) -> Bool {
            draft.state.privateSource == true || row.info.privateSource == true
                || (row.source.map { !eligible.contains($0) } ?? false)
        }
        p.targets = draft.items.map { privateRow($0) ? Item(id: $0.id) : $0 }
        if action == .planning { p.allowed = Set(draft.items.map(\.id)) }
        var places: [String: Int] = [:]
        var people: [UUID: Int] = [:]
        let lines = draft.items.map { r -> String in
            if privateRow(r) {
                return (action == .planning ? r.id.uuidString + " " : "") + "跨项目安排 · 已隐去"
            }
            let shot = shots.first { $0.id == r.source }
            let setup = draft.state.setups.first { $0.id == r.info.setup }?.name ?? ""
            let tech =
                shot.map { v in Vocabulary.tech.map { v[$0] }.filter { !$0.isEmpty }.joined(separator: " ") }
                ?? ""
            let subject = event(r)
            if !r.place.isEmpty && places[r.place] == nil { places[r.place] = places.count + 1 }
            let site = places[r.place].map { "场地\($0)" } ?? ""
            let team = (r.info.personnel + r.info.photographers).map { id -> String in
                if people[id] == nil { people[id] = people.count + 1 }
                return "成员\(people[id] ?? 0)"
            }.joined(separator: "、")
            let line = [
                draft.date, r.time, site, team, r.info.camera, subject, setup, tech, r.info.locked ? "锁定" : "",
            ].joined(
                separator: " · ")
            return (action == .planning ? r.id.uuidString + " " : "") + RequestPlan.clean(line)
        }
        p.inputs = [lines.joined(separator: "\n")]
        return p
    }
}
extension DayView {
    func prepare(_ action: Purpose) { task = studio.book.dayRequest(action, for: draft) }
    func acceptPlan(_ p: RequestPlan, _ rows: [Proposal]) throws {
        try p.validate(studio.book)
        var next = studio.book
        if p.purpose == .lighting {
            let summary = rows.map(\.text).joined(separator: "\n")
            let id = try next.addWork(draft.owner, title: "准备清单", minutes: nil, to: draft.id)
            try next.editStrips(draft.owner, ids: [id]) { _, rows in
                rows[0].note = summary
                rows[0].info.internalOnly = true
            }
        } else {
            let order = rows.compactMap(\.reference)
            guard order.count == draft.items.count, Set(order) == p.allowed else {
                throw Problem("请保留全部计划项，可取消本次建议。")
            }
            do {
                try next.resequence(draft.id, rows: order)
            } catch is SplitAllocation {
                throw Problem("建议会拆开未分配工时的拍摄条。请先在单日计划中分配分钟数。")
            }
        }
        guard studio.perform({ $0 = next }) else { throw Problem("暂时无法写入拍摄日。") }
    }
}
