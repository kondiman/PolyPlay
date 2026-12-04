import SwiftUI
import AppKit
import CoreImage

// MARK: - visuals: abstrakt, dæmpet kunst ud fra coveret, koblet til musikken
//
// Starter af sig selv, når musikken spiller og ingen har rørt Mac'en:
//   efter 2 min -> overtager playerens vindue, efter 5 min -> hele skærmen.
// Klik på coveret starter dem med det samme. Enhver bevægelse/tast stopper dem.
//
// Alt regnes på grafikkortet med Core Image (ca. 30 billeder i sekundet i 1280×720).

@MainActor
final class VisualsController: ObservableObject {
    static let shared = VisualsController()

    enum Mode { case off, window, fullscreen }
    @Published private(set) var mode: Mode = .off

    static let windowAfter: TimeInterval = 120
    static let fullscreenAfter: TimeInterval = 300

    let engine = VisualsEngine()
    private weak var player: Player?
    private weak var video: VideoController?
    private var timer: Timer?
    private var lastIdle: TimeInterval = 0
    private var startedAt = Date()
    private var fsWindow: NSWindow?
    private var prefetched: URL?
    private var inputMonitor: Any?
    private var mouseTravel: CGFloat = 0

    func attach(player: Player, video: VideoController) {
        self.player = player
        self.video = video
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// klik på coveret
    func startManual() {
        guard canRun else { return }
        start(.window)
    }

    /// ⌘F eller dobbeltklik på coveret: direkte i fuld skærm
    func fullscreenNow() {
        guard canRun else { return }
        if mode == .fullscreen { return }
        if mode == .off { start(.window) }
        enterFullscreen()
    }

    private var canRun: Bool {
        guard let player else { return false }
        return player.state == .playing && !(video?.isActive ?? false)
    }

    /// sekunder siden sidste tast/mus på hele Mac'en (som en pauseskærm)
    private static func systemIdle() -> TimeInterval {
        let any = CGEventType(rawValue: ~0) ?? .null
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    private func tick() {
        let idle = Self.systemIdle()
        defer { lastIdle = idle }
        // læs rytmen i nummeret på forhånd, så den er klar når visuals starter
        if let u = player?.current?.url, u != prefetched {
            prefetched = u
            Task { _ = await BeatAnalyzer.shared.map(for: u) }
        }
        if mode != .off {
            if !canRun { stop(); return }
            // i fuld skærm lukker kun rigtige tryk/bevægelser (se inputMonitor)
            if mode == .fullscreen { return }
            let grace = Date().timeIntervalSince(startedAt) < 2.5
            // aktivitet: idle-tiden er faldet tydeligt siden sidst
            if !grace && idle < 0.6 && lastIdle > 1.5 { stop(); return }
            if mode == .window, idle >= Self.fullscreenAfter { enterFullscreen() }
            return
        }
        guard canRun else { return }
        let windowVisible = NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && !($0 is FullscreenWindow) }
        if idle >= Self.fullscreenAfter {
            start(.window)
            enterFullscreen()
        } else if idle >= Self.windowAfter, windowVisible {
            start(.window)
        }
    }

    private func start(_ m: Mode) {
        guard let player else { return }
        startedAt = Date()
        engine.start(player: player)
        withAnimation(.easeInOut(duration: 1.2)) { mode = m }
    }

    func stop() {
        if let m = inputMonitor { NSEvent.removeMonitor(m); inputMonitor = nil }
        if let w = fsWindow {
            NSApp.presentationOptions = []
            NSCursor.setHiddenUntilMouseMoves(false)
            w.orderOut(nil)
            w.contentView = nil
            fsWindow = nil
        }
        engine.stop()
        withAnimation(.easeInOut(duration: 0.4)) { mode = .off }
    }

    private func enterFullscreen() {
        guard fsWindow == nil, let player else { return }
        let screen = NSApp.windows.first(where: { $0.isVisible })?.screen ?? NSScreen.main
        guard let screen else { return }
        let win = FullscreenWindow(contentRect: screen.frame, styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        win.hasShadow = false
        win.acceptsMouseMovedEvents = true
        win.contentView = NSHostingView(rootView: VisualsScreen(engine: engine, player: player))
        win.setFrame(screen.frame, display: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        win.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        fsWindow = win
        startedAt = Date()
        mode = .fullscreen
        // luk ved tast, klik, scroll eller en tydelig musebevægelse (ikke bare et ryk)
        mouseTravel = 0
        if inputMonitor == nil {
            inputMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, self.mode == .fullscreen,
                          Date().timeIntervalSince(self.startedAt) > 1.2 else { return }
                    if e.type == .mouseMoved {
                        self.mouseTravel += abs(e.deltaX) + abs(e.deltaY)
                        if self.mouseTravel < 40 { return }
                    }
                    self.stop()
                }
                return e.type == .keyDown ? nil : e
            }
        }
    }
}

// MARK: - visning

/// billedet fra motoren + kunstner · titel, småt i hjørnet
/// kun billedet – ingen tekst
struct VisualsScreen: View {
    @ObservedObject var engine: VisualsEngine
    @ObservedObject var player: Player

