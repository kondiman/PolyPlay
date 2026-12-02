import Foundation
import AVFoundation
import CoreMedia
import QuartzCore
import CPolyDemux

enum VideoError: LocalizedError {
    case open(String)
    case unsupported(String)
    var errorDescription: String? {
        switch self {
        case .open(let s): return s
        case .unsupported(let s): return s
        }
    }
}

/// Fælles for de to motorer. Kaldes fra main.
protocol VideoBackend: AnyObject {
    var layer: CALayer { get }
    var duration: Double { get }
    var aspect: CGFloat { get }
    var infoText: String { get }
    var currentTime: Double { get }
    var isFinished: Bool { get }
    var failure: String? { get }
    func prepare() async throws
    func play()
    func pause()
    func seek(_ t: Double)
    func setVolume(_ v: Float)
    func close()
}

func channelLabel(_ n: Int) -> String {
    switch n {
    case 1: return "mono"
    case 2: return "stereo"
    case 6: return "5.1"
    case 8: return "7.1"
    case 0: return ""
    default: return "\(n) kan."
    }
}

// MARK: - mp4 / mov / m4v: macOS' egen afspiller

final class AVPlayerBackend: VideoBackend, @unchecked Sendable {
    private let player: AVPlayer
    private let playerLayer: AVPlayerLayer
    private let url: URL
    private var ended = false
    private var endObserver: NSObjectProtocol?

    private(set) var duration: Double = 0
    private(set) var aspect: CGFloat = 16.0 / 9.0
    private(set) var infoText = ""

    var layer: CALayer { playerLayer }

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        player.automaticallyWaitsToMinimizeStalling = false
        playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: player.currentItem, queue: .main) { [weak self] _ in
            self?.ended = true
        }
    }

    deinit {
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
    }

    func prepare() async throws {
        let asset = AVURLAsset(url: url)
        let (tracks, dur) = try await asset.load(.tracks, .duration)
        duration = dur.seconds.isFinite ? dur.seconds : 0

        var parts: [String] = []
        if let v = tracks.first(where: { $0.mediaType == .video }) {
            let (size, transform, fds) = try await v.load(.naturalSize, .preferredTransform, .formatDescriptions)
            let r = CGRect(origin: .zero, size: size).applying(transform)
            let w = abs(r.width), h = abs(r.height)
            if w > 0, h > 0 { aspect = w / h }
            parts.append(codecName(fds.first))
            parts.append("\(Int(w))×\(Int(h))")
        } else {
            throw VideoError.unsupported("filen har intet billede")
        }
        if let a = tracks.first(where: { $0.mediaType == .audio }) {
            let fds = try await a.load(.formatDescriptions)
            var s = codecName(fds.first)
            if let fd = fds.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                let ch = channelLabel(Int(asbd.mChannelsPerFrame))
                if !ch.isEmpty { s += " " + ch }
            }
            parts.append(s)
        }
        infoText = parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func codecName(_ fd: CMFormatDescription?) -> String {
        guard let fd else { return "" }
        let t = CMFormatDescriptionGetMediaSubType(fd)
        let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((t >> $0) & 0xff))) }
        let code = String(chars).trimmingCharacters(in: .whitespaces)
        switch code {
        case "avc1", "avc3": return "h264"
        case "hvc1", "hev1": return "hevc"
        case "mp4a": return "aac"
        case "ac-3": return "ac3"
        case "ec-3": return "eac3"
        case "ap4h", "ap4x", "apcn", "apch", "apcs", "apco": return "prores"
        default: return code.lowercased()
        }
    }

    var currentTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    var isFinished: Bool { ended }

    var failure: String? {
        if player.currentItem?.status == .failed { return "kan ikke afspille filen" }
        return nil
    }

    func play() { player.play() }
    func pause() { player.pause() }
    func seek(_ t: Double) {
        ended = false
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func setVolume(_ v: Float) { player.volume = v }
    func close() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        playerLayer.player = nil
    }
}

// MARK: - mkv: FFmpeg åbner filen, Macens hardware afkoder billedet

final class MKVBackend: VideoBackend, @unchecked Sendable {
    private let url: URL
    private let displayLayer = AVSampleBufferDisplayLayer()
    private let audioRenderer = AVSampleBufferAudioRenderer()
    private let sync = AVSampleBufferRenderSynchronizer()
    private let queue = DispatchQueue(label: "polyplay.mkv", qos: .userInitiated)

    // kun på `queue`
    private var handle: OpaquePointer?
    private var pendingVideo: [CMSampleBuffer] = []
    private var pendingAudio: [CMSampleBuffer] = []
    private var eof = false
    private var generation = 0
    private var lastVideoPTS: Double = 0

