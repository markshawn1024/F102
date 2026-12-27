import SwiftUI

// Resolve automatic numbers once per board update, including rows outside the current filter.
struct ShotLabels {
    private var labels: [UUID: String] = [:]
    private(set) var conflicts = Set<String>()
    subscript(id: UUID) -> String { labels[id] ?? "" }

    init(_ draft: Draft) {
        var positions = [UUID?: Int]()
        var seen = Set<String>()
        for item in draft.items {
            positions[item.info.scene, default: 0] += 1
            let label = draft.number(item, position: positions[item.info.scene, default: 0])
            labels[item.id] = label
            if !seen.insert(label).inserted { conflicts.insert(label) }
        }
    }
}

enum ShotInsertion: Equatable {
    case before(UUID)
    case after(UUID)
    case endOfScene(UUID?)
}

extension Draft {
    // Resolve the anchor after removing the moving shots. The visible index is unreliable
    // when the sheet is filtered, a scene is folded, or the selection is discontiguous.
    func reordering(_ ids: Set<UUID>, to insertion: ShotInsertion) -> Draft? {
        guard kind == .shots, !ids.isEmpty else { return nil }
        var moving = items.filter { ids.contains($0.id) }
        guard moving.count == ids.count else { return nil }
        var remaining = items.filter { !ids.contains($0.id) }
        let scene: UUID?
        let index: Int
        switch insertion {
        case .before(let anchor), .after(let anchor):
            guard let i = remaining.firstIndex(where: { $0.id == anchor }) else { return nil }
            scene = remaining[i].info.scene
            index = insertion == .before(anchor) ? i : i + 1
        case .endOfScene(let target):
            scene = target
            index = remaining.count
        }
        if let scene, !state.scenes.contains(where: { $0.id == scene }) { return nil }
        for i in moving.indices where moving[i].info.scene != scene {
            moving[i].info.scene = scene
        }
        remaining.insert(contentsOf: moving, at: index)
        var result = self
        result.items = remaining
        if !state.scenes.isEmpty { result.orderScenes() }
        guard result.items != items else { return nil }
        if let i = result.state.scenes.firstIndex(where: { $0.id == scene && $0.collapsed }) {
            result.state.scenes[i].collapsed = false
        }
        return result
    }
}

struct ShotRegion: Equatable {
    enum Kind: Equatable {
        case row(UUID)
        case header(UUID?)
        case editor
    }
    let kind: Kind
    let rect: CGRect

    static func source(at point: CGPoint, in regions: [ShotRegion]) -> UUID? {
        let hits = regions.filter { $0.rect.contains(point) }
        guard !hits.contains(where: { $0.kind == .editor }), let hit = hits.first,
            case .row(let id) = hit.kind
        else { return nil }
        return id
    }
}

struct ShotDrop {
    let rect: CGRect
    let insertion: ShotInsertion

    init?(at point: CGPoint, size: CGSize, regions: [ShotRegion], moving: Set<UUID>, cards: Bool) {
        guard !moving.isEmpty, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let targets = regions.filter { $0.kind != .editor }
        // Include narrow gaps, unused columns on the last line of each scene, and the footer.
        guard
            let hit = targets.first(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(point) })
                ?? targets.last(where: {
                    $0.rect.minY <= point.y && point.y <= $0.rect.maxY && point.x > $0.rect.maxX
                })
                ?? targets.last.flatMap({ $0.rect.maxY < point.y ? $0 : nil })
        else { return nil }
        rect = hit.rect
        switch hit.kind {
        case .header(let scene):
            insertion = .endOfScene(scene)
        case .row(let id):
            guard !moving.contains(id) else { return nil }
            // A direct drag onto the neighbouring number should swap the pair. The
            // narrow gap between them still allows dropping back in the original slot.
            if moving.count == 1, let source = moving.first,
                rect.insetBy(dx: 9, dy: 9).contains(point),
                let from = targets.firstIndex(where: { $0.kind == .row(source) }),
                let to = targets.firstIndex(of: hit), abs(from - to) == 1
            {
                insertion = to > from ? .after(id) : .before(id)
            } else {
                let after = point.y > rect.maxY || (cards ? point.x >= rect.midX : point.y >= rect.midY)
                insertion = after ? .after(id) : .before(id)
            }
        case .editor: return nil
        }
    }
}

private struct ShotRegions: PreferenceKey {
    static let defaultValue: [ShotRegion] = []
    static func reduce(value: inout [ShotRegion], nextValue: () -> [ShotRegion]) {
        value += nextValue()
    }
}

extension View {
    func shotRegion(_ kind: ShotRegion.Kind) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ShotRegions.self,
                    value: [ShotRegion(kind: kind, rect: proxy.frame(in: .named("shotViewport")))])
            }
        }
    }
}

