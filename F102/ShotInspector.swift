import SwiftUI

extension Board {
    func sendToBoard(_ day: UUID?, dayMode: Bool = false) {
        let selected = active
        let owner = draft.owner
        let boardID = draft.id
        var target = day
        var focus: UUID?
        if !dayMode, selected.count == 1, let source = selected.first?.id {
            let rows = studio.book.production(owner).pending + days.flatMap(\.items)
            if let existing = rows.first(where: { $0.source == source && $0.info.status != "取消" }) {
                studio.openProduction(owner, focus: existing.stripID)
                return
            }
        }
        let repeated = dayMode && repeatShoot
        let angle = camera
        scheduling = false
        guard
            studio.perform({ book in
                if !book.boards(owner).contains(where: { $0.id == boardID }) {
                    throw Problem("请在工具栏「制作用稿与锁号」中明确纳入当前分镜稿。")
                }
                if dayMode && target == nil {
                    var d = Draft(
                        kind: .plan, title: String(format: "DAY %02d", book.days(owner).count + 1),
                        project: book.name(owner))
                    d.state.owner = owner
                    book.registerDay(d)
                    book.drafts.insert(d, at: 0)
                    target = d.id
                }
                let previous = Set(book.blocks(owner, day: target).map(\.id))
                let ids = selected.map(\.id)
                let id = try book.schedule(owner, shots: ids, scene: nil, to: target, repeatShoot: repeated)
                focus = id
                if dayMode && !angle.isEmpty {
                    let inserted = Set(book.blocks(owner, day: target).map(\.id)).subtracting(previous)
                    try book.editStrips(owner, ids: inserted) { _, rows in
                        for i in rows.indices { rows[i].info.camera = angle }
                    }
                }
            })
        else { return }
        repeatShoot = false
        if let target {
            let row = studio.book.blocks(owner, day: target).first { $0.id == focus }?.rows.first
            studio.jump(target, row?.id)
        } else {
            studio.openProduction(owner, focus: focus)
        }
    }
    var shotInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let shot = active.first {
                    Text(active.count == 1 ? "镜头  " + draft.number(shot) : "已选 \(active.count) 镜")
                        .font(.headline.monospacedDigit()).textSelection(.enabled)
                    if active.count == 1 {
                        Button {
                            history = shot
                        } label: {
                            Thumb(file: shot.image).aspectRatio(16 / 9, contentMode: .fit).frame(
                                maxWidth: .infinity)
                        }.buttonStyle(.plain).help("画面与参考").accessibilityLabel("画面与参考")
                        Text(shot.text.isEmpty ? "未填写画面描述" : shot.text).textSelection(.enabled)
                        if let scene = draft.state.scenes.first(where: { $0.id == shot.info.scene }) {
                            Button("第 " + draft.sceneNumber(scene) + " 场 · " + scene.name) { sceneEdit = scene }
                                .buttonStyle(.link)
                        }
                        if let o = shot.info.origin {
                            Text(o.quote).font(.callout).foregroundStyle(.secondary).lineLimit(4).help(o.quote)
                            if !o.blocks.isEmpty,
                                studio.book.drafts.contains(where: {
                                    $0.id == o.draft && $0.owner == draft.owner && $0.kind == .text
                                })
                            {
                                Button("查看原稿") { studio.jump(o.draft, o.blocks.first) }.buttonStyle(.link)
                            } else {
                                Text("原稿已移除 · 保留快照").foregroundStyle(.secondary)
                            }
                        }
                        Button("画面与参考 · \(shot.versions.count) 版") { history = shot }
                        Divider()
                        Text("排拍去向").font(.headline)
                        let uses = studio.book.uses(shot.id).filter { $0.0.owner == draft.owner }
                        ForEach(uses, id: \.1.id) { day, row in
                            Button(studio.book.dayDisplay(day) + "  " + row.time + "  " + row.info.status) {
                                studio.jump(day.id, row.id)
                            }
                            .buttonStyle(.link).monospacedDigit()
                        }
                        let pending = studio.book.production(draft.owner).pending.filter {
                            $0.source == shot.id
                        }
                        ForEach(pending) { r in
                            Button("待排 · 查看拍摄条") { studio.openProduction(draft.owner, focus: r.stripID) }
                                .buttonStyle(.link)
                        }
                        if uses.isEmpty && pending.isEmpty { Text("尚未建条").foregroundStyle(.secondary) }
                    }
                    Divider()
                    Button("参数与预设…") { fields = true }
                    ForEach(Vocabulary.tech, id: \.self) { key in
                        let values = Set(active.map { $0[key] })
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(key).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                            if values.count > 1 {
                                Button("多种值 · 批改") { fields = true }.buttonStyle(.link)
                            } else {
                                ChoiceCell(
                                    key: key,
                                    value: Binding(
                                        get: { values.first ?? "" },
                                        set: { v in
                                            studio.checkpoint()
                                            draft.bulk(Set(active.map(\.id)), [key: v])
                                        }), preferred: preferred(key), motion: shot.motion)
                            }
                        }
                    }
                    Divider()
                    Button("删减或恢复…") { omitConfirm = true }
                } else {
                    Text("分镜概览").font(.headline)
                    Text("\(draft.state.scenes.count) 场  ·  \(draft.items.count) 镜").monospacedDigit()
                    Text(draft.state.numberLocked == true ? "已锁定场镜号" : "创作模式 · 自动编号").foregroundStyle(
                        .secondary)
                    Button("镜头统计") { analysis = true }
                    Button("新建场次") { sceneEdit = SequenceScene() }
                    Divider()
                    Text("单击选择，⇧ 连选，⌘ 多选。拖动镜号或画面调整叙事顺序。").font(.callout).foregroundStyle(.secondary)
                    Button("查看顺场表") { studio.openProduction(draft.owner, view: .scenes) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }
}
