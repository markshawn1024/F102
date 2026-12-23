import SwiftUI

struct Notes: View {
    @ObservedObject var lib: Library
    @Environment(\.dismiss) var dismiss
    @State var selected: UUID?
    @State var proposed: Set<UUID> = []
    @State var search = ""
    @State var task: RequestPlan?
    var row: Shoot? { lib.catalog.records.first { $0.id == selected } }
    var body: some View {
        VStack {
            HStack {
                Text("拍摄记录").font(.title2.bold())
                Text("原文和表格自动保存，关联需要单独确认。").foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            HStack {
                VStack(alignment: .leading) {
                    Text("粘贴微信原文")
                    TextEditor(text: $lib.catalog.raw).frame(height: 95).font(.body)
                    HStack {
                        Button("按句追加到表格") { lib.catalog.records += Shoot.split(lib.catalog.raw) }
                        Button("AI 整理") { task = RequestPlan(.notes, lib.catalog.raw) }.disabled(
                            lib.catalog.raw.isEmpty)
                        Button("手动加一行") { lib.catalog.records.append(Shoot()) }
                        Text("空白字段待确认").foregroundStyle(.secondary)
                    }
                    ScrollView {
                        ForEach($lib.catalog.records) { $r in
                            VStack {
                                HStack {
                                    TextField("日期", text: $r.date)
                                    TextField("时间", text: $r.time)
                                    TextField("摄影师", text: $r.person)
                                    TextField("机位", text: $r.camera)
                                }
                                TextField("拍摄内容", text: $r.text, axis: .vertical)
                                HStack {
                                    TextField("文件号范围", text: $r.range)
                                    TextField("可用 Take", text: $r.take)
                                    TextField("备注", text: $r.note)
                                }
                                HStack {
                                    Button("核对关联 · \(r.links.count)") {
                                        selected = r.id
                                        proposed = r.links
                                    }
                                    Spacer()
                                    Button("移除此行") { lib.catalog.records.removeAll { $0.id == r.id } }
                                }
                            }.padding(9).background(
                                selected == r.id
                                    ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }.frame(width: 463)
                Divider()
                VStack(alignment: .leading) {
                    if let r = row {
                        HStack {
                            Text("候选 · 请按来源确认").font(.headline)
                            let possible = candidates(r).filter { !r.reasons($0).reason.contains("冲突") }
                            Button("AI 建议") { task = RequestPlan.matching(r, possible) }.disabled(
                                possible.isEmpty || (possible.count == 1 && r.reasons(possible[0]).score >= 7))
                        }
                        TextField("搜索目录或文件", text: $search)
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(candidates(r)) { m in
                                    Toggle(
                                        isOn: Binding(
                                            get: { proposed.contains(m.id) },
                                            set: { yes in
                                                if yes { proposed.insert(m.id) } else { proposed.remove(m.id) }
                                            })
                                    ) {
                                        VStack(alignment: .leading) {
                                            Text(m.person + " · " + m.file + " · " + m.date)
                                            Text(r.reasons(m).reason).foregroundStyle(
                                                r.reasons(m).reason.contains("冲突") ? Color.orange : .secondary
                                            ).font(.caption)
                                            Text(m.path).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }.toggleStyle(.checkbox)
                                }
                            }
                        }
                        HStack {
                            Button("确认关联 \(proposed.count) 条") { lib.associate(r, proposed) }.buttonStyle(
                                .borderedProminent)
                            Button("撤销关联") {
                                if let old = lib.undoLinks, old.id == r.id {
                                    lib.associate(old, old.links)
                                    proposed = old.links
                                    lib.undoLinks = nil
                                }
                            }.disabled(lib.undoLinks?.id != r.id)
                        }
                    } else {
                        ContentUnavailableView("选择一行核对素材", systemImage: "link")
                    }
                }.frame(maxWidth: .infinity)
            }
        }.padding().frame(width: 890, height: 580)
            .sheet(item: $task) { p in
                Review(plan: p) { rows in
                    if p.purpose == .notes {
                        lib.catalog.records += rows.map(\.record)
                    } else {
                        let ids = Set(rows.compactMap(\.reference))
                        guard ids.isSubset(of: p.allowed), ids.allSatisfy({ lib.files[$0] != nil }) else {
                            throw Problem("建议材料已改变，请重试")
                        }
                        proposed.formUnion(ids)
                    }
                }
            }
    }
    func candidates(_ r: Shoot) -> [Media] {
        lib.members.filter { search.isEmpty || $0.path.localizedCaseInsensitiveContains(search) }.sorted {
            r.reasons($0).score > r.reasons($1).score
        }
    }
}
