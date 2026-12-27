import SwiftUI

private struct DisclosureArrow: View {
    let open: Bool
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 16, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(open ? "收起明细" : "展开明细")
            .help(open ? "收起明细" : "展开镜头和排拍")
    }
}

extension View {
    fileprivate func breakdownCell(_ width: CGFloat? = nil) -> some View {
        if let width {
            return self.frame(minWidth: width, maxWidth: width, alignment: .leading)
        }
        return self.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    fileprivate func breakdownSelection(_ selected: Bool) -> some View {
        self.padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 55)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.clear)
            .overlay(alignment: .leading) {
                if selected { Rectangle().fill(Color.accentColor).frame(width: 3) }
            }
            .contentShape(Rectangle())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct BreakdownColumns: View {
    let scenes: Bool
    let byLocation: Bool
    let wide: Bool
    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 16, height: 1)
            if scenes {
                Text("场号").breakdownCell(46)
                Text("时空").breakdownCell(56)
                Text("剧情场景").breakdownCell(wide ? 104 : 75)
                Text(wide ? "场次 / 剧情摘要" : "场次 / 人物").breakdownCell()
                if wide { Text("人物").breakdownCell(86) }
                Text("镜头覆盖").breakdownCell(85)
            } else {
                Text(byLocation ? "实际拍摄地" : "剧本场景").breakdownCell(wide ? 126 : 92)
                Text("关联场号").breakdownCell(wide ? 96 : 74)
                if wide { Text("内外 / 时段").breakdownCell(78) }
                Text("人物 / 资源").breakdownCell()
                Text("覆盖 / 排拍").breakdownCell(76)
                Text("预计工时").breakdownCell(74)
            }
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).frame(height: 29).background(.quaternary.opacity(0.29))
    }
}

struct BreakdownSceneLine: View {
    let row: BreakdownScene
    let source: String?
    let wide: Bool
    let selected: Bool
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        let detail = row.synopsis == row.title ? "" : row.synopsis
        let people = row.people.joined(separator: "、")
        let secondary = [source ?? "", wide ? "" : people, detail].filter { !$0.isEmpty }.joined(
            separator: " · ")
        return HStack(spacing: 8) {
            DisclosureArrow(open: expanded, toggle: toggle)
            Text(row.number).monospacedDigit().fontWeight(.semibold).lineLimit(1)
                .truncationMode(.middle).help(row.number).breakdownCell(46)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.light.isEmpty ? "待定" : row.light).lineLimit(1).help(row.light)
                if !row.storyDay.isEmpty {
                    Text("故事日 " + row.storyDay).lineLimit(1).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.secondary).help("故事日 " + row.storyDay)
                }
            }.breakdownCell(56)
            Text(row.setName).lineLimit(2).help(row.setName).breakdownCell(wide ? 104 : 75)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).fontWeight(.medium).strikethrough(row.omitted).lineLimit(
                    secondary.isEmpty ? 2 : 1)
                if !secondary.isEmpty {
                    Text(secondary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }.breakdownCell().help([row.title, secondary].joined(separator: "\n"))
            if wide { Text(people.isEmpty ? "—" : people).lineLimit(2).help(people).breakdownCell(86) }
            VStack(alignment: .leading, spacing: 3) {
                Text(row.liveShots.isEmpty ? "—" : "\(row.covered.count) / \(row.liveShots.count) 镜")
                    .monospacedDigit().lineLimit(1)
                Text(row.progress).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .foregroundStyle(row.progress == "部分已排" || row.omitted ? Color.orange : Color.secondary)
            }.help(row.coverage).breakdownCell(85)
        }.breakdownSelection(selected)
    }
}

struct BreakdownGroupLine: View {
    let group: BreakdownGroup
    let wide: Bool
    let selected: Bool
    let expanded: Bool
    let toggle: () -> Void
    var body: some View {
        let people = group.people.joined(separator: "、")
        let resources = group.resources.joined(separator: "、")
        return HStack(spacing: 8) {
            DisclosureArrow(open: expanded, toggle: toggle)
            VStack(alignment: .leading, spacing: 4) {
                Text(group.name).fontWeight(.medium).lineLimit(2).help(group.name)
                if !wide {
                    Text(group.light).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).help(
                        group.light)
                }
            }.breakdownCell(wide ? 126 : 92)
            VStack(alignment: .leading, spacing: 4) {
                Text(group.numbers).lineLimit(2).help(group.numbers)
                Text("\(group.sceneCount) 场").font(.system(size: 11)).foregroundStyle(.secondary)
            }.monospacedDigit().breakdownCell(wide ? 96 : 74)
            if wide {
                Text(group.light.replacingOccurrences(of: "、", with: "\n")).lineLimit(2).help(group.light)
                    .breakdownCell(78)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(people.isEmpty ? "—" : people).lineLimit(1).help(people)
                Text(resources.isEmpty ? "—" : resources).lineLimit(1).font(.system(size: 11))
                    .foregroundStyle(.secondary).help(resources)
            }.breakdownCell()
            VStack(alignment: .leading, spacing: 4) {
                Text("\(group.covered)/\(group.shotCount) 镜").lineLimit(1)
                Text("\(group.schedules) 次排拍").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }.monospacedDigit().breakdownCell(76)
            VStack(alignment: .leading, spacing: 4) {
                Text(group.duration).lineLimit(2).help("预计工时含待排 · " + group.duration)
                Text(
                    group.waiting == 0
                        ? (group.shotCount == group.covered && group.covered > 0 ? "均已排" : "无待排条")
                        : "\(group.waiting) 项待排"
                )
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }.monospacedDigit().breakdownCell(74)
        }.breakdownSelection(selected)
    }
}
