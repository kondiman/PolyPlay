import Foundation
import AVFoundation
import AppKit
import Accelerate
import AppKit
import Combine
import MediaToolbox
import CoreMedia

enum Source { case library, stream }
enum PlayState { case stopped, playing, paused }

// MARK: - spektrum (FFT på lydtråden)

final class SpectrumAnalyzer: @unchecked Sendable {
    static let bands = 32
    /// spektrum + to ekstra værdier til sidst: niveau venstre og højre (0...1), til lcd'ets L/R-meter
    static let outputs = bands + 2

    /// spidsværdi -> 0...1 over de øverste 40 dB
    static func level(_ peak: Float) -> Float {
        guard peak > 0.00001 else { return 0 }
        return min(1, max(0, (20 * log10(peak) + 40) / 40))
    }
    private let n = 1024
    private let log2n: vDSP_Length = 10
    private let setup: FFTSetup
    private var window: [Float]
    private var edges: [Int] = []
    private var edgesForRate: Double = 0

    init() {
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    private func makeEdges(_ rate: Double) {
        var e: [Int] = []
        let fMin = 45.0, fMax = 16000.0
        for i in 0...Self.bands {
            let f = fMin * pow(fMax / fMin, Double(i) / Double(Self.bands))
            var bin = Int(f / rate * Double(n))
            if let last = e.last { bin = max(bin, last + 1) }
            e.append(min(max(bin, 1), n / 2 - 1))
        }
        edges = e
        edgesForRate = rate
    }

    /// fra lydmotoren (lokale filer)
    func process(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let ch = buffer.floatChannelData else { return nil }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return nil }
        let channels = max(1, Int(buffer.format.channelCount))
        let stride = buffer.stride
        let count = min(frames, n)
        let start = frames - count          // brug de nyeste samples
        var mono = [Float](repeating: 0, count: n)
        var peakL: Float = 0, peakR: Float = 0
        if stride > 1 {
            let p = ch[0]
            for i in 0..<count {
                var sum: Float = 0
                for c in 0..<channels { sum += p[(start + i) * stride + c] }
                mono[i] = sum / Float(channels)
                peakL = max(peakL, abs(p[(start + i) * stride]))
                peakR = max(peakR, abs(p[(start + i) * stride + min(1, channels - 1)]))
            }
        } else {
            for c in 0..<channels {
                let p = ch[c]
                var pk: Float = 0
                for i in 0..<count { mono[i] += p[start + i] / Float(channels); pk = max(pk, abs(p[start + i])) }
                if c == 0 { peakL = pk }
                if c == min(1, channels - 1) { peakR = pk }
            }
        }
        return analyze(mono: mono, rate: buffer.format.sampleRate, levels: (peakL, peakR))
    }

    /// kernen: n mono-samples ind, bånd 0...1 ud
    func analyze(mono samples: [Float], rate: Double, levels: (Float, Float)) -> [Float]? {
        guard rate > 0, samples.count >= n else { return nil }
        if rate != edgesForRate { makeEdges(rate) }
        var windowed = [Float](repeating: 0, count: n)
        for i in 0..<n { windowed[i] = samples[i] * window[i] }

        var real = [Float](repeating: 0, count: n / 2)
        var imag = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
        let half = n / 2
        let l2 = log2n
        let fft = setup
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, l2, FFTDirection(FFT_FORWARD))
                mags.withUnsafeMutableBufferPointer { mp in
                    vDSP_zvmags(&split, 1, mp.baseAddress!, 1, vDSP_Length(half))
                }
            }
        }

        var out = [Float](repeating: 0, count: Self.bands)
        for b in 0..<Self.bands {
            let lo = edges[b], hi = max(edges[b] + 1, edges[b + 1])
            var m: Float = 0
            for k in lo..<min(hi, half) { m = max(m, mags[k]) }
            let db = 10 * log10(m + 1e-12)
            out[b] = min(1, max(0, (db - 8) / 46))
        }
        out.append(Self.level(levels.0))
        out.append(Self.level(levels.1))
        return out
    }
}

// MARK: - lyd-tap på AVPlayer (streams og filer der spilles via AVPlayer)

final class AVTapContext: @unchecked Sendable {
    let analyzer = SpectrumAnalyzer()
    let sink: @Sendable ([Float]) -> Void
    var sampleRate: Double = 44100
    var channels = 2
    var interleaved = false
    var isFloat = true
    init(sink: @escaping @Sendable ([Float]) -> Void) { self.sink = sink }

