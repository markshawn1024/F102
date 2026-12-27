import ImageIO
import SwiftUI

private enum ThumbnailStore {
    static let memory: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 240
        return cache
    }()
}
struct Thumb: View {
    @EnvironmentObject var studio: Studio
    let file: String
    var limit = 540
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            Color.secondary.opacity(0.06)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: file.isEmpty ? "photo.badge.plus" : "photo").foregroundStyle(.secondary)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 5))
            .task(id: file) {
                image = nil
                guard !file.isEmpty else { return }
                let url = studio.url(file)
                let pixels = limit
                let cg = await Task.detached(priority: .utility) { () -> CGImage? in
                    let key = (url.path + "#\(pixels)") as NSString
                    if let value = ThumbnailStore.memory.object(forKey: key) { return value }
                    guard let value = Self.decode(url, pixels) else { return nil }
                    ThumbnailStore.memory.setObject(value, forKey: key, cost: value.bytesPerRow * value.height)
                    return value
                }.value
                if !Task.isCancelled { image = cg }
            }
    }
    nonisolated static func decode(_ url: URL, _ pixels: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            src, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ] as CFDictionary)
    }
}
extension Element {
    var radius: CGFloat { max(hypot(w, h) / 2, points.map { hypot($0.x, $0.y) }.max() ?? 0) }
    var bounds: CGRect {
        let r = radius + 12
        return CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2 + 28)
    }
}
extension CanvasData {
    var content: CGRect { elements.reduce(CGRect.null) { $0.union($1.inkBox) } }
    mutating func fit(_ size: CGSize) {
        let box = content
        guard !box.isNull else {
            pan = .zero
            zoom = 1
            return
        }
        zoom = max(0.01, min(3, min(size.width / (box.width + 40), size.height / (box.height + 40))))
        pan = CGPoint(x: -box.midX * zoom, y: -box.midY * zoom)
    }
    func position(_ e: Element, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + pan.x + e.x * zoom, y: size.height / 2 + pan.y + e.y * zoom)
    }
    mutating func translate(_ ids: Set<UUID>, by shift: CGSize) {
        let step = snap ? 20.0 : 0.0
        func delta(_ v: CGFloat) -> CGFloat { step == 0 ? v / zoom : (v / zoom / step).rounded() * step }
        for i in elements.indices where ids.contains(elements[i].id) && !elements[i].locked {
            elements[i].x += delta(shift.width)
            elements[i].y += delta(shift.height)
        }
    }
}
struct DrawingBoard: View {
    @EnvironmentObject var studio: Studio
    @Binding var data: CanvasData
    var people: [String] = []
    var mood = false
    @State var selection = Set<UUID>()
    @State var before: [CanvasData] = []
    @State var later: [CanvasData] = []
    @State var inspector = true
    @State var dragging: UUID?
    @State var offset = CGSize.zero
    @State var panOffset = CGSize.zero
    @State var remove = false
    @State var group = ""
    var selected: Element? { data.elements.last { selection.contains($0.id) } }
    func remember() {
        before = Array(before.suffix(39)) + [data]
        later.removeAll()
    }
    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 6) {
                HStack {
                    Button("撤销", systemImage: "arrow.uturn.backward") {
                        if let d = before.popLast() {
                            later.append(data)
                            data = d
                        }
                    }.disabled(before.isEmpty)
                    Button("重做", systemImage: "arrow.uturn.forward") {
                        if let d = later.popLast() {
                            before.append(data)
                            data = d
                        }
                    }.disabled(later.isEmpty)
                    Button("缩小", systemImage: "minus.magnifyingglass") {
                        data.zoom = max(0.01, data.zoom / 1.2)
                        data.pan.x /= 1.2
                        data.pan.y /= 1.2
                    }
                    Text("\(Int(data.zoom*100))%").font(.caption.monospacedDigit())
                    Button("放大", systemImage: "plus.magnifyingglass") {
                        data.zoom = min(8, data.zoom * 1.2)
                        data.pan.x *= 1.2
                        data.pan.y *= 1.2
                    }
                    Button("适应", systemImage: "arrow.up.left.and.arrow.down.right") {
                        data.fit(
                            CGSize(width: geo.size.width - (inspector ? 208 : 0), height: geo.size.height - 52))
                    }
                    Toggle("网格", isOn: $data.grid)
                    Toggle("吸附", isOn: $data.snap)
                    Spacer()
                    Toggle("属性", systemImage: "sidebar.right", isOn: $inspector).toggleStyle(.button)
                }.controlSize(.small).labelStyle(.iconOnly)
                HStack(spacing: 6) {
                    GeometryReader { box in field(box.size) }.coordinateSpace(name: "drawing").clipped()
                    if inspector {
                        Divider()
                        ScrollView { properties.padding(.horizontal, 8) }.frame(width: 196)
                    }
                }
            }
        }.onAppear {
            studio.canvasHistory = { redo in
                if redo {
                    if let d = later.popLast() {
                        before.append(data)
                        data = d
                    }
                } else if let d = before.popLast() {
                    later.append(data)
                    data = d
                }
            }
        }.onDisappear { studio.canvasHistory = nil }
            .confirmationDialog(
                "从版面移除 \(selection.count) 个对象？原图保留。", isPresented: $remove, titleVisibility: .visible
            ) {
                Button("移除", role: .destructive) {
                    remember()
                    data.elements.removeAll { selection.contains($0.id) && !$0.locked }
                    selection = []
                }
                Button("取消", role: .cancel) {}
            }
    }
    func field(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color(nsColor: .textBackgroundColor)
                .overlay { if data.grid { grid(size).stroke(Color.secondary.opacity(0.15), lineWidth: 0.6) } }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { panOffset = $0.translation }.onEnded { v in
                        if v.translation == .zero { selection = [] }
                        data.pan.x += v.translation.width
                        data.pan.y += v.translation.height
                        panOffset = .zero
                    })
            ForEach(data.elements) { e in object(e, size) }
            if data.elements.isEmpty {
                Text(mood ? "拖入图片，或从参考库添加" : "选择上方工具开始布置").foregroundStyle(.secondary).position(
                    x: size.width / 2, y: size.height / 2
                ).allowsHitTesting(false)
            }
        }
    }
    func grid(_ size: CGSize) -> Path {
        let step = max(10, 20 * data.zoom)
        let x = (size.width / 2 + data.pan.x + panOffset.width).truncatingRemainder(dividingBy: step)
        let y = (size.height / 2 + data.pan.y + panOffset.height).truncatingRemainder(dividingBy: step)
        return Path { p in
            for i in stride(from: x, to: size.width, by: step) {
                p.move(to: CGPoint(x: i, y: 0))
                p.addLine(to: CGPoint(x: i, y: size.height))
            }
            for i in stride(from: y, to: size.height, by: step) {
                p.move(to: CGPoint(x: 0, y: i))
                p.addLine(to: CGPoint(x: size.width, y: i))
            }
        }
    }
    func object(_ e: Element, _ size: CGSize) -> some View {
        let pos = data.position(e, size)
        let delta = dragging != nil && selection.contains(e.id) && !e.locked ? offset : .zero
        return ZStack {
            if !e.image.isEmpty {
                Thumb(file: e.image, limit: 1000)
            } else if !mood {
                SymbolView(element: e).frame(width: e.extent * 2, height: e.extent * 2).rotationEffect(
                    .degrees(-e.rotation)
                ).allowsHitTesting(false)
            } else {
                Text(e.label.isEmpty ? e.kind : e.label).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.yellow.opacity(0.24))
            }
        }.frame(width: e.w, height: e.h)
            .overlay {
                if selection.contains(e.id) { Rectangle().stroke(Color.accentColor, lineWidth: 2 / data.zoom) }
            }
            .overlay(alignment: .topLeading) {
                if !e.group.isEmpty {
                    Text(e.group).font(.caption.bold()).padding(3).background(.regularMaterial)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("drawing")).onChanged { v in
                    if dragging == nil {
                        dragging = e.id
                        if NSEvent.modifierFlags.contains(.command) {
                            if !selection.insert(e.id).inserted { selection.remove(e.id) }
                        } else if !selection.contains(e.id) {
                            selection = [e.id]
                        }
                    }
                    offset = CGSize(width: v.translation.width, height: v.translation.height)
                }.onEnded { _ in
                    if offset != .zero {
                        remember()
                        data.translate(selection, by: offset)
                    }
                    dragging = nil
                    offset = .zero
                }
            )
            .rotationEffect(.degrees(e.rotation)).scaleEffect(data.zoom)
            .position(x: pos.x + delta.width + panOffset.width, y: pos.y + delta.height + panOffset.height)
    }
    @ViewBuilder var properties: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("对象属性").font(.headline)
            if let e = selected {
                let b = Binding<Element>(
                    get: { data.elements.first { $0.id == e.id } ?? e },
                    set: { v in
                        guard let i = data.elements.firstIndex(where: { $0.id == e.id }) else { return }
                        if !e.locked || !v.locked {
                            remember()
                            data.elements[i] = v
                        }
                    })
                Toggle("锁定", isOn: b.locked)
                Group {
                    TextField("名称或备注", text: b.label, axis: .vertical)
                    if !people.isEmpty {
                        Menu("项目人物") {
                            ForEach(people, id: \.self) { name in Button(name) { b.label.wrappedValue = name } }
                        }
                    }
                    metric("宽度", b.w, 16...1400)
                    metric("高度", b.h, 16...1200)
                    metric("旋转", b.rotation, -180...180)
                    if !mood {
                        Picker("颜色", selection: b.color) {
                            ForEach(Element.colors.keys.sorted(), id: \.self) { Text($0).tag($0) }
                        }
                        Toggle("虚线", isOn: b.dashed)
                        if e.beam {
                            metric("示意角度", b.spread, 10...170)
                            metric("范围", b.reach, 25...600)
                        }
                        if !e.points.isEmpty { route(b) }
                    }
                    if !e.image.isEmpty {
                        Button("重新关联底图") {
                            if let file = chooseImages().first {
                                do { b.image.wrappedValue = try studio.copyImage(file) } catch {
                                    studio.error = error.localizedDescription
                                }
                            }
                        }
                    }
                    HStack {
                        Button("置底") {
                            remember()
                            data.elements.removeAll { $0.id == e.id }
                            data.elements.insert(e, at: 0)
                        }
                        Button("置顶") {
                            remember()
                            data.elements.removeAll { $0.id == e.id }
                            data.elements.append(e)
                        }
                    }
                    HStack {
                        Button("复制") {
                            remember()
                            var copy = e
                            copy.id = UUID()
                            copy.x += 25
                            copy.y += 25
                            data.elements.append(copy)
                            selection = [copy.id]
                        }
                        Button("删除") { remove = true }
                    }
                }.disabled(e.locked)
                TextField("组名", text: $group)
                Button("分组 / 改名") {
                    remember()
                    for i in data.elements.indices where selection.contains(data.elements[i].id) {
                        data.elements[i].group = group
                    }
                }
                if !e.group.isEmpty {
                    Button("选择整组") { selection = Set(data.elements.filter { $0.group == e.group }.map(\.id)) }
                }
            }
            Text("⌘ 点选多个对象，拖动空白处平移。").font(.caption).foregroundStyle(.secondary)
            ForEach(data.elements.reversed()) { e in
                Button((e.locked ? "🔒 " : "") + e.kind + " " + e.label) { selection = [e.id] }.lineLimit(1)
                    .buttonStyle(.link)
            }
        }.controlSize(.small).padding(5)
    }
    func route(_ b: Binding<Element>) -> some View {
        VStack {
            ForEach(b.wrappedValue.points.indices, id: \.self) { i in
                Text("节点 \(i+1)")
                ForEach([true, false], id: \.self) { horizontal in
                    Slider(
                        value: Binding(
                            get: {
                                let a = b.wrappedValue.points
                                guard a.indices.contains(i) else { return 0 }
                                return horizontal ? a[i].x : a[i].y
                            },
                            set: { v in
                                if horizontal {
                                    b.points[i].x.wrappedValue = v
                                } else {
                                    b.points[i].y.wrappedValue = v
                                }
                            }), in: -500...500)
                }
            }
            Button("追加节点") { b.wrappedValue.points.append(CGPoint(x: 200, y: 90)) }
            Button("反向") { b.wrappedValue.points.reverse() }
            Button("移除末端") { b.wrappedValue.points.removeLast() }.disabled(b.wrappedValue.points.count <= 2)
        }
    }
    func metric(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack {
            HStack {
                Text(name)
                Spacer()
                Text("\(Int(value.wrappedValue))")
            }
            Slider(value: value, in: range)
        }
    }
}
