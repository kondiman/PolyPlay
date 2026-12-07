import SwiftUI
import AppKit
import CoreImage
import Metal
import CoreVideo
import IOSurface

// MARK: - visuals: abstrakt, dæmpet kunst ud fra coveret, koblet til musikken
//
// Starter af sig selv, når musikken spiller og ingen har rørt Mac'en:
//   efter 2 min -> overtager playerens vindue, efter 5 min -> hele skærmen.
// Klik på coveret starter dem med det samme. Enhver bevægelse/tast stopper dem.
//
// Alt regnes på grafikkortet med Core Image (ca. 24 billeder i sekundet i 960×540).

@MainActor
final class VisualsController: ObservableObject {
    static let shared = VisualsController()

    enum Mode { case off, window, fullscreen }
    @Published private(set) var mode: Mode = .off

    let engine = VisualsEngine()
    private weak var player: Player?
    private weak var video: VideoController?
    private var timer: Timer?
    private var startedAt = Date()
    private var fsWindow: NSWindow?
    private var inputMonitor: Any?
    private var mouseTravel: CGFloat = 0

    func attach(player: Player, video: VideoController) {
        self.player = player
        self.video = video
        guard timer == nil else { return }
        // kun til at lukke visuals igen når musikken stopper – INGEN auto-start, ingen baggrundshentning
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // lukkes eller minimeres vinduet, stopper visuals og al hentning med det samme
        for n in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, self.mode != .off, (note.object as? NSWindow) !== self.fsWindow else { return }
                    self.stop()
                }
            }
        }
    }

    /// klik på coveret – det ENESTE der starter visuals (og først her hentes billeder fra nettet)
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

    private func tick() {
        // visuals kører kun, så længe musikken spiller; ellers luk. Intet andet i baggrunden.
        if mode != .off, !canRun { stop() }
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
    enum Scene: CaseIterable { case dissolve, exposure, mono, duotone, diptych, glitch, detail, motion, merge, stopmo, vidmerge }

    let size = CGSize(width: 960, height: 540)          // lettere for CPU; skaleres op i vinduet
    static let fps = 24.0
    private var rect: CGRect { CGRect(origin: .zero, size: size) }
    private let ctx: CIContext = {
        if let dev = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: dev, options: [.cacheIntermediates: false, .priorityRequestLow: true])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()
    private var surfaces: [CVPixelBuffer] = []
    private var bufIdx = 0
    private var frameNo = 0
    private var calmNow = false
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
    private var lastTT: Double = 0           // afspilningstid ved forrige billede (til accent-klip)
    private var kickCount = 0                 // stortromme-anslag siden sidste klip
    private var motionFresh = false
    private var preparedCache: [ObjectIdentifier: (base: CIImage, soft: CIImage)] = [:]

    // korte levende stumper fra den officielle video
    private var motion: [MotionLoop] = []
    private var motionLoop = -1
    private var motionTime: Double = 0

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
    private var zoomIn = true
    private var panAngle = 0.0
    private var stopHold = 0.6
    private var targetBeats = 0
    private var dipRun = 3
    private var motionStart = 0.0
    private var dissolveLen = 3.0

    static func pickBeats(_ intensity: Double) -> Int {
        if intensity < 0.4 { return [16, 24, 32].randomElement()! }
        if intensity < 0.65 { return [8, 8, 12].randomElement()! }
        return [2, 2, 4].randomElement()!
    }
    private var diptychSwap = false
    private var dipFrom: CIImage?
    private var dipTo: CIImage?
    private var dipBar = -1
    private var dipStart = 0.0
    private var netTasks: [Task<Void, Never>] = []
    static let motionSpeed = 0.45
    private var scene: Scene = .dissolve
    private var sceneStart: Double = 0
    private var sceneBeat = 0

    func add(_ layer: CALayer) { layers.add(layer) }

    /// alt fra forrige gang nulstilles. (Uret t starter forfra ved hver start; gamle tidsstempler
    /// som sceneStart lå så langt "ude i fremtiden", at billedet stod stille – derfor frøs det
    /// fra anden afspilning.) Kaldes ved start og ved hvert nyt nummer.
    private func resetState() {
        t = 0
        prev = nil
        base = nil; soft = nil; srcNS = nil
        preparedCache.removeAll()
        dissolveFrom = nil; dissolveStart = 0
        scene = .dissolve; sceneStart = 0; sceneBeat = 0
        beat = 0; lastBeatT = -10; intervals = []; onsetsRecent = []
        lastTT = 0; kickCount = 0; flash = 0; targetBeats = 0
        motionLoop = -1; motionTime = 0
        dipBar = -1; dipFrom = nil; dipTo = nil; dipStart = 0
        poolIdx = -1
    }

    func start(player: Player) {
        self.player = player
        guard timer == nil else { return }
        resetState()
        let tm = Timer(timeInterval: 1.0 / Self.fps, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        prev = nil
        // al hentning og analyse stopper, når visuals lukkes – intet kører i baggrunden
        for task in netTasks { task.cancel() }
        netTasks = []
        poolKey = ""
        beatURL = nil
    }

    // MARK: et billede

    private func step() {
        guard let player, !layers.allObjects.isEmpty else { return }
        t += 1.0 / Self.fps
        loadPool(player)
        let chosen = (poolIdx >= 0 && poolIdx < pool.count) ? pool[poolIdx].image : player.artwork
        let nextIdx = pool.isEmpty ? -1 : (poolIdx + 1 >= pool.count ? -1 : poolIdx + 1)
        let other = nextIdx >= 0 ? pool[nextIdx].image : player.artwork

        // motion-scene: spil en kort levende stump fra den officielle video (bevægelse)
        if scene == .motion, motionLoop >= 0, motionLoop < motion.count {
            // klippet spilles ÉN gang i slowmotion (~45 %) med bløde toninger mellem billederne;
            // sidste billede bliver stående til næste skift
            let loop = motion[motionLoop]
            motionTime += Self.motionSpeed / Self.fps
            let n = max(1, loop.frames.count)
            let pos = min(motionTime * loop.fps, Double(n - 1))
            let fi = Int(pos), fj = min(fi + 1, n - 1)
            prepareSource(loop.frames[fi])
            if fj != fi, let b = base, let nb = prepared(loop.frames[fj]) {
                base = mix(b, nb.base, CGFloat(pos - Double(fi)))
            }
        } else if scene == .stopmo, motionLoop >= 0, motionLoop < motion.count {
            // stop motion i slow: 4 billeder tæt på hinanden fra klippet, hvert holdt stille
            // i ca. et halvt sekund – hårde skift, ingen toning
            let loop = motion[motionLoop]
            let n = loop.frames.count
            let picks = [0, n / 4, n / 2, (3 * n) / 4].map { min(n - 1, $0) }
            let k = min(picks.count - 1, Int((t - sceneStart) / stopHold))
            prepareSource(loop.frames[picks[k]])
        } else {
            prepareSource(chosen)
        }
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
            // nyt nummer eller spol tilbage: forrige afspilningstid gælder ikke længere
            if tt < lastTT - 0.5 || tt > lastTT + 5 { lastTT = tt }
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

        // --- hvornår skiftes billede/scene?
        // Med rytme: skift PRÆCIST på et stort stortromme-udslag (accent), så det føles timet
        // til musikvideoen. Hvor tit afhænger af nummeret: rock skifter oftere, ambient sjældent.
        let bpm = beatMap?.bpm ?? 120
        let barSec = 4 * 60 / max(60, bpm)
        let hardCut = intensity > 0.55                                          // rock: hårdt klip, ingen dissolve

        var doCut = false
        let sinceScene = t - sceneStart                 // altid motorens eget ur (sekunder)
        // energisk sektion (fast, kraftig stortromme)? Kun DA klippes der på anslagene.
        let driving = intensity > 0.5
        calmNow = intensity < 0.4
        if let map = beatMap, player.current?.url == beatURL {
            let tt = player.meter.position
            // nyt nummer eller spol tilbage: forrige afspilningstid gælder ikke længere
            if tt < lastTT - 0.5 || tt > lastTT + 5 { lastTT = tt }
            // aldrig før 4 takter; derefter klip PÅ et stortromme-anslag
            // videoklip: når det er spillet én gang, skiftes der på næste slag
            if (scene == .motion || scene == .stopmo), motionLoop >= 0, motionLoop < motion.count {
                let loop = motion[motionLoop]
                let clipLen = scene == .stopmo ? 4 * stopHold
                    : (Double(loop.frames.count) / loop.fps - motionStart) / Self.motionSpeed
                if sinceScene >= clipLen {
                    var onBeatNow = false
                    for b in map.beats where b > lastTT && b <= tt { onBeatNow = true; break }
                    if onBeatNow || sinceScene > clipLen + barSec { doCut = true }
                }
            } else if scene == .diptych, !motion.isEmpty {
                // rammerne står ikke for længe: 4 takter, skift på 1'eren
                if beat - sceneBeat >= 12 { doCut = true }          // 12 billeder i rammerne, så videre
                else if sinceScene > 20 { doCut = true }
            } else {
                // klippestil som i "Leaving": lange billeder (4-8 takter) i rolige partier,
                // 2-3 takter når det bygger op, og hurtige klip hvert 2.-4. slag på toppen.
                // Altid på slaget – og på 1'eren, når billedet har stået en hel takt eller mere.
                if targetBeats == 0 { targetBeats = Self.pickBeats(intensity) }
                let beatSec = 60 / max(60, bpm)
                if beat - sceneBeat >= targetBeats, onBeat, targetBeats < 4 || map.isDownbeat(beat) {
                    doCut = true
                } else if sinceScene > Double(targetBeats) * beatSec + 4 {
                    doCut = true
                }
            }
            lastTT = tt
        } else {
            // streams / numre uden læst rytme: blødt, tidsstyret skift
            if (scene == .motion || scene == .stopmo), motionLoop >= 0, motionLoop < motion.count {
                let loop = motion[motionLoop]
                let len = scene == .stopmo ? 4 * stopHold : (Double(loop.frames.count) / loop.fps - motionStart) / Self.motionSpeed
                if sinceScene >= len { doCut = true }
            } else if sinceScene > (rate < 0.4 ? 28 : 18) { doCut = true }
        }

        // hårdt klip kun i energiske sektioner; ellers altid blød crossfade
        // aldrig hårde klip til/fra video – der tones altid blødt
        let videoish: Set<Scene> = [.motion, .stopmo, .diptych, .vidmerge]
        let hardCutNow = false && hardCut && driving && !videoish.contains(scene)   // altid toning – kort på toppen, lang i ro
        let preBlended = toChange != nil && !hardCutNow && (scene == .dissolve || scene == .exposure)
        if doCut {
            let wasDip = scene == .diptych && !motion.isEmpty && motionLoop >= 0
            let dipFrames = beat - sceneBeat
            scene = pickScene(intensity)
            if wasDip { scene = .motion }                    // videre til fuld skærm i samme klip
            if scene == .diptych, !motion.isEmpty {
                motionLoop = (motionLoop + 1) % motion.count
                dipRun = Bool.random() ? 3 : 4
            }
            if wasDip, scene == .motion {
                // fortsæt klippet i fuld skærm fra det billede, rammerne nåede til
                let loop = motion[motionLoop % motion.count]
                motionTime = Double(max(0, dipFrames)) / loop.fps
                motionStart = motionTime
            } else if (scene == .motion || scene == .stopmo), !motion.isEmpty {
                motionLoop = (motionLoop + 1) % motion.count    // næste levende stump
                motionTime = 0
                motionStart = 0
                // hvert stop motion-billede holdes et slag (0,45-0,9 s)
                stopHold = min(0.9, max(0.45, 60 / max(60, beatMap?.bpm ?? 100)))
            }
            sceneStart = t
            sceneBeat = beat
            // næste billedes længde vælges nu, så overgangen kan passe til den:
            // korte billeder får korte toninger, lange billeder lange
            targetBeats = Self.pickBeats(intensity)
            dissolveLen = min(8, max(0.3, Double(targetBeats) * 60 / max(60, beatMap?.bpm ?? 100) * 0.35))
            // blødt fokus-glimt kun en sjælden gang (ca. hvert 6. skift)
            flash = Int.random(in: 0..<6) == 0 ? 0.6 : 0
            zoomIn = Bool.random()
            panAngle = Double.random(in: 0..<(2 * .pi))
            diptychSwap = Bool.random()
            stopHold = min(0.9, max(0.45, 60 / max(60, beatMap?.bpm ?? 100)))
            dipBar = -1; dipFrom = nil; dipTo = nil
            if !pool.isEmpty {
                // hårdt klip = intet dissolve (billedet springer på slaget); ellers blød crossfade
                dissolveFrom = ((hardCutNow && !videoish.contains(scene)) || preBlended) ? nil : prev
                dissolveStart = t
                // videobilleder vises i rækkefølge, så ikoniske klip (robotterne, bilen) læses som videoen
                // coveret kun en sjælden gang (ca. hvert 8. skift, aldrig to gange i træk)
                if poolIdx >= 0, pool.count > 2, Int.random(in: 0..<8) == 0 { poolIdx = -1 }
                else { poolIdx = pool.isEmpty ? -1 : (poolIdx + 1) % pool.count }
                label = poolIdx >= 0 ? pool[poolIdx].label : ""
            }
        }
        flash = max(0, flash - 1.0 / Self.fps / 0.6)

        // --- billedet
        let hit = exp(-sinceBeat * 4)                       // 1 på slaget, falder hurtigt
        var img = drift(base, soft)
        switch scene {
        case .dissolve: break
        case .exposure: img = exposure(img, otherImg)
        case .mono: img = mono(img, hit: hit)
        case .duotone: img = duotone(img, hit: hit, dark: dark)
        case .diptych:
            // fast placering hele scenen; den ene halvdel får et nyt billede fra videoen
            // hver 4. takt (blødt tonet), ellers står det andet billede stille
            if let pair = diptychPair(beat: beat) {
                img = diptych(pair.0, pair.1, swap: diptychSwap)
            } else {
                img = diptych(img, otherImg, swap: diptychSwap)
            }
        case .vidmerge:
            // to stills fra videoen, der stille glider over i hinanden i fuld skærm
            let vids = pool.filter { $0.label == "video" }
            if vids.count >= 2 {
                let n = vids.count, i = ((sceneBeat % n) + n) % n
                if let a = prepared(vids[i].image), let b = prepared(vids[(i + 1) % n].image) {
                    img = merge(drift(a.base, a.soft), b.base)
                }
            }
        case .merge: img = merge(img, otherImg)              // to billeder glider langsomt ind over hinanden
        case .glitch: img = rgbSplit(breakup(img, seed: beat, since: sinceBeat, bass: bass), hit: hit)
        case .detail: img = detail(base, seed: beat / 4)       // nyt udsnit pr. takt
        case .motion, .stopmo: break                           // videobillederne ligger allerede i base
        }

        // (ingen puls på slaget – bevægelsen holdes flydende og kontinuerlig)

        // kendt sceneskift lige om lidt: bland over til næste billede, så dissolven lander på 1'eren
        if let tc = toChange, scene == .dissolve || scene == .exposure, !pool.isEmpty {
            let d = min(3.5, max(1.2, 8 * 60 / max(60, beatMap?.bpm ?? 120)))
            if tc < d {
                let k = 1 - tc / d
                img = mix(img, drift(otherImg, otherImg), CGFloat(k * k * (3 - 2 * k)))
            }
        }

        // grafiske brud kun sjældent, i hård musik – ét enkelt klip pr. 4 takter på 1'eren
        if onBeat, pos == 0, intensity > 0.6, (beat / 4) % 4 == 0 {
            img = graphicBreak(img, seed: beat)
        }

        // skift af billede: lang, blød crossfade (det bærende greb)
        if let from = dissolveFrom {
            let k = (t - dissolveStart) / dissolveLen             // tonings-længde følger billedets længde
            if k >= 1 { dissolveFrom = nil }
            else { img = mix(from, img, CGFloat(k * k * (3 - 2 * k))) }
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

        // blødt lysslør ved sceneskift (ingen hårdt flash – en varm, drømmende overgang)
        if flash > 0.01 {
            let k = CGFloat(pow(flash, 2))
            let bl = img.clampedToExtent().applyingGaussianBlur(sigma: Double(6 + 22 * k)).cropped(to: rect)
            let warm = bl.applyingFilter("CIColorControls", parameters: ["inputBrightness": 0.1 * Double(k)])
            img = mix(img, warm, k * 0.7)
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

        // jævnt, blødt lysslør (bloom) – konstant, ingen puls på bassen
        img = img.applyingFilter("CIBloom", parameters: ["inputRadius": 12, "inputIntensity": 0.6]).cropped(to: rect)
        img = img.applyingFilter("CIVignette", parameters: ["inputIntensity": 0.9, "inputRadius": 1.6]).cropped(to: rect)

        // ingen tegning, når ingen kan se det; i rolige partier kun 2 af 3 billeder (≈16 pr. sek.)
        frameNo &+= 1
        let vis = layers.allObjects.contains { l in
            guard let w = (l.delegate as? NSView)?.window ?? l.superlayer.flatMap({ ($0.delegate as? NSView)?.window }) else { return true }
            return w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
        }
        if !vis { return }
        if calmNow, frameNo % 3 == 2 { return }

        // tegnes direkte i en IOSurface på grafikkortet og vises uden at gå forbi CPU'en
        bufIdx = (bufIdx + 1) % 3
        if surfaces.count < 3 {
            var pb: CVPixelBuffer?
            let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                                        kCVPixelBufferMetalCompatibilityKey as String: true]
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            guard let pb else { return }
            surfaces.append(pb)
            bufIdx = surfaces.count - 1
        }
        let pb = surfaces[bufIdx]
        ctx.render(img, to: pb, bounds: rect, colorSpace: CGColorSpaceCreateDeviceRGB())
        prev = CIImage(cvPixelBuffer: pb)
        guard let surf = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in layers.allObjects { l.contents = surf }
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
        for task in netTasks { task.cancel() }      // forrige nummers hentning stoppes
        netTasks = []
        // nyt nummer: alt nulstilles som ved første afspilning (billed-cache, ur, scener, rytme)
        resetState()
        pool = []
        poolIdx = -1
        label = ""
        story = []
        storyIdx = -1
        storyLine = ""
        motion = []
        motionLoop = -1
        guard !artist.isEmpty else { return }
        // hvert nummer får sin egen rækkefølge og sit eget udvalg af album-/kunstnerbilleder
        let seed = UInt64(truncatingIfNeeded: key.hashValue)
        netTasks.append(Task { [weak self] in
            var rng = SeededRandom(seed: seed)
            let w = await ArtistImages.shared.world(artist: artist, title: title, album: album, year: year)
            guard let self, self.poolKey == key else { return }
            var own = w.images.filter { $0.label == "track" }
            var rest = w.images.filter { $0.label != "track" }
            own.shuffle(using: &rng)
            rest.shuffle(using: &rng)
            // kun en del af de fælles billeder pr. nummer, så albummet ikke gentager sig
            let keep = max(6, rest.count * 3 / 5)
            self.pool = own + rest.prefix(keep) + self.pool     // behold bandbilleder der allerede er kommet
            self.story = w.story
        })
        // kunstnerens univers flettes ind kilde for kilde, så snart hver er klar
        netTasks.append(Task { [weak self] in
            for await batch in ArtistImages.shared.universe(artist: artist, year: year) {
                guard let self, self.poolKey == key else { return }
                var b = batch
                b.shuffle()
                // spred de nye billeder ind mellem dem der allerede er der
                var merged: [ArtistImage] = []
                var old = self.pool[...]
                for img in b {
                    if let o = old.popFirst() { merged.append(o) }
                    merged.append(img)
                }
                merged.append(contentsOf: old)
                self.pool = merged
            }
        })
        // videoen hentes for sig og flettes ind, når den er klar
        if !title.isEmpty {
            netTasks.append(Task { [weak self] in
                let v = await ArtistImages.shared.video(artist: artist, title: title)
                guard let self, self.poolKey == key, !(v.stills.isEmpty && v.motion.isEmpty) else { return }
                var merged: [ArtistImage] = []
                var rest = self.pool[...]
                for (i, img) in v.stills.enumerated() {
                    merged.append(img)
                    if i % 2 == 1, let r = rest.popFirst() { merged.append(r) }
                }
                merged.append(contentsOf: rest)
                self.pool = merged
                self.poolIdx = -1
                self.motion = v.motion
                self.motionFresh = true
            })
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
        lastTT = 0
        guard let url else { return }
        Task { [weak self] in
            let m = await BeatAnalyzer.shared.map(for: url)
            guard let self, self.beatURL == url else { return }
            self.beatMap = m
            self.sceneBeat = self.beat
        }
    }

    private func pickScene(_ intensity: Double) -> Scene {
        // flydende som en musikvideo: mest bløde crossfades og langsomme toninger.
        // en levende stump fra den officielle video (.motion) vægtes ind, når der er nogen.
        var pool: [Scene]
        switch intensity {
        case ..<0.4: pool = [.dissolve, .dissolve, .exposure, .duotone, .merge, .merge, .diptych, .diptych]
        case ..<0.7: pool = [.dissolve, .exposure, .duotone, .diptych, .detail, .merge]
        default:     pool = [.dissolve, .exposure, .diptych, .detail, .duotone, .merge]
        }
        if !motion.isEmpty { pool += [.motion, .motion, .motion] }      // fuldskærm: glidende slowmotion
        if self.pool.filter({ $0.label == "video" }).count >= 2 { pool += [.vidmerge, .vidmerge] }      // videostills der glider stille over i hinanden
        if motionFresh, !motion.isEmpty { motionFresh = false; return .motion }   // vis bevægelsen hurtigt, når den kommer
        var next = pool.randomElement() ?? .dissolve
        if next == scene { next = pool.randomElement() ?? .dissolve }
        return next
    }

    // MARK: kildebilledet (coveret), dæmpet og varmt

    private func prepareSource(_ art: NSImage?, cache: Bool = true) {
        if cache, base != nil, art === srcNS { return }
        srcNS = cache ? art : nil
        guard let p = prepared(art, cache: cache) else { return }
        base = p.base
        soft = p.soft
    }

    /// billedet tilpasset skærmen, dæmpet og varmt (gemmes, så skift er gratis)
    private func prepared(_ art: NSImage?, cache: Bool = true) -> (base: CIImage, soft: CIImage)? {
        if cache, let art, let hit = preparedCache[ObjectIdentifier(art)] { return hit }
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
        // varm filmtone med farverne bevaret: let varm vask, bløde sorte
        src = src.applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.14, "inputContrast": 1.04,
                                                                 "inputBrightness": 0.02])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.98, y: 0.02, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.01, y: 0.96, z: 0.02, w: 0),
                "inputBVector": CIVector(x: 0, y: 0.03, z: 0.92, w: 0),
                "inputBiasVector": CIVector(x: 0.03, y: 0.025, z: 0.01, w: 0)])
            // løft sorte en anelse (falmet, ikke dyb kontrast)
            .applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0.06), "inputPoint1": CIVector(x: 0.25, y: 0.30),
                "inputPoint2": CIVector(x: 0.5, y: 0.52), "inputPoint3": CIVector(x: 0.75, y: 0.74),
                "inputPoint4": CIVector(x: 1, y: 0.95)])
        let out = (base: src.clampedToExtent(), soft: src.clampedToExtent().applyingGaussianBlur(sigma: 20))
        if cache, let art {
            if preparedCache.count > 40 { preparedCache.removeAll() }
            preparedCache[ObjectIdentifier(art)] = out
        }
        return out
    }

    /// meget langsom, kontinuerlig push-in og drift – flydende, aldrig pulserende
    private func drift(_ b: CIImage, _ s: CIImage) -> CIImage {
        // meget langsom panorering i en tilfældig retning pr. billede (ca. 70 px over 30 s)
        let pp = CGFloat(min(1, max(0, (t - sceneStart) / 30)))
        let dx = CGFloat(cos(panAngle)) * 70 * (pp - 0.5), dy = CGFloat(sin(panAngle)) * 40 * (pp - 0.5)
        // en meget lille, langsom zoom ind eller ud (4 % over 30 s) – billedet fylder altid hele skærmen
        let p = CGFloat(min(1, max(0, (t - sceneStart) / 30)))
        let z = max(1.03, zoomIn ? 1.04 + 0.04 * p : 1.08 - 0.04 * p)
        let tr = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .scaledBy(x: z, y: z).translatedBy(x: -size.width / 2 + dx, y: -size.height / 2 + dy)
        return mix(b.transformed(by: tr), s.transformed(by: tr), 0.3).cropped(to: rect)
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
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": -0.1])
            .cropped(to: rect)
    }

    /// duotone i umbra og creme; fokus-træk: skarpt på slaget, blødt imellem
    private func duotone(_ img: CIImage, hit: Double, dark: Bool) -> CIImage {
        let blur = 0.0                     // intet fokus-træk på slaget (gav pulserende glimt)
        let b = blur > 0.5 ? img.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: rect) : img
        // monotone: dyb sort-blå til kold grå-hvid
        let lo = dark ? CIColor(red: 0.01, green: 0.015, blue: 0.02) : CIColor(red: 0.05, green: 0.06, blue: 0.08)
        return b.applyingFilter("CIFalseColor", parameters: [
            "inputColor0": lo, "inputColor1": CIColor(red: 0.84, green: 0.87, blue: 0.9)]).cropped(to: rect)
    }

    /// diptykon: to billeder side om side i et filmisk 2.35:1-udsnit, siderne bytter på taktskift
    /// to billeder i ét: det andet toner langsomt frem og væk igen oven i det første (ingen opdeling)
    private func merge(_ img: CIImage, _ other: CIImage) -> CIImage {
        let ph = (t - sceneStart) * 0.16
        let k = CGFloat(0.55 * (0.5 - 0.5 * cos(ph)))
        let o = other.transformed(by: CGAffineTransform(translationX: -CGFloat(cos(panAngle)) * 30 * CGFloat(min(1, (t - sceneStart) / 30)), y: 0))
        return mix(img, o.cropped(to: rect), k).cropped(to: rect)
    }

    /// to rammer fra SAMME klip: den ene står stille, mens den anden går 2 billeder frem
    /// (ét pr. slag), så tager den anden over med 2 billeder osv. – stop motion i takt
    private func diptychPair(beat: Int) -> (CIImage, CIImage)? {
        guard !motion.isEmpty, motionLoop >= 0 else { return nil }
        let loop = motion[motionLoop % motion.count]
        let n = loop.frames.count
        guard n >= 4 else { return nil }
        // ét samlet forløb gennem klippet, ét billede pr. slag: den ene ramme går 3-4 billeder frem,
        // så tager den anden over præcis hvor den første slap – ingen gentagelser
        let k = max(0, beat - sceneBeat)
        let L = dipRun
        let block = k / L
        func frame(_ side: Int) -> Int {
            if block % 2 == side { return min(n - 1, k) }          // aktiv ramme: billedet lige nu
            let lastEnd = block * L - 1                              // hvor den slap sidst
            return min(n - 1, max(0, lastEnd))
        }
        guard let a = prepared(loop.frames[frame(0)])?.base,
              let b = prepared(loop.frames[frame(1)])?.base else { return nil }
        return (a, b)
    }

    /// den skiftende halvdel: nye stills fra den officielle video på takten, ellers det andet billede
    private func diptychRight(_ other: CIImage, beat: Int) -> CIImage {
        // stop motion i den lille ramme: 4 billeder tæt på hinanden fra et klip, hvert holdt et slag,
        // derefter næste klip
        if !motion.isEmpty {
            let k = max(0, Int((t - sceneStart) / stopHold))
            let loop = motion[(max(0, motionLoop) + k / 4) % motion.count]
            let n = loop.frames.count
            let picks = [0, n / 4, n / 2, (3 * n) / 4].map { min(n - 1, $0) }
            return prepared(loop.frames[picks[k % 4]])?.base ?? other
        }
        let vids = pool.filter { $0.label == "video" }
        guard !vids.isEmpty else { return other }
        let bar = (beat - sceneBeat) / 16                       // hver 4. takt
        if bar != dipBar {
            dipBar = bar
            dipFrom = dipTo
            let n = vids.count
            let pick = vids[(((bar + abs(sceneBeat)) % n) + n) % n].image
            dipTo = prepared(pick)?.base
            dipStart = t
        }
        guard let to = dipTo else { return other }
        guard let from = dipFrom else { return to }
        let k = min(1, (t - dipStart) / 1.5)
        return k >= 1 ? to : mix(from, to, CGFloat(k))
    }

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
        let z = CGFloat(1.5 + Double(r.next(12)) / 10)          // 1,5–2,6 gange – man kan stadig se hvad det er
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
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 29)
    }
    mutating func next(_ n: Int) -> Int {
        guard n > 0 else { return 0 }
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(n))
    }
}
