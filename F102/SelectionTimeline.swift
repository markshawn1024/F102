import AVFoundation
import SwiftUI

enum SelectionTime {
    static func elapsed(_ time: CMTime) -> String {
        guard time.isNumeric else { return "—" }
        let ms = Int((max(0, time.seconds) * 1_000).rounded())
        let minutes = ms / 60_000
        let tail = String(format: "%02d:%02d.%03d", minutes % 60, ms / 1_000 % 60, ms % 1_000)
        return minutes < 60 ? tail : String(format: "%02d:", minutes / 60) + tail
    }
    static func brief(_ choice: Choice) -> String {
        elapsed(choice.start.cm) + " · " + String(format: "%.3f 秒", choice.length.seconds)
    }
    static func label(_ file: Media, frame: Int, time: CMTime) -> String {
        if file.tech.sourceFrame != nil && !file.tech.variable { return file.tech.timecode(Int64(frame)) }
        return elapsed(time)
    }
}

struct SelectionTimeline: View {
    @ObservedObject var deck: Deck
    @ObservedObject var library: Library
    let file: Media
    let onSelect: (Choice) -> Void
    @State private var marking = false
    @State private var marker = ""
    @State private var markerTime: CMTime = .zero
    @FocusState private var naming: Bool

    private var ready: Bool { deck.pts.count > 1 && !deck.playingList }
    private var editing: Choice? {
        library.catalog.choices.first { $0.id == deck.editingID && $0.media == file.id }
    }
    private var canSave: Bool { ready && deck.rangeFrames != nil && !library.locked }
    private var inReel: Bool {
        guard let id = deck.editingID else { return false }
        return library.catalog.reels[library.catalog.reel].order.contains(id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("选片时间线", systemImage: "film").font(.headline).fixedSize()
                Text(file.file).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(file.path).frame(maxWidth: 185, alignment: .leading)
                Spacer(minLength: 0)
                if deck.playingList {
                    Button("停止连续预览") { deck.open(library.selected) }
                } else {
                    SourceTransport(deck: deck, file: file).disabled(!ready)
                    Button {
                        deck.player.pause()
                        markerTime = deck.pts[deck.index()]
                        marking = true
                    } label: { Image(systemName: "flag") }
                        .help("在当前帧添加标记").disabled(!ready)
                        .popover(isPresented: $marking) { markerEditor }
                }
                Spacer(minLength: 0)
                zoomControls
            }
            .controlSize(.small).padding(.horizontal, 14).frame(height: 34)
            SourceFilmstrip(deck: deck, library: library, zoom: $deck.zoom, onSelect: onSelect)
                .frame(height: 120)
                .allowsHitTesting(ready)
                .overlay {
                    if deck.pts.isEmpty {
                        Text(deck.notice.isEmpty ? "正在读取视频帧…" : deck.notice)
                            .font(.caption).foregroundStyle(.white)
                            .padding(6).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            if deck.playingList {
                Text("连续预览中 · " + deck.choiceName).lineLimit(1).frame(height: 42)
            } else {
                ViewThatFits(in: .horizontal) {
                    selectionControls(compact: false)
                    selectionControls(compact: true)
                }.padding(.horizontal, 12).frame(height: 42)
            }
        }
        .font(.callout)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var zoomControls: some View {
        HStack(spacing: 7) {
            Button { deck.zoom = max(1, deck.zoom / 2) } label: {
                Image(systemName: "minus.magnifyingglass")
            }.disabled(deck.zoom <= 1).help("缩小时间线")
            Slider(value: Binding(get: { log2(deck.zoom) }, set: { deck.zoom = pow(2, $0) }), in: 0...5)
                .frame(width: 88).accessibilityLabel("时间线缩放")
                .accessibilityValue(String(format: "%.1f 倍", deck.zoom))
            Button { deck.zoom = min(32, deck.zoom * 2) } label: {
                Image(systemName: "plus.magnifyingglass")
            }.disabled(deck.zoom >= 32).help("放大时间线")
            Button("适合") { deck.zoom = 1 }.help("显示整条原片")
        }.buttonStyle(.borderless).fixedSize()
    }

    private func boundary(_ out: Bool) -> some View {
        let frame = deck.boundaryFrame(out)
        let key = out ? "O" : "I"
        let title = out ? "出点" : "入点"
        return HStack(spacing: 5) {
            Button { deck.mark(out) } label: {
                Text(key + " " + title).fontWeight(.medium)
            }
            .help(out ? "按 O 标记出点，包含当前帧" : "按 I 标记入点")
            .disabled(!ready)
            Button {
                if let frame { deck.seek(deck.pts[frame]) }
            } label: {
                Text(frame.map { SelectionTime.label(file, frame: $0, time: deck.pts[$0]) } ?? "—")
                    .font(.system(size: 11, design: .monospaced)).frame(minWidth: 60)
            }.disabled(frame == nil).buttonStyle(.plain)
                .help("跳到" + title + (out ? "（含该帧）" : ""))
        }.fixedSize()
    }

    private var duration: String {
        if let range = deck.rangeFrames, let a = deck.start, let b = deck.end {
            return String(format: "%.3f 秒 · %d 帧", (b - a).seconds, range.count)
        }
        if deck.start != nil { return "按 O 定出点" }
        if deck.end != nil { return "按 I 定入点" }
        return "⇧ 拖动选段"
    }

    private func selectionControls(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            boundary(false)
            boundary(true)
            if !compact {
                Text(duration).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            Button { deck.playRange() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.rectangle")
                    if compact, let a = deck.start, let b = deck.end {
                        Text(String(format: "%.3f 秒", (b - a).seconds)).monospacedDigit()
                    }
                }.fixedSize()
            }.disabled(!canSave).help("从入点预览至出点 · " + duration)
            Button {
                deck.clearRange()
                library.catalog.lastChoice = nil
                naming = false
            } label: {
                Label("新选段", systemImage: "plus").labelStyle(.titleAndIcon)
            }.help("清除当前入出点，开始新选段。已保存的片段保留。")
            HStack(spacing: 5) {
                if !compact { Text("片段名").foregroundStyle(.secondary).fixedSize() }
                TextField(editing?.name ?? library.nextChoiceName(file), text: $deck.choiceName)
                    .textFieldStyle(.roundedBorder).focused($naming)
                    .frame(minWidth: compact ? 84 : 134)
                    .accessibilityLabel("片段名称")
                    .help("命名选段，按回车保存。原片文件名保持不变。")
                    .onSubmit { if canSave { save(include: false) } }
            }
            Button(editing == nil ? "保存选段" : "更新选段") { save(include: false) }
                .buttonStyle(.borderedProminent).disabled(!canSave)
            Button {
                save(include: true)
            } label: {
                Label(inReel ? "已在精选" : "加入精选", systemImage: inReel ? "star.fill" : "star")
            }.help("保存并加入当前精选清单").disabled(!canSave || inReel)
        }.lineLimit(1).controlSize(.small)
    }

    private func save(include: Bool) {
        guard canSave, let start = deck.start, let end = deck.end else { return }
        do {
            let result = try library.saveChoice(file, start, end, name: deck.choiceName,
                replacing: deck.editingID, include: include)
            deck.editingID = result.id
            deck.choiceName = result.name
            naming = false
        } catch { library.error = error.localizedDescription }
    }

    private var markerEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("标记 · " + SelectionTime.elapsed(markerTime), systemImage: "flag")
            TextField("标记内容", text: $marker)
            HStack {
                Spacer()
                Button("取消") { marking = false }.keyboardShortcut(.cancelAction)
                Button("添加标记") {
                    let text = marker.trimmingCharacters(in: .whitespacesAndNewlines)
                    library.catalog.points.append(Point(media: file.id, time: Tick(markerTime),
                        text: text.isEmpty ? "标记" : text))
                    marker = ""
                    marking = false
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(14).frame(width: 280)
    }
}

private struct SourceTransport: View {
    @ObservedObject var deck: Deck
    let file: Media
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { _ in
            let i = deck.index()
            let time = deck.pts.indices.contains(i) ? deck.pts[i] : .zero
            HStack(spacing: 12) {
                Button { deck.step(-1) } label: { Image(systemName: "backward.frame.fill") }.help("上一帧")
                Button { deck.togglePlayback() } label: {
                    Image(systemName: deck.player.timeControlStatus == .paused ? "play.fill" : "pause.fill")
                        .frame(width: 16)
                }.help("播放 / 暂停（空格）")
                Button { deck.step(1) } label: { Image(systemName: "forward.frame.fill") }.help("下一帧")
                if deck.player.currentItem?.status == .failed {
                    Text("解码失败").foregroundStyle(.red)
                } else {
                    Text((file.tech.sourceFrame == nil ? "相对 " : "源 ") +
                         SelectionTime.label(file, frame: i, time: time))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .help("相对帧 " + String(i))
                }
            }.buttonStyle(.borderless).fixedSize()
        }
    }
}
