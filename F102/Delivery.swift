import AVFoundation
import AppKit
import Foundation

enum Target: String, CaseIterable {
    case final = "Final Cut Pro"
    case resolve = "DaVinci Resolve"
    var version: String {
        let paths =
            self == .final
            ? ["Final Cut Pro Creator Studio", "Final Cut Pro"]
            : ["DaVinci Resolve/DaVinci Resolve", "DaVinci Resolve"]
        for path in paths {
            if let version = Bundle(path: "/Applications/\(path).app")?.infoDictionary?[
                "CFBundleShortVersionString"] as? String
            {
                return version
            }
        }
        return self == .final ? "未检测到 · FCPXML 1.10" : "未检测到 · 按 Resolve 20 的 Final Cut Pro 7 XML 路径"
    }
}
enum Scope: String, CaseIterable {
    case reel = "当前精选时间线"
    case all = "整个素材库"
    case selected = "选中文件"
    case filtered = "当前筛选或集合快照"
}
extension CMTime {
    var xml: String {
        var a = abs(value)
        var b = Int64(timescale)
        while b != 0 { (a, b) = (b, a % b) }
        guard a > 0 else { return "0s" }
        if Int64(timescale) == a { return "\(value/a)s" }
        return "\(value/a)/\(Int64(timescale)/a)s"
    }
    func count(_ unit: CMTime) -> Int64 {
        CMTimeConvertScale(self, timescale: unit.timescale, method: .roundHalfAwayFromZero).value / unit.value
    }
}
extension String {
    var escaped: String {
        unicodeScalars.filter { $0.value >= 32 || [9, 10, 13].contains($0.value) }.map(String.init).joined()
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
struct Delivery {
    let target: Target, scope: Scope
    var files: [Media], choices: [Choice], points: [Point]
    var excluded: [String] = []
    var isTimeline: Bool { scope == .reel }
    var byID: [UUID: Media] { Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) }) }
    var duration: CMTime { choices.reduce(.zero) { $0 + $1.length } }
    @MainActor init(_ lib: Library, _ target: Target, _ scope: Scope) {
        self.target = target
        self.scope = scope
        let ordered = lib.catalog.ordered
        switch scope {
        case .reel:
            var seen = Set<UUID>()
            files = ordered.compactMap { seen.insert($0.media).inserted ? lib.files[$0.media] : nil }
        case .all: files = lib.members
        case .selected: files = lib.members.filter { lib.selection.contains($0.id) }
        case .filtered: files = lib.results
        }
        let ids = Set(files.map(\.id))
        choices = scope == .reel ? ordered : lib.catalog.choices.filter { ids.contains($0.media) }
        points = lib.catalog.points.filter { ids.contains($0.media) }
    }
    func checked(exclude: Bool) async throws -> Delivery {
        var copy = self
        var issues: [String] = []
        var seen = Set<String>()
        var accepted = Set<UUID>()
        var step: CMTime?
        let paths = Dictionary(grouping: files, by: { $0.url.resolvingSymlinksInPath().path })
        for m in files {
            try Task.checkCancellation()
            var failure = ""
            let state = m.verify()
            let key = m.url.resolvingSymlinksInPath().path
            if state != .ready {
                failure = state.rawValue
            } else if paths[key]?.count != 1 || !seen.insert(key).inserted {
                failure = "源路径冲突"
            } else if !m.tech.issue.isEmpty {
                failure = m.tech.issue
            } else if m.video {
                if let frame = m.tech.frame?.cm, frame > .zero, let end = m.tech.duration?.cm, end > .zero {
                    if isTimeline, let step, frame != step {
                        failure = "混合帧率，请按帧率拆分清单"
                    } else {
                        do {
                            let samples = try await Probe.frames(m)
                            if samples.first != .zero
                                || zip(samples, samples.dropFirst()).contains(where: { $1 - $0 != frame })
                            {
                                failure = "可变帧率或末帧不完整，不能无损换算"
                            }
                            if choices.contains(where: {
                                $0.media == m.id
                                    && ($0.start.cm < .zero || $0.start.cm >= $0.end.cm || $0.end.cm > end
                                        || !samples.contains($0.start.cm) || !samples.contains($0.end.cm))
                            }) {
                                failure = "选段越界或未落在采样边界"
                            }
                            let asset = AVURLAsset(url: m.url)
                            let audio = try await asset.loadTracks(withMediaType: .audio)
                            if audio.count > 1 || m.tech.channels > 2 { failure = "多音轨或多声道，请人工确认声道映射" }
                            if let track = audio.first {
                                let range = try await track.load(.timeRange)
                                if range.start != .zero || range.end + frame < end || m.tech.channels < 1 {
                                    failure = "音频与画面范围不一致"
                                }
                            }
                            if target == .final && isTimeline && Self.preset(frame) == nil {
                                failure = "无法确认此帧率的 Final Cut 时间线预设"
                            }
                            if target == .resolve {
                                let fps = (1 / frame.seconds).rounded()
                                if ![1 / fps, 1.001 / fps].contains(where: {
                                    abs($0 - frame.seconds) < 0.00000001
                                }) {
                                    failure = "不支持的帧率"
                                }
                            }
                        } catch { failure = error.localizedDescription }
                        if failure.isEmpty { step = frame }
                    }
                } else {
                    failure = "无有效帧率或时长"
                }
            } else if isTimeline {
                failure = "照片不作为视频选段"
            }
            if failure.isEmpty { accepted.insert(m.id) } else { issues.append("\(m.path) · \(failure)") }
        }
        for choice in choices where !files.contains(where: { $0.id == choice.media }) {
            issues.append("\(choice.id) · 缺少来源")
        }
        if !issues.isEmpty && !exclude { throw Problem(issues.joined(separator: "\n")) }
        guard !accepted.isEmpty else { throw Problem("没有可交接的素材\n" + issues.joined(separator: "\n")) }
        copy.files.removeAll { !accepted.contains($0.id) }
        copy.choices.removeAll { !accepted.contains($0.media) }
        copy.points.removeAll { !accepted.contains($0.media) }
        copy.excluded = issues
        return copy
    }
    func name(_ file: Media) -> String {
        [file.person, file.date, file.label].filter { !$0.isEmpty }.joined(separator: " · ").escaped
    }
    static func preset(_ frame: CMTime) -> String? {
        let rates: [String: String] = [
            "1/24s": "24", "1/25s": "25", "1/30s": "30", "1/50s": "50", "1/60s": "60", "1001/24000s": "2398",
            "1001/30000s": "2997", "1001/60000s": "5994",
        ]
        return rates[frame.xml].map { "FFVideoFormat1080p" + $0 }
    }
    func fcp() -> String {
        let ids = Dictionary(uniqueKeysWithValues: files.enumerated().map { ($1.id, $0 + 1) })
        var resources = ""
        var clips = ""
        var timeline = ""
        for (i, m) in files.enumerated() {
            let k = i + 1
            let t = m.tech
            let full = t.duration?.cm ?? CMTime(value: 4, timescale: 1)
            let rate = t.frame?.cm ?? CMTime(value: 1, timescale: 25)
            resources +=
                #"<format id="f\#(k)" frameDuration="\#(rate.xml)" width="\#(t.width)" height="\#(t.height)"/>"#
            let audio =
                t.channels == 0
                ? "" : #" hasAudio="1" audioSources="1" audioChannels="\#(t.channels)" audioRate="\#(t.hz)""#
            let timing = m.video ? #" start="\#(t.origin.xml)" duration="\#(full.xml)""# : ""
            resources +=
                #"<asset id="r\#(k)" name="\#(name(m))" format="f\#(k)" hasVideo="1"\#(timing)\#(audio)><media-rep kind="original-media" src="\#(m.url.absoluteString.escaped)"/></asset>"#
            var meta =
                "<note>"
                + [m.scene, m.camera, m.note, "\(m.rating) 星"].filter { !$0.isEmpty }.joined(separator: " · ")
                .escaped + "</note>"
            let keywords = ([m.date, m.person, m.camera, m.scene] + terms(m.tags)).filter { !$0.isEmpty }
            if !keywords.isEmpty {
                meta +=
                    #"<keyword start="\#(t.origin.xml)" duration="\#(full.xml)" value="\#(keywords.joined(separator:",").escaped)"/>"#
            }
            if m.pick != "未评" {
                meta +=
                    #"<rating start="\#(t.origin.xml)" duration="\#(full.xml)" value="\#(m.pick=="首选" ? "favorite":"reject")"/>"#
            }
            for c in choices where c.media == m.id {
                meta +=
                    #"<keyword start="\#((t.origin+c.start.cm).xml)" duration="\#(c.length.xml)" value="\#(([c.name]+terms(c.tags)).joined(separator:",").escaped)" note="\#(c.note.escaped)"/>"#
            }
            for p in points where p.media == m.id {
                meta +=
                    #"<marker start="\#((t.origin+p.time.cm).xml)" duration="\#(rate.xml)" value="\#(p.text.escaped)"/>"#
            }
            clips +=
                #"<asset-clip ref="r\#(k)" name="\#(name(m))" start="\#(t.origin.xml)" duration="\#(full.xml)">\#(meta)</asset-clip>"#
        }
        if isTimeline, let frame = files.first?.tech.frame?.cm, let preset = Self.preset(frame) {
            resources =
                #"<format id="sequenceFormat" name="\#(preset)" frameDuration="\#(frame.xml)" width="1920" height="1080" colorSpace="1-1-1 (Rec. 709)"/>"#
                + resources
            var offset = CMTime.zero
            let lookup = byID
            for c in choices {
                guard let id = ids[c.media], let m = lookup[c.media] else { continue }
                timeline +=
                    #"<asset-clip ref="r\#(id)" name="\#(c.name.escaped)" offset="\#(offset.xml)" start="\#((m.tech.origin+c.start.cm).xml)" duration="\#(c.length.xml)"><note>\#((c.tags+" "+c.note).escaped)</note></asset-clip>"#
                offset = offset + c.length
            }
            timeline =
                #"<project name="F102 精选"><sequence format="sequenceFormat" duration="\#(offset.xml)" tcStart="0s" tcFormat="NDF"><spine>\#(timeline)</spine></sequence></project>"#
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE fcpxml>
            <fcpxml version="1.10"><resources>\(resources)</resources><event name="F102 交接">\(clips)\(timeline)</event></fcpxml>
            """
    }
    func resolve() -> String {
        let lookup = byID
        func rate(_ frame: CMTime) -> String {
            let fps = Int((1 / frame.seconds).rounded())
            return
                "<rate><timebase>\(fps)</timebase><ntsc>\(frame.seconds*Double(fps)>1.0001 ? "TRUE":"FALSE")</ntsc></rate>"
        }
        func format(_ m: Media) -> String {
            let t = m.tech
            return "<samplecharacteristics>" + rate(t.frame?.cm ?? CMTime(value: 1, timescale: 25))
                + "<width>\(t.width)</width><height>\(t.height)</height><pixelaspectratio>square</pixelaspectratio><fielddominance>none</fielddominance></samplecharacteristics>"
        }
        var used = Set<UUID>()
        func reference(_ m: Media) -> String {
            let id = "file-" + m.id.uuidString
            if !used.insert(m.id).inserted { return "<file id=\"\(id)\"/>" }
            let t = m.tech
            let frame = t.frame?.cm ?? CMTime(value: 1, timescale: 25)
            let tc =
                "<timecode>\(rate(frame))<string>\(t.timecode(0))</string><frame>\(t.sourceFrame ?? 0)</frame><displayformat>\(t.drop ? "DF":"NDF")</displayformat></timecode>"
            let audio =
                t.channels == 0
                ? ""
                : "<audio><samplecharacteristics><samplerate>\(t.hz)</samplerate></samplecharacteristics><channelcount>\(t.channels)</channelcount></audio>"
            return """
                <file id="\(id)"><name>\(m.file.escaped)</name><pathurl>\(m.url.absoluteString.escaped)</pathurl>\(rate(frame))<duration>\(t.duration?.cm.count(frame) ?? 100)</duration>\(m.video ? tc:"")<media><video>\(format(m))</video>\(audio)</media></file>
                """
        }
        var body = ""
        if isTimeline, let first = files.first, let frame = first.tech.frame?.cm {
            var video = ""
            var audio = ["", ""]
            var offset: Int64 = 0
            for (i, c) in choices.enumerated() {
                guard let m = lookup[c.media] else { continue }
                let n = i + 1
                let a = c.start.cm.count(frame)
                let b = c.end.cm.count(frame)
                let end = offset + b - a
                let channels = m.tech.channels
                var links = ""
                for channel in 0...channels {
                    let type = channel == 0 ? "video" : "audio"
                    links +=
                        "<link><linkclipref>c\(n)-\(channel)</linkclipref><mediatype>\(type)</mediatype><trackindex>\(max(1,channel))</trackindex><clipindex>\(n)</clipindex></link>"
                }
                for channel in 0...channels {
                    let track =
                        channel == 0
                        ? ""
                        : "<sourcetrack><mediatype>audio</mediatype><trackindex>\(channel)</trackindex></sourcetrack>"
                    let part = """
                        <clipitem id="c\(n)-\(channel)"><name>\(c.name.isEmpty ? name(m) : c.name.escaped)</name><duration>\(m.tech.duration?.cm.count(frame) ?? 0)</duration>\(rate(frame))<start>\(offset)</start><end>\(end)</end><in>\(a)</in><out>\(b)</out>\(reference(m))\(track)\(links)</clipitem>
                        """
                    if channel == 0 { video += part } else { audio[channel - 1] += part }
                }
                offset = end
            }
            let sound = audio.filter { !$0.isEmpty }.map { "<track>\($0)</track>" }.joined()
            body = """
                <sequence id="s1"><name>F102 精选</name><duration>\(offset)</duration>\(rate(frame))<media><video><format>\(format(first))</format><track>\(video)</track></video><audio>\(sound)</audio></media></sequence>
                """
        } else {
            for m in files {
                body +=
                    "<clip id=\"m\(m.id.uuidString)\"><name>\(name(m))</name><media><video><track><clipitem><name>\(m.file.escaped)</name>\(reference(m))</clipitem></track></video></media></clip>"
            }
            body = "<project><name>F102 素材</name><children>\(body)</children></project>"
        }
        return
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE xmeml>\n<xmeml version=\"5\">\(body)</xmeml>"
    }
    func write(_ directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent(
            "F102-" + target.rawValue + "-" + UUID().uuidString.prefix(10))
        let xml = target == .final ? fcp() : resolve()
        let document = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
        let xpath = target == .final ? "//media-rep" : "//pathurl"
        guard try document.nodes(forXPath: xpath).count == files.count else { throw Problem("源路径计数错误") }
        guard files.allSatisfy({ $0.verify() == .ready }) else { throw Problem("交接期间文件状态变化，请重试") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        func save(_ name: String, _ text: String) throws {
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try save(target == .final ? "F102.fcpxml" : "F102.xml", xml)
        try save("选段.csv", CSV.reel(choices, byID))
        var rows = [
            [
                "File Name", "File Path", "Clip Name", "Date Recorded", "Camera Operator", "Camera #", "Scene",
                "Keywords", "Comments", "Rating", "评价", "素材 ID", "源起始码", "帧时长", "声道",
            ]
        ]
        for m in files {
            rows.append([
                m.file, m.path, m.label, m.date, m.person, m.camera, m.scene, m.tags, m.note, "\(m.rating)",
                m.pick, m.id.uuidString, m.tech.sourceFrame == nil ? "相对" : m.tech.timecode(0),
                m.tech.frame?.string ?? "", String(m.tech.channels),
            ])
        }
        try save("素材.csv", CSV.encode(rows))
        try save(
            "标记.csv",
            CSV.encode(
                [["素材 ID", "相对时间", "标记"]] + points.map { [$0.media.uuidString, $0.time.string, $0.text] }))
        let durationText = isTimeline ? "\(duration.xml)（\(String(format:"%.3f",duration.seconds)) 秒）" : "无时间线"
        let report = """
            F102   /   \(target.rawValue)   \(target.version)
            \(scope.rawValue) · \(files.count) 个源文件 · \(choices.count) 个范围 · \(durationText)
            已生成，XML 已解析，引用数已核对。未在此处验证目标软件导入。
            \(target == .final && isTimeline ? "时间线使用 1920 × 1080，源分辨率和源文件保持不变。" : "")
            这是当前成员快照。智能集合规则、星级、拍摄记录关联不随 XML 转移。未写入 LUT。
            \(target == .final ? "事件中的原片包含关键词、选段范围和标记。请导入新资料库核对。" : "时间线采用 Final Cut Pro 7 XML。素材模式附项目引用。请按完整源路径加入媒体池，按素材.csv 手工映射字段。标记和范围以清单为准。")
            请按完整路径、源起始码及帧时长核对同名原片和同步音轨。无时间码者按相对零点。选段出点不含该帧。
            已排除 \(excluded.count) 项
            \(excluded.joined(separator:"\n"))
            """
        try save("交接说明.txt", report)
        return folder
    }
}