    private var videoFormat: CMVideoFormatDescription?
    private var audioFormat: CMAudioFormatDescription?
    private var sampleRate: Int32 = 48000
    private var hasAudio = false
    private var started = false
    private var closed = false

    private(set) var duration: Double = 0
    private(set) var aspect: CGFloat = 16.0 / 9.0
    private(set) var infoText = ""

    var layer: CALayer { displayLayer }

    init(url: URL) {
        self.url = url
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    deinit {
        if let h = handle { pd_close(h) }
    }

    func prepare() async throws {
        let path = url.path
        // åbning (læser filens hoved) foregår væk fra main
        let result: (OpaquePointer?, PDInfo) = await Task.detached(priority: .userInitiated) {
            var info = PDInfo()
            let h = path.withCString { pd_open($0, &info) }
            return (h, info)
        }.value
        guard let h = result.0 else { throw VideoError.open("kan ikke åbne filen") }
        var info = result.1

        // 1 = h264, 2 = hevc (se polydemux.h)
        let codec = Int(info.video_codec)
        let vName = Self.cString(&info.video_codec_name)
        let aName = Self.cString(&info.audio_codec_name)
        guard codec == 1 || codec == 2 else {
            pd_close(h)
            throw VideoError.unsupported("videoformatet \(vName.isEmpty ? "?" : vName) understøttes ikke (kun h264 og hevc)")
        }

        guard let edPtr = info.extradata, info.extradata_size > 0 else {
            pd_close(h)
            throw VideoError.unsupported("videoen mangler opsætningsdata")
        }
        let extradata = Data(bytes: edPtr, count: Int(info.extradata_size))
        let atom = codec == 1 ? "avcC" : "hvcC"
        let ext: [String: Any] = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String: [atom: extradata]
        ]
        var vfd: CMVideoFormatDescription?
        let st = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault,
                                                codecType: codec == 1 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC,
                                                width: info.width, height: info.height,
                                                extensions: ext as CFDictionary,
                                                formatDescriptionOut: &vfd)
        guard st == noErr, let vfd else {
            pd_close(h)
            throw VideoError.unsupported("kan ikke læse videoens opsætning")
        }
        videoFormat = vfd

        if info.has_audio != 0 {
            sampleRate = info.sample_rate > 0 ? info.sample_rate : 48000
            var asbd = AudioStreamBasicDescription(mSampleRate: Double(sampleRate),
                                                   mFormatID: kAudioFormatLinearPCM,
                                                   mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                   mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                                                   mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
            var afd: CMAudioFormatDescription?
            if CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                              magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                              formatDescriptionOut: &afd) == noErr {
                audioFormat = afd
                hasAudio = true
            }
        }

        duration = info.duration
        if info.display_aspect > 0.2 { aspect = CGFloat(info.display_aspect) }
        var parts = [vName, "\(info.width)×\(info.height)"]
        if hasAudio {
            let ch = channelLabel(Int(info.audio_channels))
            parts.append(ch.isEmpty ? aName : "\(aName) \(ch)")
        }
        infoText = parts.filter { !$0.isEmpty }.joined(separator: " · ")