    var body: some View {
        VisualsLayerView(engine: engine)
            .background(Color.black)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { VisualsController.shared.fullscreenNow() }
            .onTapGesture { VisualsController.shared.stop() }
    }
}

struct VisualsLayerView: NSViewRepresentable {
    let engine: VisualsEngine

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = CALayer()
        l.backgroundColor = NSColor.black.cgColor
        l.contentsGravity = .resizeAspectFill
        l.masksToBounds = true
        v.layer = l
        engine.add(l)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        nsView.layer?.contents = nil
    }
}

// MARK: - motoren

@MainActor
final class VisualsEngine: ObservableObject {
    /// hvilket billede der bruges lige nu (fx "live · 1998"); tom = albummets cover
    @Published private(set) var label = ""
    /// en linje af historien bag nummeret (skifter ved sceneskift)
    @Published private(set) var storyLine = ""
    private var story: [String] = []
    private var storyIdx = -1

    /// klassiske greb fra videoredigering
    enum Scene: CaseIterable { case dissolve, exposure, mono, duotone, diptych, glitch, detail }

    let size = CGSize(width: 1280, height: 720)
    private var rect: CGRect { CGRect(origin: .zero, size: size) }
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private let layers = NSHashTable<CALayer>.weakObjects()
    private weak var player: Player?
    private var timer: Timer?

    // kildebilledet
    private weak var srcNS: NSImage?
    private var base: CIImage?
    private var soft: CIImage?
    private var prev: CIImage?

    // billeder omkring albummet og nummeret (koncertfotos fra perioden, singler)
    private var pool: [ArtistImage] = []
    private var poolKey = ""
    private var poolIdx = -1
    private var dissolveFrom: CIImage?
    private var dissolveStart: Double = 0
    private var preparedCache: [ObjectIdentifier: (base: CIImage, soft: CIImage)] = [:]

    // analyse af musikken
    private var t: Double = 0
    private var lastBass: Float = 0
    private var beat = 0
    private var lastBeatT: Double = -10
    private var intervals: [Double] = []
    private var energyAvg: Float = 0.3
    private var brightAvg: Float = 0.3
    private var onsetsRecent: [Double] = []
    private var flash: Double = 0
    private var scene: Scene = .dissolve
    private var sceneStart: Double = 0
    private var sceneBeat = 0

    func add(_ layer: CALayer) { layers.add(layer) }

    func start(player: Player) {
        self.player = player
        guard timer == nil else { return }
        prev = nil
        t = 0
        let tm = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        prev = nil
    }

    // MARK: et billede

