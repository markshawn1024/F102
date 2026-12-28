import AVFoundation
import SwiftUI

/// Coordinates describe the source clip, never the filtered selection or the display frame rate.
struct FilmstripScale {
    let width: CGFloat
    let times: [CMTime]

    var duration: Double { times.last?.seconds ?? 0 }
    var valid: Bool { width > 0 && times.count > 1 && duration.isFinite && duration > 0 }
    func x(_ time: CMTime) -> CGFloat {
        guard valid, time.isNumeric else { return 0 }
        return width * CGFloat(min(1, max(0, time.seconds / duration)))
    }
    func frame(_ x: CGFloat) -> Int {
        guard valid else { return 0 }
        // Compare mapped positions so that a click on the exact boundary of a
        // fractional-rate frame cannot round backwards by a nanosecond.
        var lo = 0
        var hi = times.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if self.x(times[mid]) <= x { lo = mid } else { hi = mid }
        }
        return lo
    }

    // The right edge is exclusive, while the user drags and sees the last included frame.
    func boundary(_ x: CGFloat, out: Bool) -> Int {
        guard valid else { return 0 }
        let i = frame(x)
        let nearest = x < (self.x(times[i]) + self.x(times[i + 1])) / 2 ? i : i + 1
        return max(0, min(times.count - 2, nearest - (out ? 1 : 0)))
    }
    func interval(minimumPixels: CGFloat) -> Double {
        guard valid else { return 1 }
        let target = max(0.001, Double(minimumPixels / width) * duration)
        let unit = pow(10, floor(log10(target)))
        return ([1.0, 2, 5, 10].first { $0 * unit >= target } ?? 10) * unit
    }
    static func origin(anchor: CGFloat, oldWidth: CGFloat, newWidth: CGFloat, viewport: NSRect) -> CGFloat {
        let fraction = anchor / max(1, oldWidth)
        return max(0, min(newWidth - viewport.width, newWidth * fraction - (anchor - viewport.minX)))
    }
}

@MainActor
struct SourceFilmstrip: NSViewRepresentable {
    @ObservedObject var deck: Deck
    @ObservedObject var library: Library
    @ObservedObject private var look: CameraLook
    @Binding var zoom: Double
    let onSelect: (Choice) -> Void

    init(deck: Deck, library: Library, zoom: Binding<Double>, onSelect: @escaping (Choice) -> Void) {
        self.deck = deck
        self.library = library
        self.look = deck.look
        self._zoom = zoom
        self.onSelect = onSelect
    }

    func makeNSView(context: Context) -> FilmstripScroll {
        let scroll = FilmstripScroll()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 6
        scroll.layer?.masksToBounds = true
        scroll.documentView = scroll.track
        scroll.track.setAccessibilityElement(true)
        scroll.track.setAccessibilityRole(.group)
        scroll.track.setAccessibilityLabel("原片缩略图时间线")
        scroll.track.setAccessibilityHelp("拖动播放头定位，按住 Shift 拖动选择范围，拖动 I 或 O 调整边界。右键查看所有选段和标记。")
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            scroll.track, selector: #selector(FilmstripTrack.visibleTilesDidChange),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }
    func updateNSView(_ scroll: FilmstripScroll, context: Context) {
        let track = scroll.track
        track.select = onSelect
        track.zoomTo = { [binding = $zoom] in binding.wrappedValue = $0 }
        track.update(deck, library: library, token: look.token)
        scroll.fit(zoom)
    }
    static func dismantleNSView(_ view: FilmstripScroll, coordinator: ()) {
        NotificationCenter.default.removeObserver(view.track)
        view.track.disconnect()
    }
}

final class FilmstripScroll: NSScrollView {
    let track = FilmstripTrack()
    private var factor: Double = 1
    override func layout() {
        super.layout()
        fit(factor)
    }
    func fit(_ zoom: Double) {
        factor = min(32, max(1, zoom))
        let viewport = contentView.bounds
        guard viewport.width > 0, viewport.height > 0 else { return }
        defer { track.revealNewItem(in: contentView.bounds) }
        let size = NSSize(width: viewport.width * factor, height: viewport.height)
        guard size != track.frame.size else { return }
        let pin = track.anchorX ?? track.cursorX
        let anchor = pin >= viewport.minX && pin <= viewport.maxX ? pin : viewport.midX
        let x = FilmstripScale.origin(
            anchor: anchor, oldWidth: track.bounds.width, newWidth: size.width, viewport: viewport)
        track.anchorX = nil
        track.setFrameSize(size)
        track.scroll(NSPoint(x: x, y: 0))
        track.visibleTilesDidChange()
        track.needsDisplay = true
    }
}

final class FilmstripTrack: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var select: ((Choice) -> Void)?
    var zoomTo: ((Double) -> Void)?
    var anchorX: CGFloat?
    private weak var deck: Deck?
    private weak var item: AVPlayerItem?
    private var needsReveal = true
    private var displayedChoice: UUID?
    private var mediaID: UUID?
    private var token = ""
    private var choices: [Choice] = []
    private var points: [Point] = []
    private var timeObserver: (AVPlayer, Any)?
    private var current: CMTime = .zero
    private var requested: CMTime?
    private var scale: FilmstripScale { FilmstripScale(width: bounds.width, times: deck?.pts ?? []) }
    var cursorX: CGFloat { scale.x(requested ?? current) }