// Keep the gesture on the viewport, so the source row can scroll out of the lazy grid.
@MainActor final class ShotViewport {
    weak var probe: NSView?
    var clickFlags: NSEvent.ModifierFlags?
    var shotRegions: [ShotRegion] = []

    func scroll(by delta: CGFloat) {
        guard let scroll = probe?.enclosingScrollView else { return }
        let clip = scroll.contentView
        let bounds = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: delta))
        if bounds.origin != clip.bounds.origin {
            clip.scroll(to: bounds.origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}

struct ShotScrollProbe: NSViewRepresentable {
    let viewport: ShotViewport
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        viewport.probe = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// A window can lay out a lazy table more than once per frame, especially
// while resizing. Consume the final geometry without a SwiftUI state write.
private struct ShotGeometrySink: NSViewRepresentable {
    let viewport: ShotViewport
    let regions: [ShotRegion]
    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }
    func updateNSView(_ view: NSView, context: Context) {
        viewport.shotRegions = regions
    }
}

struct ShotReorderGesture: ViewModifier {
    let viewport: ShotViewport
    let cards: Bool
    let selection: Set<UUID>
    let move: (Set<UUID>, ShotInsertion, UUID) -> Void
    private var regions: [ShotRegion] { viewport.shotRegions }
    @State private var source: UUID?
    @State private var cursor = CGPoint.zero
    @State private var cancelled = false
    @GestureState private var tracking = false
    @Environment(\.scenePhase) private var phase

    private var moving: Set<UUID> {
        guard let source else { return [] }
        return selection.contains(source) ? selection : [source]
    }

    private func target(at point: CGPoint, in size: CGSize) -> ShotDrop? {
        ShotDrop(at: point, size: size, regions: regions, moving: moving, cards: cards)
    }

    func body(content: Content) -> some View {
        GeometryReader { area in
            content
                .overlayPreferenceValue(ShotRegions.self) { rows in
                    ShotGeometrySink(viewport: viewport, regions: rows)
                        .frame(width: 0, height: 0).allowsHitTesting(false)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 5, coordinateSpace: .named("shotViewport"))
                        .updating($tracking) { _, active, _ in active = true }
                        .onChanged { value in
                            guard !cancelled else { return }
                            if source == nil {
                                guard let id = ShotRegion.source(at: value.startLocation, in: regions)
                                else {
                                    cancelled = true
                                    return
                                }
                                source = id
                            }
                            cursor = value.location
                        }
                        .onEnded { value in
                            defer { reset() }
                            guard !cancelled, let source,
                                let hit = target(at: value.location, in: area.size)
                            else { return }
                            move(moving, hit.insertion, source)
                        }
                )
                .overlay(alignment: .topLeading) {
                    if source != nil && !cancelled {
                        feedback(in: area.size).allowsHitTesting(false)
                    }
                }
                .onExitCommand { if source != nil { cancelled = true } }
                .onChange(of: tracking) { _, active in if !active { reset() } }
                .onChange(of: phase) { _, phase in if phase != .active { reset() } }
        }.coordinateSpace(name: "shotViewport")
    }

    private func reset() {
        source = nil
        cancelled = false
    }

    private func feedback(in size: CGSize) -> some View {
        let regions = self.regions
        let hit = target(at: cursor, in: size)
        let inside = CGRect(origin: .zero, size: size).contains(cursor)
        let edge = min(48, size.height / 5)
        let speed = inside ? max(0, cursor.y - size.height + edge) - max(0, edge - cursor.y) : 0
        return ZStack(alignment: .topLeading) {
            ForEach(regions.indices, id: \.self) { i in
                let region = regions[i]
                if case .row(let id) = region.kind, moving.contains(id) {
                    RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12))
                        .frame(width: region.rect.width, height: region.rect.height)
                        .position(x: region.rect.midX, y: region.rect.midY)
                }
            }
            if let hit { marker(hit.rect, hit.insertion) }
            if inside {
                Label(caption(hit?.insertion), systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.callout.weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.accentColor, in: Capsule()).shadow(radius: 3, y: 1)
                    .fixedSize().position(x: min(size.width - 59, cursor.x + 67), y: max(16, cursor.y - 22))
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
            .task(id: speed) {
                guard speed != 0 else { return }
                while !Task.isCancelled {
                    viewport.scroll(by: speed * 0.35)
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
    }

    private func caption(_ target: ShotInsertion?) -> String {
        if case .endOfScene(let scene) = target {
            return scene == nil ? "移到独立镜头" : "移到场尾"
        }
        return "移动 \(moving.count) 镜"
    }

    @ViewBuilder private func marker(_ rect: CGRect, _ destination: ShotInsertion) -> some View {
        if case .endOfScene = destination {
            RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        } else {
            let after = if case .after = destination { true } else { false }
            Capsule().fill(Color.accentColor)
                .frame(width: cards ? 3 : rect.width, height: cards ? rect.height : 3)
                .position(
                    x: cards ? (after ? rect.maxX + 3 : rect.minX - 3) : rect.midX,
                    y: cards ? rect.midY : (after ? rect.maxY + 3 : rect.minY - 3))
        }
    }
}

extension Book {
    func activeUses(_ shot: UUID) -> [(Draft, Item)] {
        uses(shot).filter { $0.1.info.status != "取消" }
    }

    // A narrative move must never resequence executions. Partition each existing strip
    // by consecutive scene ownership, preserving every execution ID, source and Setup.
    mutating func applyBoardRevision(_ revised: Draft, allocations: [UUID: Int] = [:]) throws {
        guard revised.kind == .shots,
            let board = drafts.firstIndex(where: {
                $0.kind == .shots && $0.id == revised.id && $0.owner == revised.owner
            })
        else { throw Problem("分镜稿已变动，请重新选择。") }
        let previous = drafts[board]
        let owner = previous.owner
        let members = Dictionary(uniqueKeysWithValues: revised.items.map { ($0.id, $0) })
        guard Set(previous.items.map(\.id)) == Set(members.keys) else { throw Problem("镜头已变动，请重新核对。") }
        let removed = Set(previous.state.scenes.map(\.id)).subtracting(revised.state.scenes.map(\.id))
        let changed = Set(previous.items.filter { members[$0.id]?.info.scene != $0.info.scene }.map(\.id))
        var next = self
        var replacement = revised
        replacement.issueNewNumbers(previous: previous)
        next.drafts[board] = replacement
        guard !changed.isEmpty || !removed.isEmpty else {
            self = next
            return
        }
        var needs = [WorkBlock]()
        let destinations: [UUID?] = days(owner).map { $0.id } + [nil]
        for day in destinations {
            let original = blocks(owner, day: day)
            var rebuilt = [WorkBlock]()
            var refresh = false
            for block in original {
                let sceneGone = block.strip.scene.map(removed.contains) == true
                guard sceneGone || block.rows.contains(where: { $0.source.map(changed.contains) == true })
                else {
                    rebuilt.append(block)
                    continue
                }
                var parts = [WorkBlock]()
                for row in block.rows {
                    let scene: UUID?
                    if let source = row.source, let shot = members[source] {
                        scene = shot.info.scene
                    } else {
                        scene = (sceneGone || row.info.detachedShot == true) ? nil : block.strip.scene
                    }
                    if parts.isEmpty || parts.last?.strip.scene != scene {
                        var meta = block.strip
                        meta.scene = scene
                        if !parts.isEmpty { meta.id = UUID() }
                        parts.append(WorkBlock(strip: meta, rows: [], day: day))
                    }
                    var item = row
                    if parts.count > 1 { item.info.stripID = parts[parts.count - 1].id }
                    parts[parts.count - 1].rows.append(item)
                }
                if parts.count > 1, let total = block.strip.estimate, !block.activeRows.isEmpty {
                    guard !block.locked && !block.completed else {
                        throw Problem("「\(block.strip.title)」含锁定或已完成的整条安排，请整组移场，或先核对并拆分拍摄条。")
                    }
                    if allocations.isEmpty {
                        needs.append(block)
                        continue
                    }
                    let minutes = block.activeRows.compactMap { ShootClock.duration(allocations[$0.id]) }
                    guard minutes.count == block.activeRows.count, minutes.reduce(0, +) == total else {
                        throw Problem("请按镜头分配「\(block.strip.title)」的 \(total) 分钟，合计保持不变。")
                    }
                    for i in parts.indices {
                        parts[i].strip.estimate = nil
                        for j in parts[i].rows.indices {
                            let row = parts[i].rows[j]
                            guard row.info.status != "取消" else { continue }
                            if row.info.calculated != true, let range = row.manualRange,
                                range.count != allocations[row.id]
                            {
                                throw Problem("分配结果与手填时段不符，请先在拍摄日核对。")
                            }
                            parts[i].rows[j].info.minutes = allocations[row.id]
                        }
                    }
                    refresh = block.rows.contains { $0.info.calculated == true } || refresh
                } else if parts.count > 1 {
                    // No duplicated budget on cancelled groups, even if later restored.
                    for i in parts.indices.dropFirst() { parts[i].strip.estimate = nil }
                }
                rebuilt += parts
            }
            guard rebuilt != original && needs.isEmpty else { continue }
            if let day, let i = next.drafts.firstIndex(where: { $0.id == day }) {
                next.drafts[i].items = rebuilt.flatMap(\.rows)
                next.drafts[i].state.strips = rebuilt.map(\.strip)
                if refresh { try next.calculateDay(day) }
            } else {
                var p = next.production(owner)
                p.pending = rebuilt.flatMap(\.rows)
                p.strips = rebuilt.map(\.strip)
                next.setProduction(p)
            }
        }
        if !needs.isEmpty { throw SplitAllocation(blocks: needs) }
        self = next
    }
}