    private func step() {
        guard let player, !layers.allObjects.isEmpty else { return }
        t += 1.0 / 30.0
        loadPool(player)
        let chosen = (poolIdx >= 0 && poolIdx < pool.count) ? pool[poolIdx].image : player.artwork
        let nextIdx = pool.isEmpty ? -1 : (poolIdx + 1 >= pool.count ? -1 : poolIdx + 1)
        let other = nextIdx >= 0 ? pool[nextIdx].image : player.artwork
        prepareSource(chosen)
        guard let base, let soft else { return }
        let otherImg = prepared(other)?.base ?? base

        // --- lyd -> tal
        let s = player.meter.spectrum
        func avg(_ r: Range<Int>) -> Float {
            let v = r.filter { $0 < s.count }.map { s[$0] }
            return v.isEmpty ? 0 : v.reduce(0, +) / Float(v.count)
        }
        let bass = avg(0..<4), mid = avg(6..<16), treb = avg(20..<32)
        energyAvg = energyAvg * 0.995 + (bass + mid) * 0.5 * 0.005
        brightAvg = brightAvg * 0.995 + treb * 0.005

        // stortromme: pludselig stigning i bassen
        let flux = bass - lastBass
        lastBass = bass
        var onBeat = false
        if flux > 0.12, bass > 0.35, t - lastBeatT > 0.24 {
            if t - lastBeatT < 2 { intervals.append(t - lastBeatT); if intervals.count > 8 { intervals.removeFirst() } }
            lastBeatT = t
            beat += 1
            onBeat = true
            onsetsRecent.append(t)
        }
        onsetsRecent.removeAll { t - $0 > 8 }
        var sinceBeat = t - lastBeatT
        var pos = beat % 4
        var sinceHit = sinceBeat                       // tid siden sidste stortromme
        var rate = Double(onsetsRecent.count) / 8.0    // anslag pr. sekund
        var toChange: Double? = nil                    // sekunder til næste sceneskift (kendes på forhånd)

        // filer: rytmen er læst på forhånd fra bølgeformen -> præcise slag, 1'ere og stortrommer
        updateBeatMap(player)
        if let map = beatMap, player.current?.url == beatURL {
            onBeat = false
            let tt = player.meter.position
            if let i = map.beatIndex(at: tt) {
                if i != beat {
                    if abs(i - beat) > 8 { sceneBeat = i }   // spolet: start forfra
                    beat = i
                    onBeat = true
                }
                sinceBeat = tt - map.beats[i]
                pos = map.position(i)
                // næste 1'er mindst to takter efter sidste skift
                let first = sceneBeat + 16
                let j = first + ((map.downbeat - first) % 4 + 4) % 4
                if j < map.beats.count { toChange = map.beats[j] - tt }
            }
            sinceHit = map.lastKick(at: tt).map { tt - $0 } ?? 9
            rate = Double(map.kicks.filter { $0 > tt - 8 && $0 <= tt }.count) / 8.0
        }
        // tempo og mood: 0 = roligt/ambient, 1 = hårdt og hurtigt
        let intensity = min(1, max(0, rate / 2.6 * 0.6 + Double(energyAvg) * 0.8))
        let dark = brightAvg < 0.18

        // --- scene: skiftes hver anden takt (eller hvert 8. sekund uden takt)
        let barsDone = (beat - sceneBeat) / 16
        // dissolve-scener blander allerede over til næste billede op til 1'eren (se nedenfor)
        let preBlended = toChange != nil && (scene == .dissolve || scene == .exposure)
        if (onBeat && pos == 0 && barsDone >= 1) || t - sceneStart > (rate < 0.4 ? 18 : (beatMap == nil ? 24 : 60)) {
            scene = pickScene(intensity)
            sceneStart = t
            sceneBeat = beat
            flash = intensity > 0.25 ? 1 : 0.6
            // næste billede fra albummets univers; efter det sidste tilbage til coveret
            if !pool.isEmpty {
                dissolveFrom = preBlended ? nil : prev
                dissolveStart = t
                // videobilleder vises i rækkefølge, så det læses som den officielle video
                poolIdx = poolIdx + 1 >= pool.count ? -1 : poolIdx + 1
                label = poolIdx >= 0 ? pool[poolIdx].label : ""
            }

        }
        flash = max(0, flash - 1.0 / 30.0 / 0.6)

        // --- billedet
        let hit = exp(-sinceBeat * 4)                       // 1 på slaget, falder hurtigt
        var img = drift(base, soft)
        switch scene {
        case .dissolve: break
        case .exposure: img = exposure(img, otherImg)
        case .mono: img = mono(img, hit: hit)
        case .duotone: img = duotone(img, hit: hit, dark: dark)
        case .diptych: img = diptych(img, otherImg, swap: (beat / 4) % 2 == 1)
        case .glitch: img = rgbSplit(breakup(img, seed: beat, since: sinceBeat, bass: bass), hit: hit)
        case .detail: img = detail(base, seed: beat / 4)       // nyt udsnit pr. takt, ikke pr. slag
        }

        // zoom-ind på stortrommen: et hurtigt skub ind, der slipper igen; hver 8. slag et hårdt snit tæt på
        if sinceHit < 0.35 {
            let k = CGFloat(exp(-sinceHit * 9))
            let hard = beat % 16 == 15
            let z = 1 + k * (hard ? 0.45 : 0.035)
            var rr = SeededRandom(seed: UInt64(beat * 5 + 1))
            let cx = size.width * CGFloat(0.3 + Double(rr.next(40)) / 100)
            let cy = size.height * CGFloat(0.3 + Double(rr.next(40)) / 100)
            let ang = hard ? (CGFloat(rr.next(200)) / 100 - 1) * 0.1 * k : 0
            let tr = CGAffineTransform(translationX: cx, y: cy).rotated(by: ang).scaledBy(x: z, y: z).translatedBy(x: -cx, y: -cy)
            img = img.clampedToExtent().transformed(by: tr).cropped(to: rect)
        }

        // kendt sceneskift lige om lidt: bland over til næste billede, så dissolven lander på 1'eren
        if let tc = toChange, scene == .dissolve || scene == .exposure, !pool.isEmpty {
            let d = min(3.5, max(1.2, 8 * 60 / max(60, beatMap?.bpm ?? 120)))
            if tc < d {
                let k = 1 - tc / d
                img = mix(img, drift(otherImg, otherImg), CGFloat(k * k * (3 - 2 * k)))
            }
        }

        // grafiske brud: på stortrommen skærer sorte (af og til hvide) bjælker hårdt gennem billedet
        if sinceHit < 0.1, intensity > 0.45, pos == 3, beat % 8 == 7 {
            img = graphicBreak(img, seed: beat)
        }

        // skift af billede: lang dissolve (eller hårdt klip i de grafiske scener)
        if let from = dissolveFrom {
            let k = (t - dissolveStart) / 3.5
            if k >= 1 || scene == .mono || scene == .glitch { dissolveFrom = nil }
            else { img = mix(from, img, CGFloat(k * k * (3 - 2 * k))) }
        }

        // dobbelteksponering på stortrommen
        if sinceHit < 0.5 {
            let k = CGFloat(1 - sinceHit / 0.5) * 0.14
            let a = Double(beat) * 2.4
            let ghost = img.transformed(by: CGAffineTransform(translationX: CGFloat(cos(a)) * 40, y: CGFloat(sin(a)) * 26))
            let lit = ghost.applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: img])
            img = mix(img, lit, k)
        }

        // efterslæb: tidligere billeder hænger ved (længere spor når det er roligt)
        if let prev {
            let keep = scene == .dissolve || scene == .exposure ? 0.6 - 0.2 * intensity : 0.3 - 0.15 * intensity
            img = mix(img, prev, CGFloat(keep))
        }

        // pixels på 4-slaget (kun når der er gang i den)
        if pos == 3, sinceBeat < 0.3, intensity > 0.7, scene == .glitch {
            let k = 1 - sinceBeat / 0.3
            img = img.applyingFilter("CIPixellate", parameters: [
                "inputScale": 8 + 40 * k, "inputCenter": CIVector(x: 0, y: 0)]).cropped(to: rect)
        }

        // farve-flash med blur ved sceneskift
        if flash > 0.01 {
            let k = CGFloat(pow(flash, 2))
            let bl = img.clampedToExtent().applyingGaussianBlur(sigma: Double(4 + 26 * k)).cropped(to: rect)
            // koldt, næsten hvidt udbrud – ingen farver
            let c0 = dark ? CIColor(red: 0.0, green: 0.0, blue: 0.0) : CIColor(red: 0.05, green: 0.06, blue: 0.07)
            let tint = bl.applyingFilter("CIFalseColor", parameters: [
                "inputColor0": c0, "inputColor1": CIColor(red: 0.96, green: 0.97, blue: 1.0)])
            img = mix(img, tint, k * 0.85)
        }

        // korn, mere på hihatten
        let grain = CIFilter(name: "CIRandomGenerator")?.outputImage?
            .transformed(by: CGAffineTransform(translationX: CGFloat.random(in: 0...400), y: CGFloat.random(in: 0...400)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(0.035 + 0.11 * Double(treb)))])
            .cropped(to: rect)
        if let grain { img = grain.composited(over: img) }

        // bloom: højlys der gløder, mere på bassen
        img = img.applyingFilter("CIBloom", parameters: ["inputRadius": 14 + 10 * Double(bass),
                                                         "inputIntensity": 0.55 + 0.5 * Double(bass)]).cropped(to: rect)
        img = img.applyingFilter("CIVignette", parameters: ["inputIntensity": 0.95, "inputRadius": 1.5]).cropped(to: rect)

        guard let cg = ctx.createCGImage(img, from: rect) else { return }
        prev = CIImage(cgImage: cg)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in layers.allObjects { l.contents = cg }
        CATransaction.commit()
    }

    private func loadPool(_ player: Player) {
        let artist: String
        var album = ""
        var title = ""
        var year = 0
        if let t = player.current {
            artist = t.artist
            title = t.title
            album = t.album
            year = Int(t.year.prefix(4)) ?? 0
        } else if let p = player.streamParts {
            artist = p.artist
            title = p.title
        } else {
            artist = ""
        }
        let key = CoverFetcher.normalize(artist) + "|\(year)|" + CoverFetcher.normalize(title)
        guard key != poolKey else { return }
        poolKey = key
        pool = []
        poolIdx = -1
        label = ""
        story = []
        storyIdx = -1
        storyLine = ""
        guard !artist.isEmpty else { return }
        Task { [weak self] in
            let w = await ArtistImages.shared.world(artist: artist, title: title, album: album, year: year)
            guard let self, self.poolKey == key else { return }
            self.pool = w.images
            self.story = w.story
        }
    }

    // rytmen læst på forhånd (kun filer; streams bruger den levende måling)
    private var beatMap: BeatMap?
    private var beatURL: URL?

    private func updateBeatMap(_ player: Player) {
        let url = player.current?.url
        guard url != beatURL else { return }
        beatURL = url
        beatMap = nil
        guard let url else { return }
        Task { [weak self] in
            let m = await BeatAnalyzer.shared.map(for: url)
            guard let self, self.beatURL == url else { return }
            self.beatMap = m
            self.sceneBeat = self.beat
        }
    }

    private func pickScene(_ intensity: Double) -> Scene {
        let pool: [Scene]
        switch intensity {
        case ..<0.33: pool = [.dissolve, .exposure, .duotone, .detail, .detail]
        case ..<0.66: pool = [.exposure, .duotone, .diptych, .mono, .detail, .detail]
        default:      pool = [.mono, .diptych, .glitch, .detail, .detail, .duotone]
        }
        var next = pool.randomElement() ?? .dissolve
        if next == scene { next = pool.randomElement() ?? .dissolve }
        return next
    }

    // MARK: kildebilledet (coveret), dæmpet og varmt

    private func prepareSource(_ art: NSImage?) {
        if base != nil, art === srcNS { return }
        srcNS = art
        guard let p = prepared(art) else { return }
        base = p.base
        soft = p.soft
    }

    /// billedet tilpasset skærmen, dæmpet og varmt (gemmes, så skift er gratis)
    private func prepared(_ art: NSImage?) -> (base: CIImage, soft: CIImage)? {
        if let art, let hit = preparedCache[ObjectIdentifier(art)] { return hit }
        var src: CIImage
        if let art, let cg = art.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            src = CIImage(cgImage: cg)
        } else {
            src = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: 720),
                "inputColor0": CIColor(red: 0.12, green: 0.11, blue: 0.10),
                "inputColor1": CIColor(red: 0.80, green: 0.76, blue: 0.70)])?.outputImage?
                .cropped(to: CGRect(x: 0, y: 0, width: 720, height: 720)) ?? CIImage(color: .gray).cropped(to: rect)
        }
        let e = src.extent
        let scale = max(size.width / e.width, size.height / e.height) * 1.12
        src = src.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ne = src.extent
        src = src.transformed(by: CGAffineTransform(translationX: (size.width - ne.width) / 2, y: (size.height - ne.height) / 2))
        // sort-hvid, lidt koldt, sorte knust ned: dystopisk og grafisk
        src = src.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.0, "inputContrast": 1.3,
                                                                 "inputBrightness": -0.04])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.96, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.98, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1.0, w: 0),
                "inputBiasVector": CIVector(x: -0.02, y: -0.015, z: 0, w: 0)])
        let out = (base: src.clampedToExtent(), soft: src.clampedToExtent().applyingGaussianBlur(sigma: 16))
        if let art {
            if preparedCache.count > 24 { preparedCache.removeAll() }
            preparedCache[ObjectIdentifier(art)] = out
        }
        return out
    }

    /// langsom push-in og drift (som et kamera), ingen bøjning af billedet
    private func drift(_ b: CIImage, _ s: CIImage) -> CIImage {
        let dx = CGFloat(sin(t * 0.11)) * 40, dy = CGFloat(cos(t * 0.09)) * 22
        let z = 1.02 + CGFloat((t - sceneStart).truncatingRemainder(dividingBy: 40)) * 0.0025
        let tr = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .scaledBy(x: z, y: z).translatedBy(x: -size.width / 2 + dx, y: -size.height / 2 + dy)
        return mix(b.transformed(by: tr), s.transformed(by: tr), 0.25).cropped(to: rect)
    }

    // MARK: scener (greb fra videoredigering)

    /// dobbelteksponering: to billeder af kunstneren lagt i hinanden (screen), det andet driver modsat
    private func exposure(_ img: CIImage, _ other: CIImage) -> CIImage {
        let z: CGFloat = 1.08
        let tr = CGAffineTransform(translationX: size.width / 2, y: size.height / 2).scaledBy(x: z, y: z)
            .translatedBy(x: -size.width / 2 - CGFloat(sin(t * 0.1)) * 50, y: -size.height / 2)
        let o = other.transformed(by: tr)
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.0, "inputBrightness": -0.08])
        let a = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.15])
        return mix(a, o.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: a]), 0.6).cropped(to: rect)
    }

    /// sort-hvid med høj kontrast; slaget giver et kort lysglimt (strobe)
    private func mono(_ img: CIImage, hit: Double) -> CIImage {
        img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.0, "inputContrast": 1.55])
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": -0.25 + 0.9 * hit * hit])
            .cropped(to: rect)
    }

    /// duotone i umbra og creme; fokus-træk: skarpt på slaget, blødt imellem
    private func duotone(_ img: CIImage, hit: Double, dark: Bool) -> CIImage {
        let blur = 9 * (1 - hit)
        let b = blur > 0.5 ? img.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: rect) : img
        // monotone: dyb sort-blå til kold grå-hvid
        let lo = dark ? CIColor(red: 0.01, green: 0.015, blue: 0.02) : CIColor(red: 0.05, green: 0.06, blue: 0.08)
        return b.applyingFilter("CIFalseColor", parameters: [
            "inputColor0": lo, "inputColor1": CIColor(red: 0.84, green: 0.87, blue: 0.9)]).cropped(to: rect)
    }

    /// diptykon: to billeder side om side i et filmisk 2.35:1-udsnit, siderne bytter på taktskift
    private func diptych(_ img: CIImage, _ other: CIImage, swap: Bool) -> CIImage {
        let gap: CGFloat = 6
        let barH = (size.height - size.width / 2.35) / 2
        let half = (size.width - gap) / 2
        func side(_ im: CIImage, _ x: CGFloat) -> CIImage {
            // midten af billedet ind i halvdelen
            im.cropped(to: CGRect(x: size.width / 4, y: barH, width: half, height: size.height - 2 * barH))
                .transformed(by: CGAffineTransform(translationX: x - size.width / 4, y: 0))
        }
        let l = swap ? other : img, r = swap ? img : other
        let black = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02)).cropped(to: rect)
        return side(r, half + gap).composited(over: side(l, 0).composited(over: black))
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.2]).cropped(to: rect)
    }

    /// ude af kontekst: et lille, tilfældigt udsnit forstørret op over hele skærmen; nyt udsnit på hvert slag
    private func detail(_ b: CIImage, seed: Int) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 17 + 3))
        let z = CGFloat(2.6 + Double(r.next(30)) / 10)          // 2,6–5,5 gange
        let cx = CGFloat(r.next(Int(size.width))), cy = CGFloat(r.next(Int(size.height)))
        // skævt snit: let drejet, af og til hårdt
        let ang = (CGFloat(r.next(200)) / 100 - 1) * (r.next(4) == 0 ? 0.35 : 0.12)
        let tr = CGAffineTransform(translationX: size.width / 2, y: size.height / 2).rotated(by: ang).scaledBy(x: z, y: z)
            .translatedBy(x: -cx, y: -cy)
        return b.transformed(by: tr)
            .applyingFilter("CIColorControls", parameters: ["inputContrast": 1.25]).cropped(to: rect)
    }

    /// hårde sorte (af og til hvide) bjælker skåret gennem billedet
    private func graphicBreak(_ img: CIImage, seed: Int) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 7 + 11))
        var out = img
        let vertical = r.next(3) == 0
        for _ in 0..<(1 + r.next(3)) {
            let white = r.next(5) == 0
            let c = white ? CIColor(red: 0.92, green: 0.93, blue: 0.95) : CIColor(red: 0, green: 0, blue: 0)
            let thick = CGFloat([2, 4, 14, 40, 90][r.next(5)])
            let band = vertical
                ? CGRect(x: CGFloat(r.next(Int(size.width))), y: 0, width: thick, height: size.height)
                : CGRect(x: 0, y: CGFloat(r.next(Int(size.height))), width: size.width, height: thick)
            out = CIImage(color: c).cropped(to: band).composited(over: out)
        }
        return out.cropped(to: rect)
    }

    /// let rgb-forskydning på slaget (som et videosignal der glipper)
    private func rgbSplit(_ img: CIImage, hit: Double) -> CIImage {
        let d = CGFloat(10 * hit)
        guard d > 0.5 else { return img }
        let r = img.transformed(by: CGAffineTransform(translationX: d, y: 0))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        let gb = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        return r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: gb]).cropped(to: rect)
    }

    /// linjer der brækker op: vandrette skiver forskydes og falder på plads
    private func breakup(_ img: CIImage, seed: Int, since: Double, bass: Float) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 31 + 7))
        let decay = CGFloat(exp(-since * 5)) * CGFloat(0.5 + bass)
        let heights: [CGFloat] = [3, 6, 10, 18, 34, 60]
        var out = img
        var y: CGFloat = 0
        while y < size.height {
            let h = heights[r.next(heights.count)]
            if r.next(100) < 45 {
                let sh = (CGFloat(r.next(200)) / 100 - 1) * size.width * 0.1 * decay
                let strip = img.cropped(to: CGRect(x: 0, y: y, width: size.width, height: h))
                // skiven går ud over kanten og kommer ind i den anden side
                out = strip.transformed(by: CGAffineTransform(translationX: sh, y: 0)).composited(over: out)
                out = strip.transformed(by: CGAffineTransform(translationX: sh - (sh > 0 ? size.width : -size.width), y: 0))
                    .composited(over: out)
                if h <= 6, abs(sh) > 4 {
                    out = CIImage(color: CIColor(red: 0.95, green: 0.92, blue: 0.86, alpha: 0.7))
                        .cropped(to: CGRect(x: 0, y: y, width: size.width, height: 1)).composited(over: out)
                }
            }
            y += h
        }
        return out.cropped(to: rect)
    }

    /// a + (b - a) * k
    private func mix(_ a: CIImage, _ b: CIImage, _ k: CGFloat) -> CIImage {
        let kk = max(0, min(1, k))
        let faded = b.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: kk)])
        return faded.composited(over: a)
    }
}

/// lille forudsigelig tilfældighed (samme slag -> samme komposition)
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next(_ n: Int) -> Int {
        guard n > 0 else { return 0 }
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(n))
    }
}