    static func context(_ tap: MTAudioProcessingTap) -> AVTapContext {
        Unmanaged<AVTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }
}

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<AVTapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let ctx = AVTapContext.context(tap)
    let asbd = format.pointee
    ctx.sampleRate = asbd.mSampleRate
    ctx.channels = max(1, Int(asbd.mChannelsPerFrame))
    ctx.interleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
    ctx.isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && asbd.mBitsPerChannel == 32
}

private let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferList, numberFramesOut, flagsOut in
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }
    let ctx = AVTapContext.context(tap)
    guard ctx.isFloat else { return }
    let frames = Int(numberFramesOut.pointee)
    let n = 1024
    guard frames > 0 else { return }
    let abl = UnsafeMutableAudioBufferListPointer(bufferList)
    var ptrs: [UnsafeMutablePointer<Float>] = []
    for b in abl {
        if let d = b.mData { ptrs.append(d.assumingMemoryBound(to: Float.self)) }
    }
    guard !ptrs.isEmpty else { return }
    let count = min(frames, n)
    let start = frames - count
    var mono = [Float](repeating: 0, count: n)
    var peakL: Float = 0, peakR: Float = 0
    if ctx.interleaved {
        let ch = ctx.channels
        let p = ptrs[0]
        for i in 0..<count {
            var sum: Float = 0
            for c in 0..<ch { sum += p[(start + i) * ch + c] }
            mono[i] = sum / Float(ch)
            peakL = max(peakL, abs(p[(start + i) * ch]))
            peakR = max(peakR, abs(p[(start + i) * ch + min(1, ch - 1)]))
        }
    } else {
        let k = Float(ptrs.count)
        for (c, p) in ptrs.enumerated() {
            var pk: Float = 0
            for i in 0..<count { mono[i] += p[start + i] / k; pk = max(pk, abs(p[start + i])) }
            if c == 0 { peakL = pk }
            if c == min(1, ptrs.count - 1) { peakR = pk }
        }
    }
    if let bands = ctx.analyzer.analyze(mono: mono, rate: ctx.sampleRate, levels: (peakL, peakR)) {
        ctx.sink(bands)
    }
}

/// Lav et AVAudioMix med et tap, der sender spektrum-bånd til `sink`.
func makeSpectrumMix(for track: AVAssetTrack, sink: @escaping @Sendable ([Float]) -> Void) -> AVAudioMix? {
    let ctx = AVTapContext(sink: sink)
    var callbacks = MTAudioProcessingTapCallbacks(
        version: Int32(kMTAudioProcessingTapCallbacksVersion_0),
        clientInfo: Unmanaged.passRetained(ctx).toOpaque(),
        init: tapInit,
        finalize: tapFinalize,
        prepare: tapPrepare,
        unprepare: tapUnprepare,
        process: tapProcess)
    var tapRef: Unmanaged<MTAudioProcessingTap>?
    let err = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                         kMTAudioProcessingTapCreationFlag_PostEffects, &tapRef)
    guard err == noErr, let tapRef else { return nil }
    let tap: MTAudioProcessingTap = tapRef.takeRetainedValue()
    let params = AVMutableAudioMixInputParameters(track: track)
    params.audioTapProcessor = tap
    let mix = AVMutableAudioMix()
    mix.inputParameters = [params]
    return mix
}

// MARK: - hurtige værdier (tid + spektrum) i eget objekt, så kun displayet tegnes om

@MainActor
final class Meter: ObservableObject {
    @Published var position: Double = 0
    @Published var spectrum = [Float](repeating: 0, count: SpectrumAnalyzer.outputs)
}

// MARK: - afspiller

@MainActor
final class Player: NSObject, ObservableObject {
    @Published private(set) var state: PlayState = .stopped {
        // ikonet følger med, også når vinduet er minimeret
        didSet { if state != oldValue { DockIcon.update(playing: state == .playing, paused: state == .paused) } }
    }
    @Published private(set) var source: Source = .library
    /// nøgle til farveforløbet når der ikke er et cover: streamens adresse eller albummet
    var gradientKey: String {
        if isLive { return currentStream?.url ?? "" }
        guard let t = current else { return "" }
        return t.artist + "|" + t.album
    }
    @Published private(set) var current: Track?
    @Published private(set) var currentStream: StreamItem?
    let meter = Meter()
    private(set) var position: Double = 0 {
        didSet { if abs(position - meter.position) > 0.0001 { meter.position = position } }
    }
    @Published private(set) var duration: Double = 0
    @Published private(set) var formatInfo = ""
    @Published private(set) var formatInfo2 = ""
    @Published private(set) var streamTitle = ""
    @Published private(set) var artwork: NSImage?
    private(set) var spectrum = [Float](repeating: 0, count: SpectrumAnalyzer.outputs) {
        didSet { meter.spectrum = spectrum }
    }
    @Published private(set) var errorText: String?