    private let gold = NSColor(red: 1, green: 0.79, blue: 0.2, alpha: 1)
    private let marker = NSColor(red: 0.84, green: 0.63, blue: 1, alpha: 1)
    private var film: NSRect { NSRect(x: 0, y: 22, width: bounds.width, height: max(16, bounds.height - 57)) }
    private(set) var tiles: [Int: CGImage] = [:]
    private var pending = Set<Int>()
    private var missing = Set<Int>()
    private var loader: Task<Void, Never>?
    private var generator: AVAssetImageGenerator?
    private var generation = 0
    private var tileCount: Int { Int(min(65_536, max(1, (bounds.width / 94).rounded()))) }
    private var tileWidth: CGFloat { bounds.width / CGFloat(tileCount) }

    func update(_ deck: Deck, library: Library, token: String) {
        if self.deck !== deck {
            disconnect()
            self.deck = deck
            let player = deck.player
            let handle = player.addPeriodicTimeObserver(
                forInterval: CMTime(value: 1, timescale: 30), queue: .main
            ) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.advance() }
            }
            timeObserver = (player, handle)
        }
        let changed = mediaID != deck.media?.id
        let replacingItem = changed || item !== deck.player.currentItem
        if displayedChoice != deck.editingID {
            displayedChoice = deck.editingID
            if displayedChoice != nil { needsReveal = true }
        }
        if replacingItem {
            item = deck.player.currentItem
            needsReveal = true
        }
        if replacingItem || self.token != token || (item == nil && generator != nil) {
            cancelRequests()
            tiles.removeAll()
            missing.removeAll()
            self.token = token
            if let asset = deck.player.currentItem?.asset {
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 240, height: 164)
                gen.requestedTimeToleranceBefore = .zero
                gen.requestedTimeToleranceAfter = .zero
                gen.videoComposition = deck.look.composition(for: asset)
                generator = gen
            } else {
                generator = nil
            }
        }
        if changed {
            mediaID = deck.media?.id
            drag = nil
            requested = nil
            scroll(.zero)
        }
        current = deck.tick()
        choices = library.catalog.choices.filter { $0.media == mediaID }.sorted { $0.start.cm < $1.start.cm }
        points = library.catalog.points.filter { $0.media == mediaID }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        visibleTilesDidChange()
    }
    // Wait for both the source timestamps and the final scaled document width.
    func revealNewItem(in viewport: NSRect) {
        guard needsReveal, scale.valid, viewport.width > 0, let deck else { return }
        needsReveal = false
        let x = scale.x(deck.tick())
        guard x < viewport.minX || x > viewport.maxX - 2 else { return }
        scroll(NSPoint(x: max(0, x - viewport.width * 0.15), y: 0))
        visibleTilesDidChange()
    }
    func disconnect() {
        if let (player, observer) = timeObserver { player.removeTimeObserver(observer) }
        timeObserver = nil
        cancelRequests()
        generator = nil
        item = nil
        deck = nil
        mediaID = nil
    }
    private func advance() {
        guard let deck, scale.valid, drag == nil else { return }
        let prior = cursorX
        current = deck.tick()
        let x = cursorX
        if (deck.player.rate != 0 || abs(prior - x) > 1) && (x < visibleRect.minX || x > visibleRect.maxX - 2) {
            scroll(NSPoint(x: max(0, x - visibleRect.width * 0.15), y: 0))
        }
        for p in [prior, x] {
            setNeedsDisplay(NSRect(x: p - 7, y: 0, width: 14, height: bounds.height))
        }
    }
    private func cancelRequests() {
        generation &+= 1
        loader?.cancel()
        generator?.cancelAllCGImageGeneration()
        loader = nil
        pending.removeAll()
    }
    private func visibleIndices() -> Range<Int> {
        // AppKit can report an unbounded visibleRect during view reparenting.
        // Intersect in points before converting to integer tile indices.
        let r = visibleRect.intersection(bounds)
        guard tileWidth.isFinite, tileWidth > 0, !r.isEmpty, r.minX.isFinite, r.maxX.isFinite else {
            return 0..<0
        }
        let lo = max(0, min(tileCount, Int(floor(r.minX / tileWidth)) - 1))
        let hi = min(tileCount, Int(ceil(r.maxX / tileWidth)) + 1)
        return lo..<max(lo, hi)
    }
    private func sample(_ tile: Int) -> Int { scale.frame((CGFloat(tile) + 0.5) * tileWidth) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelRequests() } else { visibleTilesDidChange() }
    }

    /// Request only the visible tiles and one neighbour on each side. The cache is keyed
    /// by the actual source frame and is invalidated when the media or LUT changes.
    @objc func visibleTilesDidChange() {
        guard let generator, let deck, scale.valid, bounds.width > 0, window != nil else { return }
        let visible = Set(visibleIndices().map(sample))
        if loader != nil {
            if !visible.isDisjoint(with: pending) { return }
            cancelRequests()
        }
        if tiles.count > max(96, visible.count * 3) { tiles = tiles.filter { visible.contains($0.key) } }
        let needed = visible.filter { tiles[$0] == nil && !missing.contains($0) }
        guard !needed.isEmpty else { return }
        pending = needed
        let frames = deck.pts
        let times = needed.sorted().map { frames[$0] }
        let version = generation
        loader = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            for await result in generator.images(for: times) {
                guard let self, !Task.isCancelled, self.generation == version else { return }
                switch result {
                case .success(let time, let image, _):
                    let index = Probe.position(time, frames)
                    self.tiles[index] = image
                    self.pending.remove(index)
                    self.needsDisplay = true
                case .failure(let time, _):
                    self.missing.insert(Probe.position(time, frames))
                }
            }
            guard let self, self.generation == version, !Task.isCancelled else { return }
            self.missing.formUnion(self.pending)
            self.pending.removeAll()
            self.loader = nil
            self.needsDisplay = true
            self.visibleTilesDidChange()
        }
    }

    private func label(_ value: String, _ rect: NSRect, color: NSColor = .white, bold: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: bold ? .semibold : .regular)
        (value as NSString).draw(
            in: rect,
            withAttributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style,
            ])
    }
    private func rect(_ r: NSRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        if radius == 0 {
            r.fill()
        } else {
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        }
    }
    private func ruler() {
        let step = scale.interval(minimumPixels: 76)
        let dx = CGFloat(step / scale.duration) * bounds.width / 5
        let viewport = visibleRect.intersection(bounds)
        guard dx > 0, dx.isFinite, !viewport.isEmpty else { return }
        let start = max(0, Int(viewport.minX / dx) - 5)
        let finish = Int(viewport.maxX / dx) + 1
        for index in start...max(start, finish) {
            let x = (CGFloat(index) * dx).rounded()
            let major = index.isMultiple(of: 5)
            rect(
                NSRect(x: x, y: major ? 13 : 17, width: 1, height: major ? 8 : 4),
                .white.withAlphaComponent(0.38))
            if major && x < bounds.width - 46 {
                let ms = Int((Double(index / 5) * step * 1000).rounded())
                let seconds = ms / 1000
                var text = String(format: "%02d:%02d", seconds / 60, seconds % 60)
                if step < 1 { text += String(format: ".%03d", ms % 1000) }
                label(
                    text, NSRect(x: x + 4, y: 1, width: 71, height: 14), color: NSColor(white: 0.78, alpha: 1))
            }
        }
    }
    private func drawThumbnails() {
        let tw = tileWidth
        for i in visibleIndices() {
            let left = (CGFloat(i) * tw).rounded()
            let right = (CGFloat(i + 1) * tw).rounded()
            let box = NSRect(x: left, y: film.minY, width: right - left - 1, height: film.height)
            if let image = tiles[sample(i)] {
                let size = NSSize(width: image.width, height: image.height)
                let ratio = min(size.width / box.width, size.height / box.height)
                let crop = NSRect(origin: .zero, size: size).insetBy(
                    dx: (size.width - box.width * ratio) / 2, dy: (size.height - box.height * ratio) / 2)
                NSImage(cgImage: image, size: size).draw(
                    in: box, from: crop, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                rect(box, NSColor(white: 0.21, alpha: 1))
                if missing.contains(sample(i)) {
                    label("无预览", box.insetBy(dx: 6, dy: 7), color: .lightGray)
                }
            }
        }
    }
    private func handle(_ x: CGFloat, out: Bool) -> NSRect {
        let left = out ? x - 14 : x
        return NSRect(
            x: max(0, min(bounds.width - 14, left)), y: out ? film.maxY - 19 : film.minY, width: 14, height: 19)
    }
    private func drawRange() {
        guard let deck, deck.start != nil || deck.end != nil else { return }
        let a = deck.start.map(scale.x) ?? 0
        let b = deck.end.map(scale.x) ?? bounds.width
        let shade = NSColor.black.withAlphaComponent(0.53)
        rect(NSRect(x: 0, y: film.minY, width: a, height: film.height), shade)
        rect(NSRect(x: b, y: film.minY, width: bounds.width - b, height: film.height), shade)
        let bar = deck.start == nil || deck.end == nil ? gold.withAlphaComponent(0.45) : gold
        for y in [film.minY, film.maxY - 2] {
            rect(NSRect(x: a, y: y, width: max(1, b - a), height: 2), bar)
        }
        for (time, out) in [(deck.start, false), (deck.end, true)] {
            guard let time else { continue }
            let x = scale.x(time)
            rect(NSRect(x: min(x, bounds.width - 2), y: film.minY, width: 2, height: film.height), gold)
            let tag = handle(x, out: out)
            rect(tag, gold, radius: 3)
            label(out ? "O" : "I", tag.insetBy(dx: out ? 3 : 5, dy: 3), color: .black, bold: true)
        }
    }
    // Use two lanes for overlaps, with the selected span first. The context menu
    // keeps every saved range reachable even when several are exactly coincident.
    private func lanes() -> [(Choice, NSRect)] {
        let visible = visibleRect
        var occupied: [[NSRect]] = [[], []]
        var layout: [(Choice, NSRect)] = []
        let active = deck?.editingID
        let order = choices.filter { $0.id == active } + choices.filter { $0.id != active }
        for c in order {
            let a = scale.x(c.start.cm)
            let b = scale.x(c.end.cm)
            if b < visible.minX || a > visible.maxX { continue }
            let width = max(5, b - a)
            for row in 0...1 {
                let chip = NSRect(
                    x: min(bounds.width - width, a), y: film.maxY + 3 + 16 * CGFloat(row), width: width,
                    height: 14)
                if occupied[row].allSatisfy({ !$0.intersects(chip) }) {
                    occupied[row].append(chip)
                    layout.append((c, chip))
                    break
                }
            }
        }
        return layout
    }
    private func drawSaved() {
        let layout = lanes()
        if choices.isEmpty {
            label(
                "⇧ 拖动划选范围  ·  拖动 I / O 微调边界",
                NSRect(
                    x: visibleRect.minX + 9, y: film.maxY + 10,
                    width: visibleRect.width - 18, height: 15), color: .lightGray)
        }
        for (choice, area) in layout {
            let active = deck?.editingID == choice.id
            let blue = NSColor(red: 0.14, green: 0.36, blue: 0.59, alpha: 1)
            let bg = active ? gold : blue
            let fg = active ? NSColor.black : .white
            rect(area.insetBy(dx: 0.5, dy: 0), bg, radius: 3)
            let name = choice.name.isEmpty ? "未命名" : choice.name
            let shown = area.intersection(visibleRect)
            if shown.width > 20 {
                label(name, shown.insetBy(dx: 4, dy: 0.5), color: fg, bold: active)
            } else if area.width <= 20 {
                let stop =
                    layout.filter { $0.1.minY == area.minY && $0.1.minX >= area.maxX }.map { $0.1.minX }.min()
                    ?? bounds.maxX
                if stop - area.maxX > 24 {
                    label(
                        name, NSRect(x: area.maxX + 4, y: area.minY, width: stop - area.maxX - 6, height: 14),
                        color: bg.blended(withFraction: 0.55, of: .white) ?? .white)
                }
            }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        rect(dirtyRect, NSColor(red: 0.105, green: 0.113, blue: 0.13, alpha: 1))
        guard scale.valid else { return }
        ruler()
        drawThumbnails()
        drawSaved()
        let x = min(bounds.width - 1, max(1, cursorX.rounded()))
        rect(NSRect(x: x - 1.5, y: 9, width: 3, height: film.maxY - 9), .black.withAlphaComponent(0.5))
        rect(NSRect(x: x - 0.5, y: 9, width: 1.5, height: film.maxY - 9), .white)
        rect(NSRect(x: x - 4, y: 0, width: 8, height: 11), .systemRed, radius: 2)
        drawRange()
        for p in points {
            let x = scale.x(p.time.cm)
            let flag = NSBezierPath()
            flag.move(to: NSPoint(x: x - 5, y: film.minY - 9))
            flag.line(to: NSPoint(x: x + 5, y: film.minY - 9))
            flag.line(to: NSPoint(x: x, y: film.minY))
            flag.close()
            marker.setFill()
            flag.fill()
        }
    }

    private enum Drag {
        case seek
        case edge(out: Bool, offset: CGFloat)
        case range(Int)
    }
    private var drag: Drag?
    private func boundary(at p: NSPoint) -> Bool? {
        guard film.contains(p), let deck else { return nil }
        let a = deck.start.map(scale.x)
        let b = deck.end.map(scale.x)
        if let a, handle(a, out: false).contains(p) { return false }
        if let b, handle(b, out: true).contains(p) { return true }
        let first = a.map { abs($0 - p.x) } ?? .infinity
        let last = b.map { abs($0 - p.x) } ?? .infinity
        return min(first, last) <= 6 ? last < first : nil
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        guard scale.valid, let deck, !deck.playingList else { return }
        for (t, out) in [(deck.start, false), (deck.end, true)] {
            guard let t else { continue }
            let x = scale.x(t)
            for area in [handle(x, out: out), NSRect(x: x - 5, y: film.minY, width: 10, height: film.height)]
            where area.intersects(visibleRect) {
                addCursorRect(area.intersection(visibleRect), cursor: .resizeLeftRight)
            }
        }
        for (_, area) in lanes() { addCursorRect(area.intersection(visibleRect), cursor: .pointingHand) }
    }
    override func mouseDown(with event: NSEvent) {
        guard let deck, !deck.playingList, scale.valid else { return }
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        if p.y > film.maxY, let (choice, _) = lanes().first(where: { $0.1.contains(p) }) {
            select?(choice)
            return
        }
        if p.y < film.minY, let point = points.first(where: { abs(scale.x($0.time.cm) - p.x) < 6 }) {
            deck.seek(point.time.cm)
            return
        }
        if event.modifierFlags.contains(.shift) {
            let index = scale.frame(p.x)
            deck.clearRange()
            drag = .range(index)
        } else if let out = boundary(at: p), let time = out ? deck.end : deck.start {
            drag = .edge(out: out, offset: scale.x(time) - p.x)
        } else {
            drag = .seek
        }
        move(to: p.x)
    }
    override func mouseDragged(with event: NSEvent) {
        guard drag != nil else { return }
        autoscroll(with: event)
        move(to: convert(event.locationInWindow, from: nil).x)
    }
    private func move(to x: CGFloat) {
        guard let deck, let drag, scale.valid, !deck.playingList else { return }
        var index = scale.frame(x)
        switch drag {
        case .seek: break
        case .edge(let out, let offset):
            index = scale.boundary(x + offset, out: out)
            if out, let first = deck.boundaryFrame(false) { index = max(index, first) }
            if !out, let last = deck.boundaryFrame(true) { index = min(index, last) }
            deck.setBoundary(out, frame: index)
        case .range(let origin):
            deck.setBoundary(false, frame: min(index, origin))
            deck.setBoundary(true, frame: max(index, origin))
        }
        let time = deck.pts[index]
        if requested != time {
            requested = time
            deck.seek(time)
            needsDisplay = true
        }
    }
    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        current = requested ?? current
        requested = nil
        drag = nil
        needsDisplay = true
    }
    override func magnify(with event: NSEvent) {
        guard let deck else { return }
        let next = min(32, max(1, deck.zoom * (1 + event.magnification)))
        guard next != deck.zoom else { return }
        anchorX = convert(event.locationInWindow, from: nil).x
        zoomTo?(next)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let deck, !deck.playingList else { return nil }
        let menu = NSMenu()
        for c in choices {
            let item = menu.addItem(
                withTitle: c.name.isEmpty ? "未命名选段" : c.name, action: #selector(recall(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.id
            item.state = deck.editingID == c.id ? .on : .off
        }
        if !points.isEmpty && !choices.isEmpty { menu.addItem(.separator()) }
        for p in points {
            let item = menu.addItem(withTitle: "⚑ " + p.text, action: #selector(recall(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = p.id
        }
        return menu.items.isEmpty ? nil : menu
    }
    @objc private func recall(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        if let c = choices.first(where: { $0.id == id }) { select?(c) }
        if let p = points.first(where: { $0.id == id }) { deck?.seek(p.time.cm) }
    }
}
