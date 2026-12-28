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
    let look = CameraLook()
    @Published var editingID: UUID?
    @Published var choiceName = ""
    @Published var zoom = 1.0
    private var pendingSeek: CMTime?
    private var seekSerial = 0
    init() {
        look.onChange = { [weak self] in self?.transform() }
    }
    @Published var playingList = false
    @Published var photo: NSImage?
    var queue: [(Media, Choice)] = []
    var loadJob: Task<Void, Never>?
    var observer: NSObjectProtocol?
    var monitor: Any?
    func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.pts.count > 1, !self.playingList,
                NSApp.keyWindow?.identifier?.rawValue.contains("main") == true,
                NSApp.keyWindow?.attachedSheet == nil,
                !(NSApp.keyWindow?.firstResponder is NSText),
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            else { return event }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "i": self.mark(false)
            case "o": self.mark(true)
            case " ": self.togglePlayback()
            default: return event
            }
            return nil
        }
    }
    func stop() {
        loadJob?.cancel()
        seekSerial &+= 1
        pendingSeek = nil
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
        look.reset()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
    func open(_ file: Media?, choice: Choice? = nil, run: Bool = false) {
        // Recalling another range on the same verified source needs only a seek.
        // Keep the player's decode state, frame index and thumbnail cache alive.
        if !run, !playingList, let file, let choice, choice.media == file.id,
            file.id == media?.id, file.path == media?.path, file.stamp == media?.stamp,
            pts.count > 1, file.status == .ready, file.verify() == .ready,
            let item = player.currentItem, item.status != .failed {
            media = file
            start = choice.start.cm
            end = choice.end.cm
            choiceName = choice.name
            editingID = choice.id
            seek(choice.start.cm)
            item.forwardPlaybackEndTime = choice.end.cm
            return
        }
        if file?.id != media?.id { zoom = 1 }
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
        editingID = choice?.id
        choiceName = choice?.name ?? ""
        guard let m = file else { look.reset(); return }
        guard m.status == .ready, m.verify() == .ready else {
            look.reset()
            notice = "原片离线或身份变化，请重新核对目录"
            return
        }
        if !m.video {
            look.reset()
            if let img = NSImage(contentsOf: m.url), img.isValid {
                photo = img
            } else {
                notice = "系统无法解码 \(m.url.pathExtension) 文件，请检查格式或 RAW 支持"
            }
            return
        }
        let item = AVPlayerItem(url: m.url)
        player.replaceCurrentItem(with: item)
        look.open(m)
        transform()
        if let choice {
            item.forwardPlaybackEndTime = choice.end.cm
            if run {
                observer = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
                ) { [weak self, weak item] _ in
                    Task { @MainActor in
                        guard let self, let item, self.playingList, self.player.currentItem === item else { return }
                        self.advance()
                    }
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
            } catch is CancellationError {} catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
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
    func tick() -> CMTime {
        if let pendingSeek { return pendingSeek }
        let time = player.currentTime()
        return time.isNumeric ? time : .zero
    }
    func index() -> Int { Probe.position(tick(), pts) }
    func mark(_ out: Bool) { setBoundary(out, frame: index()) }

    // UI out marks include the displayed frame. Choice and XML use the next presentation boundary.
    func setBoundary(_ out: Bool, frame: Int) {
        guard frame >= 0, frame < pts.count - 1, !playingList else { return }
        player.currentItem?.forwardPlaybackEndTime = .invalid
        if out {
            if let start, start >= pts[frame + 1] { self.start = nil }
            end = pts[frame + 1]
        } else {
            if let end, end <= pts[frame] { self.end = nil }
            start = pts[frame]
        }
    }
    var rangeFrames: ClosedRange<Int>? {
        guard let i = boundaryFrame(false), let o = boundaryFrame(true), i <= o else { return nil }
        return i...o
    }
    func boundaryFrame(_ out: Bool) -> Int? {
        guard pts.count > 1, let point = out ? end : start else { return nil }
        if !out { return Probe.position(point, pts) }
        return point >= pts[pts.count - 1] ? pts.count - 2 : max(0, Probe.position(point, pts) - 1)
    }
    func clearRange() {
        start = nil
        end = nil
        choiceName = ""
        editingID = nil
        player.currentItem?.forwardPlaybackEndTime = .invalid
    }
    func seek(_ time: CMTime) {
        guard time.isNumeric, let item = player.currentItem else { return }
        player.pause()
        item.forwardPlaybackEndTime = .invalid
        seekSerial &+= 1
        let request = seekSerial
        pendingSeek = time
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                if self?.seekSerial == request { self?.pendingSeek = nil }
            }
        }
    }
    func step(_ delta: Int) {
        guard pts.count > 1, !playingList else { return }
        seek(pts[max(0, min(pts.count - 2, index() + delta))])
    }
    func togglePlayback() {
        guard let item = player.currentItem, !playingList else { return }
        if player.timeControlStatus != .paused { player.pause(); return }
        if let last = pts.last, tick() >= last { seek(.zero) }
        if item.forwardPlaybackEndTime.isNumeric, tick() >= item.forwardPlaybackEndTime {
            item.forwardPlaybackEndTime = .invalid
        }
        player.play()
    }
    func playRange() {
        guard rangeFrames != nil, let start, let end, let item = player.currentItem, !playingList else { return }
        seek(start)
        item.forwardPlaybackEndTime = end
        player.play()
    }
    func transform() {
        guard let item = player.currentItem else { return }
        // Changing a composition while paused must also redisplay the current frame.
        let old = item.videoComposition
        let composition = look.composition(for: item.asset)
        if old == nil && composition == nil { return }
        item.videoComposition = composition
        if player.timeControlStatus == .paused, item.status == .readyToPlay, !playingList, pendingSeek == nil {
            let time = item.currentTime()
            if time.isNumeric {
                item.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
            }
        }
    }
}
struct PlayerPane: View {
    @ObservedObject var deck: Deck
    @ObservedObject var library: Library
    @State var zoom = false
    var body: some View {
        VStack(spacing: 8) {
            if let m = deck.media {
                if !deck.notice.isEmpty { Text(deck.notice).foregroundStyle(.orange).textSelection(.enabled) }
                if m.video {
                    CameraLookBar(look: deck.look)
                    NativePlayer(player: deck.player).frame(minHeight: 110).background(.black)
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
            } else {
                ContentUnavailableView("选择文件预览", systemImage: "play.rectangle")
            }
        }.controlSize(.small)
    }
    var scale: CGFloat { NSScreen.main?.backingScaleFactor ?? 1 }
}

struct NativePlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .minimal
        view.showsFrameSteppingButtons = true
        view.player = player
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
