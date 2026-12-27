import SwiftUI

enum Vocabulary {
    static let scales = ["大远景", "远景", "全景", "中全景", "中景", "中近景", "近景", "大特写"]
    static let codes = ["ELS", "LS", "FS", "MLS", "MS", "MCU", "CU", "ECU"]
    static let tech = ["景别", "运镜", "方向", "速度", "焦段", "角度", "类型", "方式", "声音", "优先级", "设备", "成片时长"]
    static let columns = ["镜号", "画面", "描述"] + tech + ["备注"]
    static let layouts = [
        SheetLayout(), SheetLayout(name: "导演", columns: SheetLayout().columns + ["类型", "声音", "优先级"]),
        SheetLayout(name: "摄影", columns: ["镜号", "画面", "描述", "景别", "焦段", "角度", "运镜", "方式", "设备"]),
    ]
    static let interview = [
        "景别": "中近景", "焦段": "70 mm", "角度": "平视", "运镜": "固定", "方式": "三脚架", "声音": "采访录音", "优先级": "必拍",
    ]
    static let multi = ["运镜", "类型", "角度", "声音", "机号", "方式"]
    static let groups = [
        "人物构图": ["单人", "双人", "多人"], "视角": ["主观", "过肩", "正面", "侧面", "背面"],
        "叙事用途": ["建立", "反应", "插入", "空镜", "转场"], "纪实用途": ["采访", "人物观察", "工作细节", "环境", "B-roll"],
    ]
    static let defaults: [String: [String]] = [
        "景别": scales, "运镜": ["固定", "推", "拉", "横摇", "纵摇", "横移", "升降", "跟随", "环绕", "变焦", "甩镜", "滑动变焦"],
        "方向": ["向左", "向右", "向上", "向下", "由远至近", "由近至远", "顺时针", "逆时针"], "速度": ["慢速", "常速", "快速"],
        "角度": ["平视", "俯拍", "仰拍", "垂直俯拍", "极低角度仰拍", "倾斜构图"],
        "焦段": [14, 16, 24, 28, 35, 40, 50, 70, 85, 100, 135, 200].map { "\($0) mm" },
        "类型": groups.keys.sorted().flatMap { groups[$0] ?? [] },
        "方式": ["三脚架", "手持", "肩扛", "稳定器", "滑轨", "摇臂", "无人机", "车载"],
        "声音": ["同期对白", "采访录音", "环境声", "动作声", "旁白", "音乐", "无声"], "优先级": ["必拍", "重要", "可选"],
        "机号": ["A 机", "B 机", "C 机"], "执行状态": ["待拍", "拍摄中", "已完成", "待补拍", "取消"],
        "事项": ["集合", "准备", "布光", "拍摄", "采访", "转场", "用餐", "休息", "收工", "自由事项"],
        "内外景": ["内景", "外景", "内外景"], "时间": ["黎明", "日", "黄昏", "夜"],
    ]
    static func icon(_ item: String) -> String {
        [
            "固定": "lock", "推": "arrow.up.right", "拉": "arrow.down.left", "横摇": "arrow.left.and.right",
            "纵摇": "arrow.up.and.down", "横移": "arrow.right", "升降": "arrow.up", "跟随": "figure.walk",
            "环绕": "arrow.clockwise", "变焦": "magnifyingglass", "甩镜": "wind",
            "滑动变焦": "arrow.up.left.and.arrow.down.right",
        ][item] ?? "circle"
    }
    static func tone(_ value: String) -> Color {
        ["必拍": Color.red, "重要": .orange, "可选": .green][value] ?? .secondary
    }
    static func tags(_ text: String) -> [String] { text.components(separatedBy: "、").filter { !$0.isEmpty } }
    static func merge(_ old: String, _ new: String, _ mode: String) -> String {
        let add = tags(new)
        var values = mode == "替换" ? [] : tags(old)
        for value in add {
            if mode == "移除" {
                values.removeAll { $0 == value }
                continue
            }
            if value == "固定" { values = [] } else { values.removeAll { $0 == "固定" } }
            if !values.contains(value) { values.append(value) }
        }
        return values.joined(separator: "、")
    }
}
extension Item {
    subscript(field: String) -> String {
        get {
            switch field {
            case "描述": text
            case "景别": size
            case "运镜": motion
            case "备注": note
            default: info.fields[field] ?? ""
            }
        }
        set {
            switch field {
            case "描述": text = newValue
            case "景别": size = newValue
            case "运镜":
                motion = newValue
                if motion == "固定" || motion.isEmpty {
                    info.fields["方向"] = nil
                    info.fields["速度"] = nil
                }
            case "备注": note = newValue
            default: info.fields[field] = newValue
            }
        }
    }
    var movement: String { [self["方向"] + motion, self["速度"]].filter { !$0.isEmpty }.joined(separator: " · ") }
    var parameters: [String: String] {
        Dictionary(uniqueKeysWithValues: Vocabulary.tech.filter { !self[$0].isEmpty }.map { ($0, self[$0]) })
    }
    func duplicate(_ inherit: Bool) -> Item {
        var new = inherit ? Item() : self
        new.id = UUID()
        new.source = nil
        new.alternatives = []
        new.info.number = ""
        new.info.frozenNumber = nil
        new.info.releasedNumber = nil
        new.info.omitted = nil
        new.info.scene = info.scene
        new.info.origin = nil
        new.info.setup = nil
        new.info.status = "待拍"
        if inherit {
            for field in Vocabulary.tech where !["类型", "优先级", "成片时长"].contains(field) {
                new[field] = self[field]
            }
        }
        return new
    }
}
extension Draft {
    func sceneNumber(_ id: UUID?) -> String {
        guard let n = state.scenes.firstIndex(where: { $0.id == id }) else { return "" }
        let manual = state.scenes[n].number
        return manual.isEmpty ? String(format: "%02d", n + 1) : manual
    }
    func number(_ item: Item) -> String {
        let count = items.prefix(while: { $0.id != item.id }).filter { $0.info.scene == item.info.scene }.count
        return number(item, position: count + 1)
    }
    func number(_ item: Item, position: Int) -> String {
        if let frozen = item.info.frozenNumber { return frozen }
        if let released = item.info.releasedNumber, item.info.number == released { return released }
        let prefix = sceneNumber(item.info.scene)
        let value = item.info.number.isEmpty ? String(format: "%02d", position) : item.info.number
        return (prefix.isEmpty ? "" : prefix + "-") + value
    }
    mutating func orderScenes() {
        let old = items
        items =
            state.scenes.flatMap { s in old.filter { $0.info.scene == s.id } }
            + old.filter { item in !state.scenes.contains { $0.id == item.info.scene } }
    }
    mutating func bulk(_ ids: Set<UUID>, _ fields: [String: String], mode: String = "替换") {
        for i in items.indices where ids.contains(items[i].id) {
            for key in Vocabulary.tech {
                if let value = fields[key] {
                    items[i][key] =
                        Vocabulary.multi.contains(key) ? Vocabulary.merge(items[i][key], value, mode) : value
                }
            }
        }
    }
}
struct ShotScale: View {
    let index: Int
    static let heights: [CGFloat] = [0.18, 0.57, 0.94, 1.28, 1.87, 2.85, 4.4, 15]
    var body: some View {
        Canvas { c, size in
            let w = size.width
            let h = size.height
            c.clip(to: Path(CGRect(origin: .zero, size: size)))
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.teal.opacity(0.10)))
            c.fill(Path(CGRect(x: 0, y: h * 0.6, width: w, height: h * 0.4)), with: .color(.teal.opacity(0.13)))
            let k = Self.heights[index] * h / 100
            c.translateBy(x: w / 2, y: index == 7 ? h / 2 - 6 * k : (index < 3 ? (h - k * 100) / 2 : h * 0.045))
            c.scaleBy(x: k, y: k)
            func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
                c.fill(Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h)), with: .color(color))
            }
            let ink = Color(red: 0.09, green: 0.23, blue: 0.28)
            var body = Path()
            body.move(to: CGPoint(x: -3, y: 12))
            for (x, y) in [
                (-3, 15), (-12, 18), (-16, 46), (-12, 47), (-9, 28), (-9, 55), (-8, 99), (-2, 99), (0, 56),
                (2, 99), (8, 99), (9, 55), (9, 28), (12, 47), (16, 46), (12, 18), (3, 15), (3, 12),
            ] {
                body.addLine(to: CGPoint(x: CGFloat(x), y: CGFloat(y)))
            }
            c.fill(body, with: .color(ink))
            oval(-5.6, 0, 11.2, 14, ink)
            oval(-4.9, 2.4, 9.8, 11.1, Color(red: 0.94, green: 0.75, blue: 0.57))
            for x: CGFloat in [-2.3, 2.3] {
                oval(x - 1.3, 5.7, 2.6, 1.1, .white)
                oval(x - 0.57, 5.7, 1.14, 1.14, ink)
                oval(x - 1.3, 4.8, 2.5, 0.4, ink)
            }
            oval(-1.4, 10, 2.8, 0.45, ink)
        }.aspectRatio(16 / 9, contentMode: .fit).overlay(Rectangle().stroke(.secondary))
    }
}
struct ChoiceCell: View {
    @EnvironmentObject var studio: Studio
    let key: String
    @Binding var value: String
    var preferred: [String] = []
    var motion = ""
    @FocusState var cellFocus: Bool
    @State var open = false
    @State var query = ""
    @State var tags: [String] = []
    @State var cursor = 0
    @FocusState var typing: Bool
    var many: Bool { Vocabulary.multi.contains(key) }
    var options: [String] {
        let prefs = studio.book.prefs
        let directions = [
            "横摇": ["向左", "向右"], "横移": ["向左", "向右"], "纵摇": ["向上", "向下"], "升降": ["向上", "向下"],
            "环绕": ["顺时针", "逆时针"], "推": ["由远至近"], "拉": ["由近至远"], "变焦": ["由远至近", "由近至远"],
        ]
        let candidates = Vocabulary.tags(motion).flatMap { directions[$0] ?? [] }
        let directional = key == "方向" && !candidates.isEmpty
        let builtin = directional ? candidates : Vocabulary.defaults[key] ?? []
        let recent = (prefs.recent[key] ?? []).filter { !directional || candidates.contains($0) }
        let list = preferred + recent + builtin + (prefs.custom[key] ?? [])
        var seen = Set<String>()
        return list.filter { name in
            guard seen.insert(name).inserted, !(prefs.hidden[key] ?? []).contains(name) else { return false }
            let code = Vocabulary.scales.firstIndex(of: name).map { Vocabulary.codes[$0] } ?? ""
            return query.isEmpty || name.localizedCaseInsensitiveContains(query)
                || code.localizedCaseInsensitiveContains(query)
        }
    }
    var body: some View {
        Button {
            tags = Vocabulary.tags(value)
            query = ""
            cursor = 0
            open = true
        } label: {
            Text(value.isEmpty ? "＋ " + key : value).lineLimit(2).foregroundStyle(
                key == "优先级" ? Vocabulary.tone(value) : value.isEmpty ? Color.secondary : .primary
            )
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(key + " · " + value)
            .focusable().focused($cellFocus)
            .onKeyPress(.return) {
                tags = Vocabulary.tags(value)
                query = ""
                cursor = 0
                open = true
                return .handled
            }
            .popover(isPresented: $open) { panel }
            .onChange(of: open) { _, shown in if !shown { cellFocus = true } }
    }
    var panel: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(key).font(.headline)
                Spacer()
                Menu("管理选项") {
                    ForEach(studio.book.prefs.custom[key] ?? [], id: \.self) { item in
                        Button("移除自定义 · " + item) {
                            studio.book.prefs.custom[key]?.removeAll { $0 == item }
                            studio.book.prefs.recent[key]?.removeAll { $0 == item }
                        }
                    }
                    ForEach(studio.book.prefs.hidden[key] ?? [], id: \.self) { item in
                        Button("恢复 · " + item) { studio.book.prefs.hidden[key]?.removeAll { $0 == item } }
                    }
                    Text("右键选项可隐藏，不改变已录入内容")
                }.fixedSize()
            }
            TextField("搜索或输入自定义值", text: $query).focused($typing).onSubmit {
                choose(options.indices.contains(cursor) ? options[cursor] : query)
            }
            .onChange(of: query) { _, _ in cursor = 0 }.onAppear { typing = true }
            .onMoveCommand { dir in
                if dir == .down || dir == .up {
                    cursor = min(max(0, cursor + (dir == .down ? 1 : -1)), max(0, options.count - 1))
                }
            }
            if many { Text(tags.joined(separator: " · ")).font(.caption) }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: key == "景别" ? 4 : 2)) {
                    ForEach(Array(options.enumerated()), id: \.element) { i, v in
                        Button {
                            choose(v)
                        } label: {
                            VStack {
                                if key == "景别", let index = Vocabulary.scales.firstIndex(of: v) {
                                    ShotScale(index: index)
                                    Text(v + " " + Vocabulary.codes[index])
                                } else {
                                    if key == "类型",
                                        let g = Vocabulary.groups.first(where: { $0.value.contains(v) })
                                    {
                                        Text(g.key).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    HStack {
                                        if key == "运镜" { Image(systemName: Vocabulary.icon(v)) }
                                        Text((tags.contains(v) ? "✓ " : "") + v).foregroundStyle(
                                            key == "优先级" ? Vocabulary.tone(v) : Color.primary)
                                    }
                                }
                            }.frame(maxWidth: .infinity).padding(5).background(
                                i == cursor ? Color.accentColor.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
                        }.buttonStyle(.plain).contextMenu {
                            Button("隐藏选项") { studio.book.prefs.hidden[key, default: []].append(v) }
                        }
                    }
                }
            }
            HStack {
                Button("自定义") { choose(query) }.disabled(query.isEmpty)
                Button("还原词表") {
                    studio.book.prefs.hidden[key] = []
                    studio.book.prefs.custom[key] = []
                    studio.book.prefs.recent[key] = []
                }
                Spacer()
                Button("清空") {
                    value = ""
                    open = false
                }
                Button("取消") { open = false }.keyboardShortcut(.cancelAction)
                if many {
                    Button("完成") {
                        value = tags.joined(separator: "、")
                        open = false
                    }.buttonStyle(.borderedProminent)
                }
            }.controlSize(.small)
        }.padding().frame(width: key == "景别" ? 530 : 370, height: 310)
    }
    func choose(_ v: String) {
        guard !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let result = key == "焦段" && Double(v) != nil ? v + " mm" : v
        var p = studio.book.prefs
        if !(Vocabulary.defaults[key] ?? []).contains(result), !(p.custom[key] ?? []).contains(result),
            key != "设备"
        {
            p.custom[key, default: []].append(result)
        }
        if key != "设备" { p.recent[key] = [result] + (p.recent[key] ?? []).filter { $0 != result }.prefix(7) }
        studio.book.prefs = p
        if many {
            if key == "角度" && result != "倾斜构图" && !tags.contains(result) { tags.removeAll { $0 != "倾斜构图" } }
            if tags.contains(result) {
                tags.removeAll { $0 == result }
            } else {
                tags = Vocabulary.tags(Vocabulary.merge(tags.joined(separator: "、"), result, "追加"))
            }
            query = ""
        } else {
            value = result
            open = false
        }
    }
}
