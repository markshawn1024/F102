import SwiftUI

struct StripRegion: Equatable {
    let day: UUID?
    let row: UUID?
    let rect: CGRect
}

struct StripDestination: Equatable {
    let day: UUID?
    let before: UUID?
    let y: CGFloat

    // Visible neighbours are not necessarily adjacent in the execution order.
    // Resolve an "after" insertion against the complete list, skipping the moving group.
    init?(
        point: CGPoint, size: CGSize, regions: [StripRegion], moving: Set<UUID>,
        orders: [UUID?: [UUID]]
    ) {
        guard !moving.isEmpty, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let target =
            regions.first { $0.rect.contains(point) }
            ?? regions.last.flatMap { $0.rect.maxY <= point.y && $0.day == nil ? $0 : nil }
        guard let hit = target, let ids = orders[hit.day] else { return nil }
        day = hit.day
        guard let id = hit.row else {
            // Dropping on a section separator always appends, including empty & folded sections.
            before = nil
            y = hit.rect.maxY
            return
        }
        guard !moving.contains(id), let idx = ids.firstIndex(of: id) else { return nil }
        let after: Bool
        if moving.count == 1, let source = moving.first,
            let from = ids.firstIndex(of: source), abs(from - idx) == 1,
            hit.rect.insetBy(dx: 0, dy: 8).contains(point)
        {
            after = from < idx
        } else {
            after = point.y >= hit.rect.midY
        }
        if after {
            before = ids.dropFirst(idx + 1).first { !moving.contains($0) }
            y = hit.rect.maxY
        } else {
            before = id
            y = hit.rect.minY
        }
    }
}

private struct StripRegions: PreferenceKey {
    static let defaultValue: [StripRegion] = []
    static func reduce(value: inout [StripRegion], nextValue: () -> [StripRegion]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func stripRegion(day: UUID?, row: UUID? = nil) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: StripRegions.self,
                    value: [
                        StripRegion(day: day, row: row, rect: proxy.frame(in: .named("stripScroll")))
                    ])
            }
        }
    }
}

struct StripDrag: ViewModifier {
    let viewport: ShotViewport
    let selected: Set<UUID>
    let sections: [StripSection]
    let enabled: Bool
    let move: (Set<UUID>, UUID?, UUID?) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var regions: [StripRegion] = []
    @State private var orders: [UUID?: [UUID]] = [:]
    @State private var moving = Set<UUID>()
    @State private var cursor = CGPoint.zero
    @State private var cancelled = false
    @State private var escape: Any?
    @GestureState private var tracking = false

    func body(content: Content) -> some View {
        GeometryReader { area in
            content
                .onPreferenceChange(StripRegions.self) { regions = $0 }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named("stripScroll"))
                        .updating($tracking) { _, current, _ in current = true }
                        .onChanged { value in
                            guard enabled && !cancelled else { return }
                            if moving.isEmpty {
                                guard
                                    let id = regions.first(where: { $0.rect.contains(value.startLocation) })?
                                        .row
                                else {
                                    cancelled = true
                                    return
                                }
                                moving = selected.contains(id) ? selected : [id]
                                orders = Dictionary(uniqueKeysWithValues: sections.map { ($0.day?.id, $0.all) })
                                escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                                    guard event.keyCode == 53 else { return event }
                                    cancelled = true
                                    return nil
                                }
                            }
                            cursor = value.location
                        }
                        .onEnded { value in
                            defer { clear() }
                            guard enabled && !cancelled, let target = destination(value.location, area.size)
                            else { return }
                            move(moving, target.day, target.before)
                        }
                )
                .overlay(alignment: .topLeading) {
                    if !moving.isEmpty && !cancelled {
                        feedback(area.size).allowsHitTesting(false)
                    }
                }
                .onExitCommand { if !moving.isEmpty { cancelled = true } }
                .onChange(of: tracking) { _, active in if !active { clear() } }
                .onChange(of: phase) { _, phase in if phase != .active { clear() } }
                .onDisappear { clear() }
        }.coordinateSpace(name: "stripScroll")
    }

    private func clear() {
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        moving.removeAll()
        orders.removeAll()
        cancelled = false
    }

    private func destination(_ point: CGPoint, _ size: CGSize) -> StripDestination? {
        StripDestination(point: point, size: size, regions: regions, moving: moving, orders: orders)
    }

    private func feedback(_ size: CGSize) -> some View {
        let target = destination(cursor, size)
        let inside = CGRect(origin: .zero, size: size).contains(cursor)
        let threshold = min(58, size.height / 6)
        let speed = inside ? max(0, cursor.y - size.height + threshold) - max(0, threshold - cursor.y) : 0
        let destination = target.flatMap { point in sections.first { $0.day?.id == point.day }?.title }
        return ZStack(alignment: .topLeading) {
            if let target {
                Rectangle().fill(Color.accentColor).frame(width: size.width, height: 3)
                    .position(x: size.width / 2, y: min(size.height - 2, max(2, target.y)))
                Circle().fill(Color.accentColor).frame(width: 9, height: 9)
                    .position(x: 6, y: target.y)
            }
            if inside {
                Text(destination.map { "\(moving.count) 条 → \($0)" } ?? "移到有效位置")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(target != nil ? Color.accentColor : Color.gray, in: Capsule())
                    .shadow(radius: 4, y: 2).fixedSize()
                    .position(x: min(size.width - 72, cursor.x + 75), y: max(17, cursor.y - 21))
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
            .task(id: speed) {
                guard speed != 0 else { return }
                while !Task.isCancelled {
                    viewport.scroll(by: speed * 0.30)
                    do { try await Task.sleep(for: .milliseconds(16)) } catch { break }
                }
            }
    }
}
