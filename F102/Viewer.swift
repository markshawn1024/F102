import AVKit
import CoreImage
import SwiftUI

@MainActor final class Deck: ObservableObject {
    let player = AVPlayer()
    @Published var media: Media?
    @Published var pts: [CMTime] = []
    @Published var start: CMTime?
    @Published var end: CMTime?
    @Published var notice = ""
    @Published var lut: Cube?
    @Published var enabled = false
    @Published var profile = "按文件显示"
    @Published var playingList = false
    @Published var photo: NSImage?
    var queue: [(Media, Choice)] = []
    var loadJob: Task<Void, Never>?
    var observer: NSObjectProtocol?
    var monitor: Any?
    func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.pts.isEmpty, NSApp.keyWindow?.identifier?.rawValue.contains("main") == true,
                NSApp.keyWindow?.attachedSheet == nil,
                !(NSApp.keyWindow?.firstResponder is NSText),
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "i": self.mark(false)
            case "o": self.mark(true)
            default: return event
            }
            return nil
        }
    }
    func stop() {
        loadJob?.cancel()
        queue = []
        playingList = false
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
    func leave() {
        stop()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
    func open(_ file: Media?, choice: Choice? = nil, run: Bool = false) {
        let remaining = queue
        stop()
        if run {
            queue = remaining
            playingList = true
        }
        media = file
        notice = ""
        pts = []
        photo = nil
        start = choice?.start.cm
        end = choice?.end.cm
        guard let m = file else { return }
        guard m.status == .ready, m.verify() == .ready else {
            notice = "原片离线或身份变化，请重新核对目录"
            return
        }
        if !m.video {
            if let img = NSImage(contentsOf: m.url), img.isValid {
                photo = img
            } else {
                notice = "系统无法解码 \(m.url.pathExtension) 文件，请检查格式或 RAW 支持"
            }
            return
        }
        let item = AVPlayerItem(url: m.url)
        player.replaceCurrentItem(with: item)
        transform()
        if let choice {
            item.forwardPlaybackEndTime = choice.end.cm
            if run {
                observer = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in self?.advance() }
                }
            }
            player.seek(to: choice.start.cm, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if run { player.play() }
        loadJob = Task {
            do {
                let times = try await Probe.frames(m)
                try Task.checkCancellation()
                pts = times
            } catch is CancellationError {} catch { notice = error.localizedDescription }
        }
    }
    func advance() {
        guard !queue.isEmpty else {
            playingList = false
            player.pause()
            return
        }
        let next = queue.removeFirst()
        open(next.0, choice: next.1, run: true)
    }
    func tick() -> CMTime { player.currentTime().isNumeric ? player.currentTime() : .zero }
    func index() -> Int { Probe.position(tick(), pts) }
    func mark(_ out: Bool) {
        guard pts.count > 1, !playingList else { return }
        player.currentItem?.forwardPlaybackEndTime = .invalid
        if out { end = pts[index() + 1] } else { start = pts[index()] }
    }
    func seek(_ time: CMTime) {
        player.pause()
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func step(_ delta: Int) {
        guard pts.count > 1 else { return }
        seek(pts[max(0, min(pts.count - 2, index() + delta))])
    }
    func transform() {
        guard let item = player.currentItem else { return }
        guard enabled, let lut else {
            item.videoComposition = nil
            return
        }
        let raw = profile.hasPrefix("Sony")
        let context = raw ? CIContext(options: [.workingColorSpace: NSNull()]) : CIContext()
        item.videoComposition = AVVideoComposition(
            asset: item.asset,
            applyingCIFiltersWithHandler: { request in
                request.finish(with: lut.apply(request.sourceImage), context: context)
            })
    }
    func importCube() {
        let panel = NSOpenPanel()
        if panel.runModal() == .OK, let url = panel.url {
            do {
                guard url.pathExtension.lowercased() == "cube" else { throw Problem("请选择 .cube 文件") }
                lut = try Cube(String(contentsOf: url, encoding: .utf8))
                enabled = true
                notice = ""
            } catch {
                notice = error.localizedDescription
                lut = nil
                enabled = false
            }
            transform()
        }
    }
}
struct PlayerPane: View {
    @ObservedObject var deck: Deck
    @ObservedObject var library: Library
    @State var zoom = false
    @State var marker = ""
    var body: some View {
        VStack(spacing: 8) {
            if let m = deck.media {
                if !deck.notice.isEmpty { Text(deck.notice).foregroundStyle(.orange).textSelection(.enabled) }
                if m.video {
                    NativePlayer(player: deck.player).frame(minHeight: 150).background(.black)
                    TimelineView(.periodic(from: .now, by: 0.15)) { _ in
                        let i = deck.index()
                        HStack {
                            Text(String(format: "相对 %.3f s", deck.tick().seconds))
                            Text(
                                m.tech.sourceFrame == nil ? "无源码 · 相对帧 \(i)" : "源 " + m.tech.timecode(Int64(i)))
                            if deck.player.currentItem?.status == .failed { Text("解码失败").foregroundStyle(.red) }
                        }.font(.caption.monospacedDigit())
                    }
                    HStack {
                        Button {
                            deck.step(-1)
                        } label: {
                            Image(systemName: "backward.frame.fill")
                        }
                        Button {
                            deck.step(1)
                        } label: {
                            Image(systemName: "forward.frame.fill")
                        }
                        Button("I 入点") { deck.mark(false) }
                        Button("O 出点") { deck.mark(true) }.help("包含当前帧，保存下一帧边界")
                        Menu("保存选段") {
                            Button("仅保存") { save(m, false) }
                            Button("保存并加入精选") { save(m, true) }
                        }.fixedSize()
                    }.disabled(deck.pts.isEmpty || deck.playingList)
                    HStack {
                        Text(
                            deck.pts.isEmpty
                                ? "等待帧索引" : "I \(number(deck.start))   O \(number(deck.end))  · 含所选帧"
                        ).font(.caption)
                        TextField("时间点", text: $marker)
                        Button("标记") {
                            library.catalog.points.append(
                                Point(media: m.id, time: Tick(deck.pts[deck.index()]), text: marker))
                            marker = ""
                        }.disabled(deck.pts.isEmpty)
                    }
                    HStack {
                        Button("导入 LUT") { deck.importCube() }
                        Picker("输入", selection: $deck.profile) {
                            Text("按文件显示").tag("按文件显示")
                            Text("Sony S-Log3 / S-Gamut3.Cine").tag("Sony Log")
                        }.labelsHidden().onChange(of: deck.profile) { _, _ in deck.transform() }
                        Toggle("LUT", isOn: $deck.enabled).toggleStyle(.button).disabled(deck.lut == nil)
                            .onChange(of: deck.enabled) { _, _ in deck.transform() }
                    }
                } else if let image = deck.photo {
                    if zoom {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: image).resizable().frame(
                                width: CGFloat(m.tech.width) / scale, height: CGFloat(m.tech.height) / scale)
                        }
                    } else {
                        Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
                    }
                    Button(zoom ? "适应窗口" : "100%") { zoom.toggle() }
                } else {
                    Spacer()
                }
                if deck.playingList { Button("停止连续预览 · " + m.label) { deck.open(library.selected) } }
            } else {
                ContentUnavailableView("选择文件预览", systemImage: "play.rectangle")
            }
        }.controlSize(.small)
    }
    var scale: CGFloat { NSScreen.main?.backingScaleFactor ?? 1 }
    func number(_ t: CMTime?) -> String { t.map { String(format: "%.3f", $0.seconds) } ?? "—" }
    func save(_ m: Media, _ include: Bool) {
        guard let i = deck.start, let o = deck.end else {
            library.error = "先标记入点和出点"
            return
        }
        do { try library.addChoice(m, i, o, include: include) } catch {
            library.error = error.localizedDescription
        }
    }
}

struct NativePlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFrameSteppingButtons = true
        view.player = player
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