    /// "disk"-lampen: tidspunkt for sidste læsning af fil/cover
    @Published var diskActivity = Date.distantPast
    func touchDisk() { diskActivity = Date() }

    @Published var volume: Double = 1.0 {
        didSet { applyVolume(); UserDefaults.standard.set(volume, forKey: "volume") }
    }
    @Published var balance: Double = 0.5 {
        didSet { node.pan = Float(balance * 2 - 1) }
    }
    @Published var shuffle = false
    @Published var repeatAll = false

    private(set) var lastLibraryTrack: Track?
    private(set) var lastStream: StreamItem?

    var isLive: Bool { source == .stream }
    var hasSomething: Bool { current != nil || currentStream != nil }

    // motor til lokale filer
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    /// 10-bånds EQ mellem afspiller og mixer
    private let eqUnit = AVAudioUnitEQ(numberOfBands: EQSettings.bandCount)
    private var eqSub: AnyCancellable?
    private var file: AVAudioFile?
    private var seekFrame: AVAudioFramePosition = 0
    private var generation = 0
    private var queue: [Track] = []
    private var index = 0
    private let analyzer = SpectrumAnalyzer()
    private var tapInstalled = false
    private var timer: Timer?

    // AVPlayer til streams (og som reserve til filer motoren ikke kan læse)
    private var avPlayer: AVPlayer?
    private var avItem: AVPlayerItem?
    private var avTapAttached = false
    private var spectrumTarget = [Float](repeating: 0, count: SpectrumAnalyzer.outputs)
    private var avLive = false
    private var avStart = Date()
    private var avStatusObs: NSKeyValueObservation?
    private var avEndObserver: NSObjectProtocol?
    private var metaOutput: AVPlayerItemMetadataOutput?

    private var artCache: [URL: NSImage] = [:]

