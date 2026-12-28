import AVFoundation
import AppKit
import CoreImage
import ImageIO

enum Probe {
    static func metadata(_ m: Media) async -> Tech {
        var t = Tech()
        if !m.video {
            guard let source = CGImageSourceCreateWithURL(m.url as CFURL, nil),
                let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
            else {
                t.issue = "ImageIO 无法读取 \(m.url.pathExtension) 图片或系统缺少 RAW 解码器"
                return t
            }
            t.width = info[kCGImagePropertyPixelWidth as String] as? Int ?? 0
            t.height = info[kCGImagePropertyPixelHeight as String] as? Int ?? 0
            if (5...8).contains(info[kCGImagePropertyOrientation as String] as? Int ?? 1) {
                (t.width, t.height) = (t.height, t.width)
            }
            let exif = info[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
            let tiff = info[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
            t.created = exif["DateTimeOriginal"] as? String ?? ""
            t.details = ["Model", "LensModel", "FNumber", "ExposureTime", "ISOSpeedRatings", "FocalLength"]
                .compactMap { key in (exif[key] ?? tiff[key]).map { "\(key) \($0)" } }.joined(separator: " · ")
            return t
        }
        do {
            let asset = AVURLAsset(url: m.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw Problem("找不到视频轨道")
            }
            let (size, step, rate, range) = try await track.load(
                .naturalSize, .minFrameDuration, .nominalFrameRate, .timeRange)
            t.width = Int(size.width)
            t.height = Int(size.height)
            t.frame = step.isNumeric && step > .zero ? Tick(step) : nil
            t.duration = Tick(range.duration)
            t.details = String(format: "%.3f fps", rate)
            if let date = try? await asset.load(.creationDate)?.load(.dateValue) {
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.dateFormat = "yyyyMMdd HH:mm:ss"
                t.created = fmt.string(from: date)
            }
            if let audio = try await asset.loadTracks(withMediaType: .audio).first,
                let desc = try await audio.load(.formatDescriptions).first,
                let format = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee
            {
                t.channels = Int(format.mChannelsPerFrame)
                t.hz = Int(format.mSampleRate)
            }
            if let tc = try await asset.loadTracks(withMediaType: .timecode).first {
                let (reader, output) = try stream(asset, tc)
                var first = output.copyNextSampleBuffer()
                while let item = first, item.dataBuffer == nil || item.totalSampleSize == 0 {
                    first = output.copyNextSampleBuffer()
                }
                if let sample = first, let block = sample.dataBuffer, let desc = sample.formatDescription {
                    let n = CMBlockBufferGetDataLength(block)
                    guard n == 4 || n == 8 else { throw Problem("未知源时间码格式") }
                    var bytes = [UInt8](repeating: 0, count: n)
                    guard
                        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: &bytes)
                            == noErr
                    else { throw Problem("源时间码读取失败") }
                    t.sourceFrame = bytes.reduce(Int64(0)) { ($0 << 8) | Int64($1) }
                    t.drop = CMTimeCodeFormatDescriptionGetTimeCodeFlags(desc) & 1 != 0
                } else {
                    throw Problem("时间码轨道无可读样本")
                }
                reader.cancelReading()
            }
            if !range.start.isNumeric || range.start != .zero { t.issue = "视频轨起点偏移，需人工核对" }
            if t.frame == nil { t.issue = "无有效帧时长" }
        } catch { t.issue = error.localizedDescription }
        return t
    }
    static func stream(_ asset: AVAsset, _ track: AVAssetTrack) throws -> (
        AVAssetReader, AVAssetReaderTrackOutput
    ) {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Problem("无法读取媒体样本") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Problem("无法读取媒体样本") }
        return (reader, output)
    }
    // Presentation timestamps are sorted independently of compressed decode order.
    static func frames(_ m: Media) async throws -> [CMTime] {
        let asset = AVURLAsset(url: m.url)
        guard let v = try await asset.loadTracks(withMediaType: .video).first, let end = m.tech.duration?.cm
        else { throw Problem("视频无法定帧") }
        let (reader, output) = try stream(asset, v)
        defer { reader.cancelReading() }
        var result: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard sample.totalSampleSize > 0 else { continue }
            let pts = sample.outputPresentationTimeStamp
            if pts.isNumeric, pts >= .zero, pts < end { result.append(pts) }
        }
        guard reader.status == .completed, !result.isEmpty else { throw reader.error ?? Problem("样本时间不可用") }
        return result.sorted() + [end]
    }
    static func position(_ point: CMTime, _ frames: [CMTime]) -> Int {
        var low = 0
        var high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid] <= point { low = mid + 1 } else { high = mid }
        }
        return max(0, min(frames.count - 2, low - 1))
    }
    static func thumb(_ file: Media) async -> CGImage? {
        guard file.status == .ready, file.verify() == .ready else { return nil }
        if file.video {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file.url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 176, height: 128)
            return try? await gen.image(at: .zero).image
        }
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 176,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary)
    }
}
struct Cube {
    let data: Data, dimension: Int
    init(_ string: String) throws {
        let error = Problem("不支持或损坏的 3D LUT，请使用标准 0…1 输入域的 .cube")
        var size = 0
        var values: [Float] = []
        for line in string.split(whereSeparator: \.isNewline) {
            let cells = line.prefix(while: { $0 != "#" }).split(whereSeparator: \.isWhitespace)
            guard let key = cells.first, key != "TITLE" else { continue }
            if key == "LUT_3D_SIZE" {
                guard cells.count == 2, let n = Int(cells[1]), (2...128).contains(n), size == 0 else {
                    throw error
                }
                size = n
                continue
            }
            if key == "DOMAIN_MIN" || key == "DOMAIN_MAX" {
                guard cells.count == 4,
                    cells.dropFirst().allSatisfy({ Float($0) == (key == "DOMAIN_MIN" ? 0 : 1) })
                else { throw error }
                continue
            }
            guard size > 0, cells.count == 3 else { throw error }
            for cell in cells {
                guard let x = Float(cell), x.isFinite else { throw error }
                values.append(x)
            }
            values.append(1)
        }
        guard size > 0, values.count == size * size * size * 4 else { throw error }
        dimension = size
        data = values.withUnsafeBytes { Data($0) }
    }
    func apply(_ image: CIImage) -> CIImage {
        image.applyingFilter(
            "CIColorCube", parameters: ["inputCubeDimension": dimension, "inputCubeData": data])
    }
}
