import SwiftUI

struct ScopeButton: View {
    @EnvironmentObject private var studio: Studio
    let owner: UUID?
    @State private var open = false

    var body: some View {
        let selected = studio.book.boards(owner)
        let missing = selected.isEmpty && studio.book.group(.shots, owner).count > 1
        let locked = !selected.isEmpty && selected.allSatisfy { $0.state.numberLocked == true }
        Button("制作用稿与锁号", systemImage: locked ? "lock.doc" : "doc.on.doc") { open = true }
            .labelStyle(.iconOnly)
            .overlay(alignment: .topTrailing) {
                if missing {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        .background(.background, in: Circle()).offset(x: 4, y: -4).allowsHitTesting(false)
                }
            }
            .help(missing ? "请选择制作用稿" : "制作用稿与锁号 · \(selected.count) 份分镜")
            .sheet(isPresented: $open) { BreakdownScope(owner: owner, selected: Set(selected.map(\.id))) }
    }
}

struct BreakdownScope: View {
    @EnvironmentObject private var studio: Studio
    @Environment(\.dismiss) private var dismiss
    let owner: UUID?
    @State var selected: Set<UUID>
    @State private var confirming = false
    @State private var lock = false
    private var all: [Draft] { studio.book.group(.shots, owner) }
    private var drafts: [Draft] { all.filter { selected.contains($0.id) } }

    var body: some View {
        let preview = BreakdownNumbers(drafts)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("制作用稿与锁号").font(.system(size: 19, weight: .semibold))
                Spacer()
                Text(studio.book.name(owner)).lineLimit(1).foregroundStyle(.secondary)
            }
            Text("按稿件选择制作范围。相同编号的场镜各自独立，切换范围会保留已有排拍和通告。")
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(all) { draft in
                    HStack(spacing: 8) {
                        Toggle(
                            isOn: Binding(
                                get: { selected.contains(draft.id) },
                                set: { value in
                                    if value { selected.insert(draft.id) } else { selected.remove(draft.id) }
                                })
                        ) {
                            Text(draft.label).lineLimit(2).help(draft.label)
                        }.toggleStyle(.checkbox)
                        Spacer()
                        Text(
                            "\(draft.id.uuidString.prefix(5))   \(draft.state.scenes.count) 场 · \(draft.items.count) 镜"
                        )
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                        if draft.state.numberLocked == true {
                            Image(systemName: "lock.fill").help("场镜号已锁定").accessibilityLabel("场镜号已锁定")
                        }
                        Button("查看分镜") {
                            dismiss()
                            studio.jump(draft.id, draft.items.first?.id)
                        }.buttonStyle(.link)
                    }.padding(.vertical, 4)
                }
            }.frame(height: 118)
            HStack {
                Text("编号预览").font(.headline)
                Spacer()
                Text("\(selected.count) 份用稿 · \(preview.conflicts.count) 处重号")
                    .foregroundStyle(preview.conflicts.isEmpty ? Color.secondary : Color.orange)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if all.isEmpty { Text("项目暂无分镜，可先在顺场表中新建场次。") }
                    if !all.isEmpty && selected.isEmpty { Text("请选择需要纳入的分镜。") }
                    ForEach(preview.conflicts, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(drafts) { draft in
                        Text(draft.label + " · " + draft.id.uuidString.prefix(5)).font(.headline)
                        let numbers = BreakdownNumbers([draft]).preview
                        ForEach(numbers.indices, id: \.self) { i in
                            Text(numbers[i]).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Button("锁定场镜号…") {
                    lock = true
                    confirming = true
                }
                .disabled(
                    !drafts.contains(where: { $0.state.numberLocked != true }) || !preview.conflicts.isEmpty
                )
                .help("有重号时请从上方打开来源分镜调整，或排除不使用的修订稿。")
                Button("解除锁定…") {
                    lock = false
                    confirming = true
                }
                .disabled(!drafts.contains(where: { $0.state.numberLocked == true }))
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("应用范围") { apply(nil) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 590, height: 490)
        .confirmationDialog(
            lock ? "对选中的 \(selected.count) 份用稿锁定场镜号并应用此范围？" : "对选中的 \(selected.count) 份用稿解除锁定并应用此范围？",
            isPresented: $confirming, titleVisibility: .visible
        ) {
            Button(lock ? "确认锁定" : "确认解锁") { apply(lock) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(
                lock
                    ? "现有场号和完整镜号将冻结，增补内容使用字母号。拍摄时段与机位灯光图不受影响。"
                    : "将保留现有编号，之后可手改。未来排拍可能随编号变更，已确认通告保持原样。")
        }
    }
    private func apply(_ locking: Bool?) {
        if studio.perform({ book in
            let current = book.group(.shots, owner).filter { selected.contains($0.id) }
            guard current.count == selected.count else { throw Problem("用稿已变化，请重新选择。") }
            if locking == true && !BreakdownNumbers(current).conflicts.isEmpty {
                throw Problem("存在重复场号或镜号，请先核对来源分镜。")
            }
            var p = book.production(owner)
            p.boards = current.map(\.id)
            book.setProduction(p)
            if let locking {
                for i in book.drafts.indices where selected.contains(book.drafts[i].id) {
                    book.drafts[i].setNumberLock(locking)
                }
            }
        }) {
            dismiss()
        }
    }
}