    override init() {
        super.init()
        if UserDefaults.standard.object(forKey: "volume") != nil {
            volume = UserDefaults.standard.double(forKey: "volume")
        }
        engine.attach(node)
        engine.attach(eqUnit)
        for (i, f) in EQSettings.frequencies.enumerated() {
            let b = eqUnit.bands[i]
            b.filterType = .parametric
            b.frequency = f
            b.bandwidth = 1.0
            b.gain = 0
            b.bypass = false
        }
        engine.connect(node, to: eqUnit, format: nil)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: nil)
        applyEQ(EQSettings.shared.gains)
        eqSub = EQSettings.shared.$gains.sink { [weak self] g in self?.applyEQ(g) }
        applyVolume()


        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { @Sendable [weak self] _ in
            // flere ændringer lige efter hinanden samles til én omkobling
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.resetItem?.cancel()
                let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.engineReset() } }
                self.resetItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
            }
        }

        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: offentlige kommandoer

    func play(_ track: Track, queue q: [Track]) {
        queue = q.isEmpty ? [track] : q
        index = queue.firstIndex(of: track) ?? 0
        // hurtige klik gennem flere albums: kun det sidst valgte indlæses (efter ~0,12 s)
        pendingLoad?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.load(track, autoplay: true) }
        }
        pendingLoad = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }
    private var pendingLoad: DispatchWorkItem?
    private var resetItem: DispatchWorkItem?
    private var connectedFormat: AVAudioFormat?

    func playAlbum(_ album: Album) {
        guard !album.tracks.isEmpty else { return }
        let first = shuffle ? album.tracks.randomElement()! : album.tracks[0]
        // spin-up: fra stop går der et øjeblik, før lyden kommer – som en cd-afspiller der finder sporet
        if state == .stopped {
            touchDisk()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                MainActor.assumeIsolated { self?.play(first, queue: album.tracks) }
            }
        } else {
            play(first, queue: album.tracks)
        }
    }

    func playStream(_ item: StreamItem) {
        stopEngine()
        stopAV()
        source = .stream
        currentStream = item
        lastStream = item
        current = nil
        artwork = nil
        duration = 0
        position = 0
        streamTitle = ""
        errorText = nil
        formatInfo = "stream · connecting …"
        formatInfo2 = ""
        state = .playing
        generation += 1
        let gen = generation
        Task { [weak self] in
            let url = await StreamStore.resolve(item.url)
            guard let self, gen == self.generation else { return }
            guard let url else {
                self.errorText = "invalid stream link"
                self.state = .stopped
                return
            }
            self.startAV(url, live: true)
        }
    }

    func playPressed() {
        switch state {
        case .playing: return
        case .paused: resume()
        case .stopped:
            if avPlayer != nil || (source == .stream && currentStream != nil) {
                if let s = currentStream { playStream(s) }
            } else if file != nil {
                resume()
            }
        }
    }

    func togglePlayPause() {
        state == .playing ? pause() : playPressed()
    }

    func pause() {
        guard state == .playing else { return }
        state = .paused
        // ultrakort fade, så pausen ikke klikker
        fade(to: 0, over: 0.045) { [weak self] in
            guard let self, self.state == .paused else { return }
            if let p = self.avPlayer { p.pause() } else { self.node.pause() }
            self.applyVolume()
        }
    }

    private var fadeTimer: Timer?
    private func fade(to target: Float, over dur: Double, done: @escaping () -> Void) {
        fadeTimer?.invalidate()
        let start = engine.mainMixerNode.outputVolume
        let steps = max(8, Int(dur / 0.008))
        var i = 0
        let t = Timer(timeInterval: dur / Double(steps), repeats: true) { [weak self] tm in
            MainActor.assumeIsolated {
                guard let self else { tm.invalidate(); return }
                i += 1
                let x = Float(i) / Float(steps)
                let v = start + (target - start) * x * x * (3 - 2 * x)          // blød s-kurve
                self.engine.mainMixerNode.outputVolume = v
                self.avPlayer?.volume = v
                if i >= steps { tm.invalidate(); self.fadeTimer = nil; done() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        fadeTimer = t
    }

    func resume() {
        if let p = avPlayer {
            if avLive, state == .stopped, let s = currentStream { playStream(s); return }
            p.play()
        } else if file != nil {
            try? startEngine()
            engine.mainMixerNode.outputVolume = 0
            node.play()
        } else { return }
        state = .playing
        engine.mainMixerNode.outputVolume = 0
        avPlayer?.volume = 0
        fade(to: gain, over: 0.35) {}                   // blød start efter pause
    }

    func stop() {
        if avPlayer != nil {
            if avLive {
                stopAV()
                formatInfo = "stream · stopped"
            } else {
                avPlayer?.pause()
                avPlayer?.seek(to: .zero)
            }
        } else if file != nil {
            generation += 1
            node.stop()
            schedule(from: 0)
        }
        position = 0
        state = .stopped
    }

    func next() { advance(user: true) }

    func previous() {
        guard source == .library, !queue.isEmpty else { return }
        if position > 3 { seek(toFraction: 0); return }
        if index > 0 { index -= 1 } else if repeatAll { index = queue.count - 1 }
        load(queue[index], autoplay: state != .stopped)
    }

    /// spol relativt (sekunder) – kun lokale filer
    func skip(_ seconds: Double) {
        guard duration > 0, !isLive, hasSomething else { return }
        seek(toFraction: (position + seconds) / duration)
    }

    func seek(toFraction f: Double) {
        guard duration > 0, !isLive else { return }
        let target = max(0, min(1, f)) * duration
        if let p = avPlayer {
            p.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        } else if let file {
            let wasPlaying = state == .playing
            generation += 1
            node.stop()
            schedule(from: AVAudioFramePosition(target * file.processingFormat.sampleRate))
            if wasPlaying { node.play() } else if state == .stopped { state = .paused }
        }
        position = target
    }

    /// "bibliotek"-knappen: gå tilbage til sidste nummer fra biblioteket
    func switchToLibrary() {
        guard source == .stream, let t = lastLibraryTrack else { return }
        load(t, autoplay: true)
    }

    // MARK: intern

    private func load(_ track: Track, autoplay: Bool) {
        touchDisk()
        stopAV()
        generation += 1
        node.stop()
        source = .library
        current = track
        lastLibraryTrack = track
        currentStream = nil
        streamTitle = ""
        errorText = nil
        position = 0
        loadArtwork(track)

        do {
            let f = try AVAudioFile(forReading: track.url)
            file = f
            // kobl kun lydkæden om, når formatet faktisk skifter (fx 44,1 -> 96 kHz),
            // og med motoren stoppet – omkobling i en kørende motor kan fryse brugerfladen
            if connectedFormat != f.processingFormat {
                if engine.isRunning { engine.stop() }
                engine.disconnectNodeOutput(node)
                engine.disconnectNodeOutput(eqUnit)
                engine.connect(node, to: eqUnit, format: f.processingFormat)
                engine.connect(eqUnit, to: engine.mainMixerNode, format: f.processingFormat)
                connectedFormat = f.processingFormat
            }
            node.pan = Float(balance * 2 - 1)
            try startEngine()
            duration = Double(f.length) / f.processingFormat.sampleRate
            let asbd = f.fileFormat.streamDescription.pointee
            (formatInfo, formatInfo2) = Player.describe(url: track.url, rate: f.fileFormat.sampleRate,
                                                        channels: Int(f.fileFormat.channelCount), duration: duration,
                                                        codec: asbd.mFormatID, flags: asbd.mFormatFlags,
                                                        bits: asbd.mBitsPerChannel)
            schedule(from: 0)
            if autoplay { node.play(); state = .playing } else { state = .stopped }
        } catch {
            // fx mp4 med video: lad AVPlayer klare den
            file = nil
            duration = track.duration
            (formatInfo, formatInfo2) = Player.describe(url: track.url, rate: 0, channels: 0, duration: track.duration)
            startAV(track.url, live: false)
            if !autoplay { avPlayer?.pause(); state = .stopped }
        }
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let f = file else { return }
        let start = max(0, min(frame, f.length))
        seekFrame = start
        let count = AVAudioFrameCount(f.length - start)
        guard count > 0 else { return }
        let gen = generation
        node.scheduleSegment(f, startingFrame: start, frameCount: count, at: nil,
                             completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.segmentDone(gen) }
        }
    }

    private func segmentDone(_ gen: Int) {
        guard gen == generation, state == .playing else { return }
        advance(user: false)
    }

    private func advance(user: Bool) {
        guard source == .library, !queue.isEmpty else { return }
        if shuffle && queue.count > 1 {
            var i = index
            while i == index { i = Int.random(in: 0..<queue.count) }
            index = i
        } else if index + 1 < queue.count {
            index += 1
        } else if repeatAll || user {
            index = 0
        } else {
            stop()
            return
        }
        load(queue[index], autoplay: user ? state != .stopped : true)
    }

    /// Start lydmotoren og sæt VU-målingen på mixeren, når motoren kører
    /// (sat på før start, får den på nogle maskiner aldrig lyd).
    private func startEngine() throws {
        if !engine.isRunning { try engine.start() }
        guard !tapInstalled else { return }
        let mixer = engine.mainMixerNode
        mixer.removeTap(onBus: 0)
        let analyzer = self.analyzer
        let format = mixer.outputFormat(forBus: 0)
        mixer.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [weak self] buf, _ in
            guard let bands = analyzer.process(buf) else { return }
            Task { @MainActor [weak self] in self?.feedSpectrum(bands) }
        }
        tapInstalled = true
    }

    private func stopEngine() {
        generation += 1
        node.stop()
        file = nil
    }

    private func startAV(_ url: URL, live: Bool) {
        stopAV()
        let item = AVPlayerItem(url: url)
        let out = AVPlayerItemMetadataOutput(identifiers: nil)
        out.setDelegate(self, queue: .main)
        item.add(out)
        metaOutput = out

        let p = AVPlayer(playerItem: item)
        p.volume = gain
        avPlayer = p
        avItem = item
        avTapAttached = false
        avLive = live
        avStart = Date()

        avStatusObs = item.observe(\.status, options: [.new]) { @Sendable [weak self] it, _ in
            let failed = it.status == .failed
            let ready = it.status == .readyToPlay
            let dur = it.duration.seconds
            Task { @MainActor [weak self] in self?.avStatus(failed: failed, ready: ready, duration: dur) }
        }
        avEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.avEnded() }
        }
        p.play()
        state = .playing
    }

    private func stopAV() {
        avPlayer?.pause()
        avPlayer = nil
        avItem?.audioMix = nil
        avItem = nil
        avTapAttached = false
        avStatusObs = nil
        if let o = avEndObserver { NotificationCenter.default.removeObserver(o) }
        avEndObserver = nil
        metaOutput = nil
    }

    private func avStatus(failed: Bool, ready: Bool, duration d: Double) {
        if failed {
            errorText = isLive ? "cannot connect to stream" : "cannot play the file"
            state = .stopped
            formatInfo = isLive ? "stream · error" : formatInfo
        } else if ready {
            attachAVTap()
            if isLive {
                formatInfo = "stream"
                probeStreamFormat()
            } else if d.isFinite, d > 0 {
                duration = d
            }
        }
    }

    /// streams: find codec, bitrate og samplerate (fx "AAC · 320 kbps" / "44.1 khz · stereo").
    /// Bitraten kommer først efter lidt tid, så vi kigger igen et par gange.
    private func probeStreamFormat(attempt: Int = 0) {
        guard isLive, let item = avItem else { return }
        let gen = generation
        let fromItem = item.tracks.compactMap { $0.assetTrack }.first { $0.mediaType == .audio }
        let track = fromItem ?? item.asset.tracks(withMediaType: .audio).first

        var codec = ""
        var rate: Double = 0
        var channels = 0
        if let track, let any = track.formatDescriptions.first {
            let fd = any as! CMFormatDescription
            codec = Self.codecName(CMFormatDescriptionGetMediaSubType(fd))
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                rate = asbd.mSampleRate
                channels = Int(asbd.mChannelsPerFrame)
            }
        }
        // bitrate: den annoncerede (hls) > sporets egen > målt, rundet til nærmeste gængse værdi
        var kbps = 0
        if let ev = item.accessLog()?.events.last {
            if ev.indicatedBitrate > 0 { kbps = Int((ev.indicatedBitrate / 1000).rounded()) }
            else if ev.observedBitrate > 0, attempt >= 2 { kbps = Self.snapBitrate(ev.observedBitrate / 1000) }
        }
        if kbps == 0, let track, track.estimatedDataRate > 0 {
            kbps = Int((Double(track.estimatedDataRate) / 1000).rounded())
        }

        var first = [codec.isEmpty ? "stream" : codec]
        if kbps > 0 { first.append("\(kbps) kbps") }
        var second: [String] = []
        if rate > 0 {
            let k = rate / 1000
            second.append(k == k.rounded() ? "\(Int(k)) khz" : String(format: "%.1f khz", k))
        }
        if channels > 0 { second.append(channels == 1 ? "mono" : "stereo") }
        if !codec.isEmpty || kbps > 0 {
            formatInfo = first.joined(separator: " · ")
            formatInfo2 = second.joined(separator: " · ")
        }
        // prøv igen et par gange, til bitraten er fundet
        if kbps == 0 || codec.isEmpty, attempt < 6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, gen == self.generation else { return }
                self.probeStreamFormat(attempt: attempt + 1)
            }
        }
    }

    private static func codecName(_ t: FourCharCode) -> String {
        switch t {
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD: return "AAC"
        case kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC+"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEGLayer2: return "MP2"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatOpus: return "OPUS"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatLinearPCM: return "PCM"
        default: return ""
        }
    }

    /// målt netværks-bitrate svinger: ram den nærmeste gængse stream-bitrate
    private static func snapBitrate(_ k: Double) -> Int {
        let common: [Double] = [32, 48, 64, 96, 128, 160, 192, 256, 320]
        return Int(common.min { abs($0 - k) < abs($1 - k) } ?? k.rounded())
    }

    /// VU til AVPlayer: find lydsporet og sæt tap på (virker ikke på hls/m3u8-streams)
    private func attachAVTap(attempt: Int = 0) {
        guard let item = avItem, !avTapAttached else { return }
        let fromItem = item.tracks.compactMap { $0.assetTrack }.first { $0.mediaType == .audio }
        let track = fromItem ?? item.asset.tracks(withMediaType: .audio).first
        guard let track else {
            if attempt < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    self?.attachAVTap(attempt: attempt + 1)
                }
            }
            return
        }
        let mix = makeSpectrumMix(for: track) { @Sendable [weak self] bands in
            Task { @MainActor [weak self] in self?.feedSpectrum(bands) }
        }
        if let mix {
            item.audioMix = mix
            avTapAttached = true
        }
    }

    private func avEnded() {
        guard !avLive else { return }
        advance(user: false)
    }

    private func engineReset() {
        guard let f = file, avPlayer == nil else { return }
        let wasPlaying = state == .playing
        generation += 1
        node.stop()
        if engine.isRunning { engine.stop() }
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(eqUnit)
        engine.connect(node, to: eqUnit, format: f.processingFormat)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: f.processingFormat)
        connectedFormat = f.processingFormat
        tapInstalled = false
        try? startEngine()
        schedule(from: AVAudioFramePosition(position * f.processingFormat.sampleRate))
        if wasPlaying { node.play() }
    }

    private func applyEQ(_ gains: [Float]) {
        for (i, g) in gains.enumerated() where i < eqUnit.bands.count {
            eqUnit.bands[i].gain = g
            eqUnit.bands[i].bypass = abs(g) < 0.05
        }
        // headroom ved løft, så det ikke klipper
        eqUnit.globalGain = -max(0, gains.max() ?? 0) * 0.5
    }

    private var ducked = false
    private var gain: Float { Float(volume * volume) * (ducked ? 0.12 : 1) }

    /// dæmp musikken (fx mens en prøve spiller i anbefalingsvinduet)
    func duck(_ on: Bool) {
        guard ducked != on else { return }
        ducked = on
        if state == .playing { fade(to: gain, over: 0.4) {} } else { applyVolume() }
    }

    private func applyVolume() {
        engine.mainMixerNode.outputVolume = gain
        avPlayer?.volume = gain
    }

    private func tick() {
        smoothSpectrum()
        if let p = avPlayer {
            if avLive {
                if state == .playing { position = Date().timeIntervalSince(avStart) }
            } else {
                let t = p.currentTime().seconds
                if t.isFinite { position = t }
            }
        } else if let f = file, state == .playing,
                  let nt = node.lastRenderTime, let pt = node.playerTime(forNodeTime: nt) {
            let t = Double(seekFrame + pt.sampleTime) / pt.sampleRate
            position = min(max(0, t), Double(f.length) / f.processingFormat.sampleRate)
        }
    }

    /// nye målinger: hæv målet (toppen holdes til næste billede)
    private func feedSpectrum(_ bands: [Float]) {
        for i in 0..<min(spectrumTarget.count, bands.count) {
            spectrumTarget[i] = max(spectrumTarget[i], bands[i])
        }
    }

    /// 60 gange i sekundet: søjlerne glider mod målet – hurtigt op, roligt ned
    private func smoothSpectrum() {
        let playing = state == .playing
        var s = spectrum
        var changed = false
        for i in 0..<s.count {
            let target: Float = playing ? spectrumTarget[i] : 0
            let diff = target - s[i]
            let k: Float = diff > 0 ? 0.66 : 0.19        // 30 Hz (samme fornemmelse som før ved 60)
            let v = s[i] + diff * k
            if abs(v - s[i]) > 0.0005 { changed = true }
            s[i] = v
            spectrumTarget[i] *= 0.81
        }
        // intet at tegne, når vinduet ikke kan ses (skjult, minimeret, anden skærm)
        if changed, AppVisibility.shared.visible { spectrum = s }
    }

    private func loadArtwork(_ t: Track) {
        let folder = t.url.deletingLastPathComponent()
        if let img = artCache[folder] { artwork = img; return }
        artwork = nil
        Task { [weak self] in
            var img = await Library.loadArtwork(for: t)
            // intet i filen eller mappen: hent fra nettet (Apples musikdatabase)
            if img == nil { self?.touchDisk() }
            if img == nil, let data = await CoverFetcher.shared.cover(artist: t.artist, album: t.album) {
                img = NSImage(data: data)
                if img != nil { Player.saveCoverInFolder(data, folder: folder, album: t.album) }
            }
            guard let self else { return }
            if let img { self.artCache[folder] = img }
            if self.current == t { self.artwork = img }
        }
    }

    /// Læg det hentede cover som cover.jpg i albummappen (overskriver aldrig et eksisterende billede).
    nonisolated static func saveCoverInFolder(_ data: Data, folder: URL, album: String) {
        let skip: Set<String> = ["loose tracks", "løse numre"]
        guard !skip.contains(album.lowercased()) else { return }
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let hasImage = files.contains { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
        guard !hasImage, fm.isWritableFile(atPath: folder.path) else { return }
        try? data.write(to: folder.appendingPathComponent("cover.jpg"), options: .withoutOverwriting)
    }

    fileprivate func setStreamTitle(_ s: String) {
        let title = s.lowercased()
        guard title != streamTitle else { return }
        streamTitle = title
        fetchStreamCover(for: s)
    }

    /// "kunstner - titel" fra streamen, delt op (nil hvis stationen sender noget andet)
    var streamParts: (artist: String, title: String)? {
        let parts = streamTitle.components(separatedBy: " - ")
        guard parts.count >= 2 else { return nil }
        let a = parts[0].trimmingCharacters(in: .whitespaces)
        let t = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
        return (a.isEmpty || t.isEmpty) ? nil : (a, t)
    }

    /// streams sender som regel "kunstner - titel": slå sangen op og vis coveret
    private func fetchStreamCover(for raw: String) {
        artwork = nil
        let parts = raw.components(separatedBy: " - ")
        guard parts.count >= 2 else { return }
        let artist = parts[0].trimmingCharacters(in: .whitespaces)
        let title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, !title.isEmpty else { return }
        let wanted = streamTitle
        Task { [weak self] in
            let data = await CoverFetcher.shared.songCover(artist: artist, title: title)
            guard let self, self.source == .stream, self.streamTitle == wanted,
                  let data, let img = NSImage(data: data) else { return }
            self.artwork = img
        }
    }

    static func describe(url: URL, rate: Double, channels: Int, duration: Double,
                         codec: AudioFormatID = 0, flags: AudioFormatFlags = 0, bits: UInt32 = 0) -> (String, String) {
        let lossless = codec == kAudioFormatAppleLossless || codec == kAudioFormatFLAC
        var first = [codec == kAudioFormatAppleLossless ? "alac" : url.pathExtension.lowercased()]
        let compressed = ["mp3", "m4a", "mp4", "aac", "flac", "alac"].contains(first[0])
        if compressed, duration > 0,
           let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            let kbps = Int((Double(size) * 8 / duration / 1000).rounded())
            first.append("\(kbps) kbps")
        }
        var second: [String] = []
        if rate > 0 {
            let k = rate / 1000
            second.append(k == k.rounded() ? "\(Int(k)) khz" : String(format: "%.1f khz", k))
        }
        // bitdybde: alac/flac gemmer den i flags, pcm (wav/aiff) i mBitsPerChannel
        var depth = 0
        if lossless {
            switch flags {          // kAppleLosslessFormatFlag_16/20/24/32BitSourceData
            case 1: depth = 16
            case 2: depth = 20
            case 3: depth = 24
            case 4: depth = 32
            default: depth = 0
            }
        } else if codec == kAudioFormatLinearPCM {
            depth = Int(bits)
        }
        if depth > 0 { second.append("\(depth) bit") }
        if channels > 0 { second.append(channels == 1 ? "mono" : "stereo") }
        return (first.joined(separator: " · "), second.joined(separator: " · "))
    }

    // MARK: tekster til displayet

    var trackOfText: String {
        guard source == .library, current != nil, !queue.isEmpty else { return "" }
        return "track \(index + 1) of \(queue.count)"
    }

    /// nummer i køen og antal (lcd'et viser "track 03/11")
    var trackPosition: (Int, Int)? {
        guard source == .library, current != nil, !queue.isEmpty else { return nil }
        return (index + 1, queue.count)
    }

    var nextText: String {
        guard source == .library, current != nil, !queue.isEmpty else { return "" }
        if shuffle { return "next: random" }
        if index + 1 < queue.count { return "next: " + queue[index + 1].title.lowercased() }
        return repeatAll ? "next: " + queue[0].title.lowercased() : "last track"
    }
}

// MARK: - stream-titel (icy metadata)

extension Player: AVPlayerItemMetadataOutputPushDelegate {
    nonisolated func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                                    didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                                    from track: AVPlayerItemTrack?) {
        var title: String?
        for g in groups {
            for item in g.items {
                let id = item.identifier?.rawValue.lowercased() ?? ""
                if id.contains("streamtitle") || item.commonKey == .commonKeyTitle {
                    title = item.stringValue
                }
            }
        }
        guard let t = title, !t.isEmpty else { return }
        Task { @MainActor [weak self] in self?.setStreamTitle(t) }
    }
}


/// er der et synligt vindue? (macOS siger til, når vinduer er dækket, minimeret eller app'en skjult)
@MainActor
final class AppVisibility {
    static let shared = AppVisibility()
    private(set) var visible = true
    private init() {
        for n in [NSWindow.didChangeOcclusionStateNotification, NSApplication.didHideNotification,
                  NSApplication.didUnhideNotification, NSWindow.didMiniaturizeNotification,
                  NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppVisibility.shared.update() }
            }
        }
    }
    func update() {
        visible = !NSApp.isHidden && NSApp.windows.contains {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        }
    }
}