        queue.sync { handle = h }
        sync.addRenderer(displayLayer)
        if hasAudio { sync.addRenderer(audioRenderer) }
    }

    private static func cString<T>(_ tuple: inout T) -> String {
        withUnsafeBytes(of: &tuple) { raw -> String in
            let bytes = raw.bindMemory(to: CChar.self)
            guard let base = bytes.baseAddress else { return "" }
            return String(cString: base)
        }
    }

    // MARK: styring (main)

    func play() {
        guard !closed else { return }
        if !started {
            started = true
            startRequests()
            sync.setRate(1, time: .zero)
        } else {
            sync.rate = 1
        }
    }

    func pause() { sync.rate = 0 }

    func seek(_ t: Double) {
        guard !closed else { return }
        let rate = sync.rate
        let target = max(0, min(t, duration > 0 ? duration - 0.5 : t))
        queue.sync {
            generation += 1
            displayLayer.stopRequestingMediaData()
            audioRenderer.stopRequestingMediaData()
            displayLayer.flush()
            audioRenderer.flush()
            pendingVideo.removeAll()
            pendingAudio.removeAll()
            if let h = handle { _ = pd_seek(h, target) }
            eof = false
        }
        sync.setRate(rate, time: CMTime(seconds: target, preferredTimescale: 600))
        startRequests()
    }

    func setVolume(_ v: Float) { audioRenderer.volume = v }

    func close() {
        guard !closed else { return }
        closed = true
        sync.rate = 0
        queue.sync {
            generation += 1
            displayLayer.stopRequestingMediaData()
            audioRenderer.stopRequestingMediaData()
            displayLayer.flush()
            audioRenderer.flush()
            pendingVideo.removeAll()
            pendingAudio.removeAll()
            if let h = handle { pd_close(h) }
            handle = nil
        }
        displayLayer.flushAndRemoveImage()
    }

    var currentTime: Double {
        let t = sync.currentTime().seconds
        return t.isFinite ? max(0, t) : 0
    }

    var isFinished: Bool {
        guard started, !closed else { return false }
        let (done, last) = queue.sync { (eof && pendingVideo.isEmpty, lastVideoPTS) }
        return done && currentTime >= last - 0.05
    }

    var failure: String? {
        if displayLayer.status == .failed { return "videoen kan ikke afkodes på denne mac" }
        return nil
    }

    // MARK: fodring (på `queue`)

    private func startRequests() {
        let gen: Int = queue.sync { generation }
        displayLayer.requestMediaDataWhenReady(on: queue) { [weak self] in
            self?.feedVideo(gen)
        }
        if hasAudio {
            audioRenderer.requestMediaDataWhenReady(on: queue) { [weak self] in
                self?.feedAudio(gen)
            }
        }
    }

    private func feedVideo(_ gen: Int) {
        guard gen == generation, handle != nil else { return }
        while displayLayer.isReadyForMoreMediaData {
            if pendingVideo.isEmpty {
                if pendingAudio.count > 400 { break }   // lad lyden tage over et øjeblik
                if !readOne() { break }
                continue
            }
            displayLayer.enqueue(pendingVideo.removeFirst())
        }
        if eof && pendingVideo.isEmpty { displayLayer.stopRequestingMediaData() }
    }

    private func feedAudio(_ gen: Int) {
        guard gen == generation, handle != nil else { return }
        while audioRenderer.isReadyForMoreMediaData {
            if pendingAudio.isEmpty {
                if pendingVideo.count > 120 { break }
                if !readOne() { break }
                continue
            }
            audioRenderer.enqueue(pendingAudio.removeFirst())
        }
        if eof && pendingAudio.isEmpty { audioRenderer.stopRequestingMediaData() }
    }

    /// Læs én pakke fra filen. false = slut.
    private func readOne() -> Bool {
        guard let h = handle, !eof else { return false }
        var pkt = PDPacket()
        let r = pd_read(h, &pkt)
        if r <= 0 {
            eof = true
            return false
        }
        if pkt.kind == 1 {
            if let sb = makeVideoSample(pkt) {
                pendingVideo.append(sb)
                lastVideoPTS = max(lastVideoPTS, pkt.pts)
            }
        } else if pkt.kind == 2 {
            if let sb = makeAudioSample(pkt) { pendingAudio.append(sb) }
        }
        return true
    }

    private func makeBlock(_ data: UnsafePointer<UInt8>, _ size: Int) -> CMBlockBuffer? {
        var block: CMBlockBuffer?
        var st = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                    blockLength: size, blockAllocator: kCFAllocatorDefault,
                                                    customBlockSource: nil, offsetToData: 0, dataLength: size,
                                                    flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard st == noErr, let block else { return nil }
        st = CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block, offsetIntoDestination: 0, dataLength: size)
        return st == noErr ? block : nil
    }

    private func makeVideoSample(_ pkt: PDPacket) -> CMSampleBuffer? {
        guard let fd = videoFormat, let data = pkt.data, pkt.size > 0 else { return nil }
        let size = Int(pkt.size)
        guard let block = makeBlock(data, size) else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(seconds: pkt.pts, preferredTimescale: 90000),
                                        decodeTimeStamp: .invalid)
        var sampleSize = size
        var sb: CMSampleBuffer?
        let st = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: fd,
                                           sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                           sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sb)
        guard st == noErr, let sb else { return nil }
        if pkt.keyframe == 0,
           let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
           CFArrayGetCount(arr) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }

    private func makeAudioSample(_ pkt: PDPacket) -> CMSampleBuffer? {
        guard let fd = audioFormat, let data = pkt.data, pkt.frames > 0 else { return nil }
        guard let block = makeBlock(data, Int(pkt.size)) else { return nil }
        var sb: CMSampleBuffer?
        let st = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: fd,
            sampleCount: CMItemCount(pkt.frames),
            presentationTimeStamp: CMTime(seconds: pkt.pts, preferredTimescale: sampleRate),
            packetDescriptions: nil, sampleBufferOut: &sb)
        return st == noErr ? sb : nil
    }
}
