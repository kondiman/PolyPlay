import Foundation
import AVFoundation
import CoreMedia
import QuartzCore
import VideoToolbox
import CPolyDemux

enum VideoError: LocalizedError {
    case open(String)
    case unsupported(String)
    /// macOS' egen afspiller kan ikke vise billedet (fx hevc mærket "hev1") → brug ffmpeg-vejen
    case needsFFmpeg
    var errorDescription: String? {
        switch self {
        case .open(let s): return s
        case .unsupported(let s): return s
        case .needsFFmpeg: return "switching to ffmpeg"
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
    default: return "\(n) ch."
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
        playerLayer.isOpaque = true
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
            let (size, transform, fds, decodable) = try await v.load(.naturalSize, .preferredTransform,
                                                                     .formatDescriptions, .isDecodable)
            // "hev1"-mærket hevc (typisk x265 i mp4) giver sort billede i macOS' egen afspiller
            if let fd = fds.first, fourCC(fd) == "hev1" { throw VideoError.needsFFmpeg }
            if !decodable { throw VideoError.needsFFmpeg }
            // ingen hardware til netop denne fil (fx 10-bit hevc på ældre Intel): ffmpeg på alle kerner er hurtigere
            if let fd = fds.first, ["hvc1", "avc1", "avc3"].contains(fourCC(fd)),
               !MKVBackend.hardwareCanDecode(fd) {
                throw VideoError.needsFFmpeg
            }
            let r = CGRect(origin: .zero, size: size).applying(transform)
            let w = abs(r.width), h = abs(r.height)
            if w > 0, h > 0 { aspect = w / h }
            parts.append(codecName(fds.first))
            parts.append("\(Int(w))×\(Int(h))")
            if let fd = fds.first {
                hwText = VTIsHardwareDecodeSupported(CMFormatDescriptionGetMediaSubType(fd)) ? "hardware" : "software"
            }
        } else {
            throw VideoError.unsupported("the file has no picture")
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
        parts.append(hwText)
        infoText = parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var hwText = ""

    private func fourCC(_ fd: CMFormatDescription) -> String {
        let t = CMFormatDescriptionGetMediaSubType(fd)
        let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((t >> $0) & 0xff))) }
        return String(chars).trimmingCharacters(in: .whitespaces)
    }

    private func codecName(_ fd: CMFormatDescription?) -> String {
        guard let fd else { return "" }
        let code = fourCC(fd)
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
        if player.currentItem?.status == .failed { return "cannot play the file" }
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
    /// læser filen (ejer ffmpeg-håndtaget)
    private let queue = DispatchQueue(label: "polyplay.mkv.read", qos: .userInitiated)
    /// fodrer billede og lyd fra bufferen
    private let feedQueue = DispatchQueue(label: "polyplay.mkv.feed", qos: .userInteractive)
    /// software: afkoder billeder fra pakkekøen (så læsning og lyd aldrig venter på den)
    /// lavere prioritet end lyden; ffmpeg's tråde arver den
    private let decodeQueue = DispatchQueue(label: "polyplay.mkv.decode", qos: .utility)
    private let lock = NSLock()

    // kun på `queue`
    private var handle: OpaquePointer?

    // beskyttet af `lock`
    private var pendingVideo: [CMSampleBuffer] = []
    private var pendingAudio: [(CMSampleBuffer, Double)] = []
    private var audioBuffered: Double = 0
    private var eof = false
    private var generation = 0
    private var lastVideoPTS: Double = 0
    private var pendingPackets: [(Data, Double, Bool)] = []   // software: komprimerede billeder

    // kun på læse-tråden: lydens tid tælles i hele samples fra et ankerpunkt
    private var audioAnchor: CMTime?
    private var audioFramesSinceAnchor: Int64 = 0
    private var decodeDone = false

    /// bufferstørrelser: læs videre til der er mindst så meget klar
    private var wantVideoFrames = 96          // ~4 s ved 24 fps (komprimerede pakker)
    private let wantAudioSeconds = 4.0
    private var maxVideoFrames = 900
    private let maxAudioSeconds = 30.0

    /// EQ på lyden (anvendes lige før lyden gives til afspilleren, så ændringer høres hurtigt)
    private var eq: OpaquePointer?

    /// software-afkodning (ffmpeg) når Macen ikke har hardware til filen
    private var softwareDecode = false
    private var pixelPool: CVPixelBufferPool?
    private var poolSize = (w: 0, h: 0)
    private var frameFormat: CMVideoFormatDescription?
    private var lateCount = 0
    private var skipping = false
    private var badPixelFormat = false

    @discardableResult
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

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
        displayLayer.isOpaque = true
    }

    deinit {
        if let h = handle { pd_close(h) }
        if let eq { pd_eq_free(eq) }
    }

    func setEQ(_ gains: [Float]) {
        guard let eq, gains.count == EQSettings.bandCount else { return }
        gains.withUnsafeBufferPointer { pd_eq_set(eq, $0.baseAddress) }
    }

    func prepare() async throws {
        let path = url.path
        // åbning (læser filens hoved) foregår væk fra main
        let result: (OpaquePointer?, PDInfo, [Data]) = await Task.detached(priority: .userInitiated) {
            var info = PDInfo()
            let h = path.withCString { pd_open($0, &info) }
            var params: [Data] = []
            // hevc uden opsætning i filhovedet: saml VPS/SPS/PPS op fra selve strømmen
            if let h, info.video_codec == 2, let ed = info.extradata,
               MKVBackend.hvccArrayCount(ed, Int(info.extradata_size)) == 0 {
                params = MKVBackend.inbandHEVCParams(h, nalLength: MKVBackend.hvccNalLength(ed, Int(info.extradata_size)))
            }
            return (h, info, params)
        }.value
        guard let h = result.0 else { throw VideoError.open("cannot open the file") }
        var info = result.1
        let inband = result.2

        // 1 = h264, 2 = hevc (se polydemux.h)
        let codec = Int(info.video_codec)
        let vName = Self.cString(&info.video_codec_name)
        let aName = Self.cString(&info.audio_codec_name)
        guard codec == 1 || codec == 2 else {
            pd_close(h)
            throw VideoError.unsupported("video format \(vName.isEmpty ? "?" : vName) is not supported (h264 and hevc only)")
        }

        guard let edPtr = info.extradata, info.extradata_size > 0 else {
            pd_close(h)
            throw VideoError.unsupported("the video is missing its setup data")
        }
        let extradata = Data(bytes: edPtr, count: Int(info.extradata_size))
        let atom = codec == 1 ? "avcC" : "hvcC"
        let ext: [String: Any] = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String: [atom: extradata]
        ]
        var vfd: CMVideoFormatDescription?
        var st: OSStatus
        if !inband.isEmpty {
            st = Self.hevcFormat(from: inband, nalLength: Self.hvccNalLength(edPtr, Int(info.extradata_size)), out: &vfd)
        } else {
            st = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault,
                                                codecType: codec == 1 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC,
                                                width: info.width, height: info.height,
                                                extensions: ext as CFDictionary,
                                                formatDescriptionOut: &vfd)
        }
        // kan Macen afkode netop denne fil i hardware? (fx ikke 10-bit hevc på Intel før 2017)
        let hardwareOK = st == noErr && vfd != nil && Self.hardwareCanDecode(vfd!)
        if hardwareOK {
            videoFormat = vfd
        } else if pd_enable_video_decode(h, Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 1))) == 0 {
            // ffmpeg afkoder på alle kerner; bufferen holder færre (store) billeder
            softwareDecode = true
            wantVideoFrames = 16           // ~0,7 s færdige billeder
            maxVideoFrames = 24
        } else if st == noErr, let vfd {
            videoFormat = vfd           // sidste udvej: lad Macen prøve i software
        } else {
            pd_close(h)
            throw VideoError.unsupported("cannot read the video setup")
        }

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
                eq = pd_eq_create(Double(sampleRate))
            }
        }

        duration = info.duration
        if info.display_aspect > 0.2 { aspect = CGFloat(info.display_aspect) }
        var vLabel = vName
        if codec == 2, Self.hvccIs10Bit(edPtr, Int(info.extradata_size)) { vLabel += " 10-bit" }
        var parts = [vLabel, "\(info.width)×\(info.height)"]
        if hasAudio {
            let ch = channelLabel(Int(info.audio_channels))
            parts.append(ch.isEmpty ? aName : "\(aName) \(ch)")
        }
        parts.append(softwareDecode ? "software (all cores)" : (videoFormat.map(Self.hardwareCanDecode) == true ? "hardware" : "software"))
        infoText = parts.filter { !$0.isEmpty }.joined(separator: " · ")

        queue.sync { handle = h }
        sync.addRenderer(displayLayer)
        if hasAudio { sync.addRenderer(audioRenderer) }
    }

    /// Spørg VideoToolbox om netop dette format kan afkodes i hardware.
    static func hardwareCanDecode(_ fd: CMVideoFormatDescription) -> Bool {
        let spec: [String: Any] = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: true
        ]
        var session: VTDecompressionSession?
        let st = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault,
                                              formatDescription: fd,
                                              decoderSpecification: spec as CFDictionary,
                                              imageBufferAttributes: nil,
                                              outputCallback: nil,
                                              decompressionSessionOut: &session)
        if let session { VTDecompressionSessionInvalidate(session) }
        return st == noErr && session != nil
    }

    // MARK: hevc-hjælpere (hvcC-hovedet)

    /// antal parameter-arrays i hvcC (0 = VPS/SPS/PPS ligger kun i strømmen)
    static func hvccArrayCount(_ p: UnsafePointer<UInt8>, _ size: Int) -> Int {
        size > 22 ? Int(p[22]) : 0
    }

    static func hvccNalLength(_ p: UnsafePointer<UInt8>, _ size: Int) -> Int {
        size > 21 ? Int(p[21] & 0x03) + 1 : 4
    }

    /// general_profile_idc 2 = Main 10
    static func hvccIs10Bit(_ p: UnsafePointer<UInt8>, _ size: Int) -> Bool {
        size > 1 && (p[1] & 0x1f) == 2
    }

    /// Læs de første pakker og saml VPS (32), SPS (33) og PPS (34). Spoler tilbage til start bagefter.
    static func inbandHEVCParams(_ h: OpaquePointer, nalLength: Int) -> [Data] {
        var found: [UInt8: Data] = [:]
        var pkt = PDPacket()
        for _ in 0..<800 {
            if pd_read(h, &pkt) <= 0 { break }
            guard pkt.kind == 1, let d = pkt.data else { continue }
            let n = Int(pkt.size)
            var i = 0
            while i + nalLength <= n {
                var len = 0
                for k in 0..<nalLength { len = (len << 8) | Int(d[i + k]) }
                i += nalLength
                guard len > 0, i + len <= n else { break }
                let type = (d[i] >> 1) & 0x3f
                if (32...34).contains(type), found[type] == nil {
                    found[type] = Data(bytes: d + i, count: len)
                }
                i += len
            }
            if found.count == 3 { break }
        }
        _ = pd_seek(h, 0)
        return [UInt8(32), 33, 34].compactMap { found[$0] }
    }

    static func hevcFormat(from params: [Data], nalLength: Int, out: inout CMVideoFormatDescription?) -> OSStatus {
        var all = Data()
        var offsets: [Int] = []
        var sizes: [Int] = []
        for p in params {
            offsets.append(all.count)
            sizes.append(p.count)
            all.append(p)
        }
        var result: CMVideoFormatDescription?
        let st: OSStatus = all.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            let ptrs: [UnsafePointer<UInt8>] = offsets.map { base + $0 }
            return ptrs.withUnsafeBufferPointer { pp -> OSStatus in
                sizes.withUnsafeBufferPointer { ss -> OSStatus in
                    CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: params.count,
                        parameterSetPointers: pp.baseAddress!,
                        parameterSetSizes: ss.baseAddress!,
                        nalUnitHeaderLength: Int32(nalLength),
                        extensions: nil,
                        formatDescriptionOut: &result)
                }
            }
        }
        out = result
        return st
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
            startReader()
            startRequests()
            // kort forspring, så bufferen er fyldt inden første billede
            waitForPreroll(deadline: Date().addingTimeInterval(1.5))
        } else {
            sync.rate = 1
        }
    }

    private func waitForPreroll(deadline: Date) {
        let ready: Bool = locked {
            eof || (pendingVideo.count >= min(24, wantVideoFrames - 4) && (!hasAudio || audioBuffered >= 1.5))
        }
        if ready || Date() >= deadline || closed {
            if !closed { sync.setRate(1, time: .zero) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.waitForPreroll(deadline: deadline)
        }
    }

    func pause() { sync.rate = 0 }

    func seek(_ t: Double) {
        guard !closed else { return }
        let rate = sync.rate
        let target = max(0, min(t, duration > 0 ? duration - 0.5 : t))
        stopEverything()
        queue.sync {
            if let h = handle { _ = pd_seek(h, target) }
        }
        locked { eof = false; lastVideoPTS = target }
        sync.setRate(rate, time: CMTime(seconds: target, preferredTimescale: 600))
        startReader()
        startRequests()
    }

    func setVolume(_ v: Float) { audioRenderer.volume = v }

    func close() {
        guard !closed else { return }
        closed = true
        sync.rate = 0
        stopEverything()
        queue.sync {
            if let h = handle { pd_close(h) }
            handle = nil
        }
        displayLayer.flushAndRemoveImage()
    }

    /// stop læser og fodring, tøm buffere og renderere
    private func stopEverything() {
        locked { generation += 1 }
        displayLayer.stopRequestingMediaData()
        audioRenderer.stopRequestingMediaData()
        feedQueue.sync {}           // vent på en igangværende fodring
        queue.sync {}               // læseren ser den nye generation og stopper
        decodeQueue.sync {}         // afkoderen ligeså
        locked {
            pendingVideo.removeAll()
            pendingAudio.removeAll()
            pendingPackets.removeAll()
            audioBuffered = 0
            decodeDone = false
        }
        displayLayer.flush()
        audioRenderer.flush()
    }

    var currentTime: Double {
        let t = sync.currentTime().seconds
        return t.isFinite ? max(0, t) : 0
    }

    var isFinished: Bool {
        guard started, !closed else { return false }
        let (done, last) = locked { (videoFinishedLocked, lastVideoPTS) }
        return done && currentTime >= last - 0.05
    }

    var failure: String? {
        if displayLayer.status == .failed { return "this mac cannot decode the video" }
        if locked({ badPixelFormat }) { return "picture format not supported (4:2:0, 8 or 10-bit only)" }
        return nil
    }

    // MARK: læser (på `queue`): holder bufferen fyldt

    private func startReader() {
        let gen = locked { generation }
        // hent håndtaget FØR læseren starter (ellers venter vi på en læser der aldrig slutter)
        let h: OpaquePointer? = queue.sync { handle }
        queue.async { [weak self] in self?.readerLoop(gen) }
        if softwareDecode, let h {
            decodeQueue.async { [weak self] in self?.decoderLoop(gen, h) }
        }
    }

    // MARK: afkoder (på `decodeQueue`, kun software)

    private func decoderLoop(_ gen: Int, _ h: OpaquePointer) {
        var sentEnd = false
        while true {
            let (alive, full, fileEnded): (Bool, Bool, Bool) = locked {
                guard gen == generation else { return (false, false, false) }
                return (true, pendingVideo.count >= maxVideoFrames, eof)
            }
            if !alive { return }
            if full {
                Thread.sleep(forTimeInterval: 0.004)
                continue
            }

            // hent først færdige billeder ud
            var out = PDPacket()
            let rr = pd_decode_receive(h, &out)
            if rr == 1 {
                if let sb = frameSample(h, out) {
                    let wasEmpty: Bool = locked {
                        guard gen == generation else { return false }
                        let e = pendingVideo.isEmpty
                        pendingVideo.append(sb)
                        lastVideoPTS = max(lastVideoPTS, out.pts)
                        return e
                    }
                    if wasEmpty { kick(gen) }
                }
                continue
            }
            if rr < 0 && sentEnd {
                locked { if gen == generation { decodeDone = true } }
                kick(gen)
                return
            }

            // så en ny pakke ind
            let next: (Data, Double, Bool)? = locked {
                guard gen == generation, !pendingPackets.isEmpty else { return nil }
                return pendingPackets.removeFirst()
            }
            if let n = next {
                let (data, pts, key) = n
                let r: Int32 = data.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                    return pd_decode_send(h, base, Int32(data.count), pts, key ? 1 : 0)
                }
                if r == 0 {
                    // afkoderen vil af med billeder først: læg pakken tilbage forrest
                    locked { if gen == generation { pendingPackets.insert((data, pts, key), at: 0) } }
                }
            } else if fileEnded && !sentEnd {
                _ = pd_decode_send(h, nil, 0, 0, 0)
                sentEnd = true
            } else {
                Thread.sleep(forTimeInterval: 0.003)
            }
        }
    }

    private func readerLoop(_ gen: Int) {
        audioAnchor = nil           // ny start / efter spoling: nyt ankerpunkt
        audioFramesSinceAnchor = 0
        while true {
            let state: (go: Bool, full: Bool) = locked {
                guard gen == generation, !eof else { return (false, false) }
                let wantMore: Bool
                let tooMuch: Bool
                if softwareDecode {
                    // pakkerne er små: læs langt frem, så lyden har god margin
                    wantMore = pendingPackets.count < 360 || (hasAudio && audioBuffered < 8)
                    tooMuch = pendingPackets.count >= 2400 || audioBuffered >= maxAudioSeconds
                } else {
                    wantMore = pendingVideo.count < wantVideoFrames || (hasAudio && audioBuffered < wantAudioSeconds)
                    tooMuch = pendingVideo.count >= maxVideoFrames || audioBuffered >= maxAudioSeconds
                }
                return (true, !wantMore || tooMuch)
            }
            if !state.go { return }
            if state.full {
                Thread.sleep(forTimeInterval: 0.008)
                continue
            }
            guard let h = handle else { return }
            var pkt = PDPacket()
            let r = pd_read(h, &pkt)
            if r <= 0 {
                locked { if gen == generation { eof = true } }
                kick(gen)
                return
            }
            if pkt.kind == 1 && softwareDecode {
                if let d = pkt.data, pkt.size > 0 {
                    let copy = Data(bytes: d, count: Int(pkt.size))
                    let key = pkt.keyframe != 0
                    locked {
                        if gen == generation { pendingPackets.append((copy, pkt.pts, key)) }
                    }
                }
            } else if pkt.kind == 1, let sb = makeVideoSample(pkt) {
                let wasEmpty: Bool = locked {
                    guard gen == generation else { return false }
                    let e = pendingVideo.isEmpty
                    pendingVideo.append(sb)
                    lastVideoPTS = max(lastVideoPTS, pkt.pts)
                    return e
                }
                if wasEmpty { kick(gen) }
            } else if pkt.kind == 2, let sb = makeAudioSample(pkt) {
                let secs = Double(pkt.frames) / Double(max(1, sampleRate))
                let wasEmpty: Bool = locked {
                    guard gen == generation else { return false }
                    let e = pendingAudio.isEmpty
                    pendingAudio.append((sb, secs))
                    audioBuffered += secs
                    return e
                }
                if wasEmpty { kick(gen) }
            }
        }
    }

    /// alt billede er leveret (kaldes med låsen taget)
    private var videoFinishedLocked: Bool {
        guard eof && pendingVideo.isEmpty else { return false }
        return !softwareDecode || (decodeDone && pendingPackets.isEmpty)
    }

    /// bufferen fik data efter at have været tom: fodr med det samme
    private func kick(_ gen: Int) {
        feedQueue.async { [weak self] in
            self?.feedVideo(gen)
            self?.feedAudio(gen)
        }
    }

    // MARK: fodring (på `feedQueue`): tager kun fra bufferen, venter aldrig på disken

    private func startRequests() {
        let gen = locked { generation }
        displayLayer.requestMediaDataWhenReady(on: feedQueue) { [weak self] in
            self?.feedVideo(gen)
        }
        if hasAudio {
            audioRenderer.requestMediaDataWhenReady(on: feedQueue) { [weak self] in
                self?.feedAudio(gen)
            }
        }
    }

    private func feedVideo(_ gen: Int) {
        while displayLayer.isReadyForMoreMediaData {
            let next: CMSampleBuffer? = locked {
                guard gen == generation, !pendingVideo.isEmpty else { return nil }
                return pendingVideo.removeFirst()
            }
            guard let sb = next else { break }
            displayLayer.enqueue(sb)
        }
        if locked({ gen == generation && videoFinishedLocked }) {
            displayLayer.stopRequestingMediaData()
        }
    }

    private func feedAudio(_ gen: Int) {
        guard hasAudio else { return }
        while audioRenderer.isReadyForMoreMediaData {
            let next: CMSampleBuffer? = locked {
                guard gen == generation, !pendingAudio.isEmpty else { return nil }
                let (sb, secs) = pendingAudio.removeFirst()
                audioBuffered = max(0, audioBuffered - secs)
                return sb
            }
            guard let sb = next else { break }
            applyEQ(sb)
            audioRenderer.enqueue(sb)
        }
        if locked({ gen == generation && eof && pendingAudio.isEmpty }) {
            audioRenderer.stopRequestingMediaData()
        }
    }

    /// software: lav et billede-sample, eller nil hvis det er for sent (så springes det over)
    private func frameSample(_ h: OpaquePointer, _ pkt: PDPacket) -> CMSampleBuffer? {
        let running = sync.rate > 0
        let now = sync.currentTime().seconds
        if running && now.isFinite && pkt.pts < now - 0.03 {
            lateCount += 1
            if lateCount >= 4 && !skipping {
                pd_set_skip(h, 1)           // spring ikke-reference-billeder over, som VLC
                skipping = true
            }
            return nil
        }
        lateCount = 0
        if skipping && (!running || pkt.pts > now + 0.4) {
            pd_set_skip(h, 0)               // fanget op igen: fuld kvalitet
            skipping = false
        }

        let w = Int(pkt.width), hgt = Int(pkt.height)
        guard w > 0, hgt > 0 else { return nil }
        if pixelPool == nil || poolSize.w != w || poolSize.h != hgt {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: hgt,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            var pool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                    [kCVPixelBufferPoolMinimumBufferCountKey as String: maxVideoFrames + 6] as CFDictionary,
                                    attrs as CFDictionary, &pool)
            pixelPool = pool
            poolSize = (w, hgt)
            frameFormat = nil
        }
        guard let pool = pixelPool else { return nil }
        var pbOut: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut) == kCVReturnSuccess,
              let pb = pbOut else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        var r: Int32 = -1
        if let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0), let uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            r = pd_frame_to_nv12(h,
                                 y.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(pb, 0)),
                                 uv.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(pb, 1)),
                                 Int32(w), Int32(hgt))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        if r == -2 { locked { badPixelFormat = true } }
        guard r == 0 else { return nil }

        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)

        if frameFormat == nil || !CMVideoFormatDescriptionMatchesImageBuffer(frameFormat!, imageBuffer: pb) {
            var fd: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                         formatDescriptionOut: &fd)
            frameFormat = fd
        }
        guard let fd = frameFormat else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(seconds: pkt.pts, preferredTimescale: 90000),
                                        decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        let st = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                          formatDescription: fd, sampleTiming: &timing,
                                                          sampleBufferOut: &sb)
        return st == noErr ? sb : nil
    }

    /// EQ direkte i lydbidens data (float stereo)
    private func applyEQ(_ sb: CMSampleBuffer) {
        guard let eq, let block = CMSampleBufferGetDataBuffer(sb) else { return }
        var length = 0
        var ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                          totalLengthOut: &length, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
              let ptr else { return }
        let frames = Int32(CMSampleBufferGetNumSamples(sb))
        ptr.withMemoryRebound(to: Float.self, capacity: length / 4) { pd_eq_process(eq, $0, frames) }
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

        // Sammenhængende tid: anker + antal samples. Filens tider (hele ms) giver ellers
        // små huller/overlap mellem bidderne, som lyder som hak.
        let rate = sampleRate
        var pts: CMTime
        if let anchor = audioAnchor {
            pts = CMTimeAdd(anchor, CMTime(value: audioFramesSinceAnchor, timescale: rate))
            // kun ved et reelt spring i filen (>100 ms) synkroniseres der igen
            if abs(pts.seconds - pkt.pts) > 0.1 {
                pts = CMTime(seconds: pkt.pts, preferredTimescale: rate)
                audioAnchor = pts
                audioFramesSinceAnchor = 0
            }
        } else {
            pts = CMTime(seconds: pkt.pts, preferredTimescale: rate)
            audioAnchor = pts
            audioFramesSinceAnchor = 0
        }
        audioFramesSinceAnchor += Int64(pkt.frames)

        var sb: CMSampleBuffer?
        let st = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: fd,
            sampleCount: CMItemCount(pkt.frames),
            presentationTimeStamp: pts,
            packetDescriptions: nil, sampleBufferOut: &sb)
        return st == noErr ? sb : nil
    }
}
