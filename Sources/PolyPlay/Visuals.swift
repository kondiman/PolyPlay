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
    enum Scene: CaseIterable { case dissolve, exposure, mono, duotone, diptych, glitch, detail, motion, collage,
                                     void, threshold, type, halftone }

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
    private var lastTT: Double = 0           // afspilningstid ved forrige billede (til accent-klip)
    private var kickCount = 0                 // stortromme-anslag siden sidste klip
    private var motionFresh = false
    private var targetBars: Double = 0
    private var motionFX = 0
    private var collageLoop = 0
    private var recentScenes: [Scene] = []
    private var typeLines: [String] = []
    static let motionSpeed = 0.45
    private var collageVideo = false
    private var cutsSinceVideo = 0
    private var recent: [Int] = []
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

        // motion-scene: spil en kort levende stump fra den officielle video (bevægelse)
        if scene == .motion, motionLoop >= 0, motionLoop < motion.count {
            // slowmotion: klippet køres ved ~45 % hastighed, og der tones blødt mellem
            // billederne – genkendeligt som videoen, men drømmende og abstrakt
            let loop = motion[motionLoop]
            motionTime += Self.motionSpeed / 30.0
            let n = max(1, loop.frames.count)
            let pos = min(motionTime * loop.fps, Double(n - 1))
            let fi = Int(pos), fj = min(fi + 1, n - 1)
            prepareSource(loop.frames[fi], cache: false)
            if fj != fi, let b = base, let nb = prepared(loop.frames[fj], cache: false) {
                base = mix(b, nb.base, CGFloat(pos - Double(fi)))
            }
        } else {
            prepareSource(chosen)
        }
        guard let base, let soft else { return }
        let otherImg = prepared(other)?.base ?? base
        // collage: en levende videostump (eller et andet foto) vist gennem grafiske former
        var clipImg: CIImage? = nil
        if scene == .collage {
            if collageVideo, !motion.isEmpty {
                let loop = motion[collageLoop % motion.count]
                motionTime += 1.0 / 30.0
                let fi = Int(motionTime * loop.fps) % max(1, loop.frames.count)
                clipImg = prepared(loop.frames[fi], cache: false)?.base
            } else {
                clipImg = otherImg
            }
        }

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
        if let map = beatMap, player.current?.url == beatURL {
            let tt = player.meter.position
            // klip ALTID på en 1'er i takten. Længden varierer fra klip til klip
            // (4, 8 eller 16 takter), kortere i energiske partier, længere i rolige.
            if targetBars == 0 {
                let choices: [Double] = driving ? [4, 4, 4, 8] : [4, 8, 8]
                targetBars = choices.randomElement() ?? 8
                // aldrig længere end ~10-20 s på samme billede, uanset tempo
                let maxSec = driving ? 10.0 : 20.0
                while targetBars > 2, targetBars * barSec > maxSec { targetBars /= 2 }
            }
            // videostumper spilles kun én gang (ikke i loop): skift på næste 1'er derefter
            let videoOn = scene == .motion || (scene == .collage && collageVideo)
            let clipLen = motion.isEmpty ? 0 : Double(motion[max(0, motionLoop) % motion.count].frames.count)
                / motion[max(0, motionLoop) % motion.count].fps / Self.motionSpeed
            let reached = videoOn ? sinceScene >= max(clipLen, 2 * barSec) - 0.25 * barSec
                                  : sinceScene >= targetBars * barSec - 0.25 * barSec
            if reached {
                var onOne = false
                for (i, b) in map.beats.enumerated() where b > lastTT && b <= tt && map.isDownbeat(i) {
                    onOne = true; break
                }
                if onOne || sinceScene > targetBars * barSec + 2.5 { doCut = true; targetBars = 0 }
            }
            lastTT = tt
        } else {
            // streams / numre uden læst rytme: blødt, tidsstyret skift
            if sinceScene > (rate < 0.4 ? 16 : 10) { doCut = true }
        }

        // hårdt klip kun i energiske sektioner; ellers altid blød crossfade
        let hardCutNow = hardCut && driving
        let preBlended = toChange != nil && !hardCutNow && (scene == .dissolve || scene == .exposure)
        if doCut {
            scene = pickScene(intensity)
            if scene == .motion, !motion.isEmpty {
                // tilfældig stump, aldrig den samme to gange i træk
                var n = Int.random(in: 0..<motion.count)
                if motion.count > 1, n == motionLoop { n = (n + 1 + Int.random(in: 0..<(motion.count - 1))) % motion.count }
                motionLoop = n
                motionFX = Int.random(in: 0..<4)
                motionTime = 0
            }
            if scene == .collage {
                collageVideo = !motion.isEmpty && cutsSinceVideo >= 4 && Bool.random()
                var n = motion.isEmpty ? 0 : Int.random(in: 0..<motion.count)
                if motion.count > 1, n == motionLoop { n = (n + 1) % motion.count }   // ikke samme stump som lige før
                collageLoop = n
                motionLoop = n
                motionTime = 0
            }
            cutsSinceVideo = (scene == .motion || (scene == .collage && collageVideo)) ? 0 : cutsSinceVideo + 1
            sceneStart = t
            sceneBeat = beat
            flash = hardCutNow ? 0.3 : 0.6
            if !pool.isEmpty {
                // hårdt klip = intet dissolve (billedet springer på slaget); ellers blød crossfade
                dissolveFrom = (hardCutNow || preBlended) ? nil : prev
                dissolveStart = t
                // videobilleder vises i rækkefølge, så ikoniske klip (robotterne, bilen) læses som videoen
                // tilfældigt billede (eller coveret), men ikke et af de seneste
                let avoid = min(recent.count, max(0, pool.count - 2))
                var pick = -1
                for _ in 0..<12 {
                    pick = Int.random(in: 0..<5) == 0 ? -1 : Int.random(in: 0..<pool.count)   // coveret ~1 ud af 5
                    if !recent.suffix(avoid).contains(pick) { break }
                }
                poolIdx = pick
                recent.append(pick)
                if recent.count > 12 { recent.removeFirst() }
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
        case .void:      img = void(img, seed: sceneBeat, hit: hit)
        case .threshold:  img = threshold(img, seed: sceneBeat, since: sinceBeat, bass: bass)
        case .type:       img = typeCard(img, seed: sceneBeat, beat: beat)
        case .halftone:   img = halftone(img, seed: sceneBeat)
        case .collage:
            if let c = clipImg { img = collage(img, drift(c, c), seed: beat / 2, hit: hit) }
        case .motion:                                          // den levende stump kører i base – med en behandling ovenpå
            switch motionFX {
            case 1: img = mono(img, hit: hit)
            case 2: img = duotone(img, hit: hit, dark: dark)
            case 3: img = rgbSplit(img, hit: hit)
            default: img = exposure(img, otherImg)
            }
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
        // grafiske brud på 1'eren: hver 4. takt i hård musik, hver 8. i mellemtempo
        if onBeat, pos == 0, intensity > 0.45, (beat / 4) % (intensity > 0.65 ? 4 : 8) == 0 {
            img = graphicBreak(img, seed: beat)
        }

        // skift af billede: lang, blød crossfade (det bærende greb)
        if let from = dissolveFrom {
            let k = (t - dissolveStart) / (driving ? 3.0 : 8.0)   // lange bløde overgange i rolige partier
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
        img = img.applyingFilter("CIBloom", parameters: ["inputRadius": 18, "inputIntensity": 0.6]).cropped(to: rect)
        img = img.applyingFilter("CIVignette", parameters: ["inputIntensity": 0.9, "inputRadius": 1.6]).cropped(to: rect)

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
        motion = []
        motionLoop = -1
        typeLines = [artist, title, album].filter { !$0.isEmpty }
        recent = []
        targetBars = 0
        guard !artist.isEmpty else { return }
        // hvert nummer får sin egen rækkefølge og sit eget udvalg af album-/kunstnerbilleder
        let seed = UInt64(truncatingIfNeeded: key.hashValue)
        Task { [weak self] in
            var rng = SeededRandom(seed: seed)
            let w = await ArtistImages.shared.world(artist: artist, title: title, album: album, year: year)
            guard let self, self.poolKey == key else { return }
            var own = w.images.filter { $0.label == "track" }
            var rest = w.images.filter { $0.label != "track" }
            own.shuffle(using: &rng)
            rest.shuffle(using: &rng)
            // kun en del af de fælles billeder pr. nummer, så albummet ikke gentager sig
            let keep = max(6, rest.count * 3 / 5)
            self.pool += own + rest.prefix(keep)
            self.story = w.story
        }
        // kunstnerens univers (koncertfotos, pressefoto, udgivelser) hentes parallelt
        // og flettes ind så snart det er klar – så der hurtigt er noget at skifte til
        Task { [weak self] in
            var u = await ArtistImages.shared.images(for: artist, title: title, year: year)
            guard let self, self.poolKey == key else { return }
            u.shuffle()
            self.pool += u.prefix(max(8, u.count * 3 / 4))
        }
        // videoen hentes for sig og flettes ind, når den er klar
        if !title.isEmpty {
            Task { [weak self] in
                let v = await ArtistImages.shared.video(artist: artist, title: title)
                guard let self, self.poolKey == key, !(v.stills.isEmpty && v.motion.isEmpty) else { return }
                // kun få stills fra videoen – covers og bandbilleder er stadig hovedsagen
                let few = v.stills.shuffled().prefix(max(2, self.pool.count / 5))
                self.pool.append(contentsOf: few)
                self.motion = v.motion
            }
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
        // flydende som en musikvideo: mest bløde crossfades og langsomme toninger.
        // en levende stump fra den officielle video (.motion) vægtes ind, når der er nogen.
        var pool: [Scene]
        switch intensity {
        // flere effekter tilbage (som i første udgave) – alle låst til takten
        case ..<0.4: pool = [.dissolve, .exposure, .duotone, .mono, .detail, .void, .threshold, .halftone, .type]
        case ..<0.7: pool = [.exposure, .duotone, .diptych, .detail, .mono, .glitch, .void, .threshold, .halftone, .type]
        default:     pool = [.diptych, .detail, .mono, .glitch, .glitch, .void, .threshold, .threshold, .halftone, .type]
        }
        // video er kun et lille krydderi: højst hvert 5. skift
        if !motion.isEmpty, cutsSinceVideo >= 4 { pool += [.motion] }
        if scene == .motion { pool.removeAll { $0 == .motion } }   // aldrig to videostumper i træk
        var next = pool.randomElement() ?? .dissolve
        if next == scene || (next == .type && recentScenes.contains(.type)) { next = pool.filter { $0 != scene && $0 != .type }.randomElement() ?? .dissolve }
        recentScenes.append(next); if recentScenes.count > 5 { recentScenes.removeFirst() }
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
        // varm, falmet filmtone (boards of canada): dæmpet farve, bløde sorte, let gul-grøn vask
        src = src.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.45, "inputContrast": 1.1,
                                                                 "inputBrightness": 0.02])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.98, y: 0.02, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.01, y: 0.96, z: 0.02, w: 0),
                "inputBVector": CIVector(x: 0, y: 0.03, z: 0.82, w: 0),
                "inputBiasVector": CIVector(x: 0.05, y: 0.045, z: 0.02, w: 0)])
            // løft sorte en anelse (falmet, ikke dyb kontrast)
            .applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0.06), "inputPoint1": CIVector(x: 0.25, y: 0.30),
                "inputPoint2": CIVector(x: 0.5, y: 0.52), "inputPoint3": CIVector(x: 0.75, y: 0.74),
                "inputPoint4": CIVector(x: 1, y: 0.95)])
        let out = (base: src.clampedToExtent(), soft: src.clampedToExtent().applyingGaussianBlur(sigma: 20))
        if cache, let art {
            if preparedCache.count > 24 { preparedCache.removeAll() }
            preparedCache[ObjectIdentifier(art)] = out
        }
        return out
    }

    /// meget langsom, kontinuerlig push-in og drift – flydende, aldrig pulserende
    private func drift(_ b: CIImage, _ s: CIImage) -> CIImage {
        let dx = CGFloat(sin(t * 0.05)) * 34, dy = CGFloat(cos(t * 0.04)) * 18
        let z = 1.03 + CGFloat((t - sceneStart).truncatingRemainder(dividingBy: 60)) * 0.0012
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
        let vertical = false                      // kun vandrette brud – ingen lodrette streger
        for _ in 0..<(1 + r.next(3)) {
            let white = false                      // kun sorte bånd – ingen hvide streger
            let c = white ? CIColor(red: 0.92, green: 0.93, blue: 0.95) : CIColor(red: 0, green: 0, blue: 0)
            let thick = CGFloat([14, 40, 90, 160][r.next(4)])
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
                if false, h <= 6, abs(sh) > 4 {
                    out = CIImage(color: CIColor(red: 0.95, green: 0.92, blue: 0.86, alpha: 0.7))
                        .cropped(to: CGRect(x: 0, y: y, width: size.width, height: 1)).composited(over: out)
                }
            }
            y += h
        }
        return out.cropped(to: rect)
    }

    /// a + (b - a) * k
    /// grafiske former (bånd, vinduer, striber) som masker: foto i bunden, video/andet foto
    /// i formerne, tynde lyse linjer langs kanterne. Formerne skifter med takten (seed).
    private func collage(_ photo: CIImage, _ clip: CIImage, seed: Int, hit: Double) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 53 + 19))
        let W = rect.width, H = rect.height
        var shapes: [CGRect] = []
        switch r.next(4) {
        case 0:   // lodrette bånd
            for _ in 0..<(2 + r.next(4)) {
                let w = W * CGFloat(4 + r.next(18)) / 100
                shapes.append(CGRect(x: CGFloat(r.next(Int(W))) - w / 2, y: 0, width: w, height: H))
            }
        case 1:   // vandrette bånd
            for _ in 0..<(2 + r.next(4)) {
                let h = H * CGFloat(3 + r.next(14)) / 100
                shapes.append(CGRect(x: 0, y: CGFloat(r.next(Int(H))), width: W, height: h))
            }
        case 2:   // ét stort skævt vindue
            let w = W * CGFloat(35 + r.next(30)) / 100, h = H * CGFloat(35 + r.next(35)) / 100
            shapes.append(CGRect(x: CGFloat(r.next(Int(W - w))), y: CGFloat(r.next(Int(H - h))), width: w, height: h))
        default:  // gitter af blokke
            let cols = 3 + r.next(4), rows = 2 + r.next(3)
            for i in 0..<cols { for j in 0..<rows where r.next(3) == 0 {
                shapes.append(CGRect(x: W * CGFloat(i) / CGFloat(cols), y: H * CGFloat(j) / CGFloat(rows),
                                     width: W / CGFloat(cols), height: H / CGFloat(rows)))
            } }
            if shapes.isEmpty { shapes.append(CGRect(x: W * 0.3, y: H * 0.25, width: W * 0.4, height: H * 0.5)) }
        }
        let white = CIImage(color: .white), clear = CIImage(color: .black)
        var mask = clear.cropped(to: rect)
        var lines = CIImage(color: .clear).cropped(to: rect)
        let lw: CGFloat = 2
        for sh in shapes {
            mask = white.cropped(to: sh).composited(over: mask)
            for e in [CGRect(x: sh.minX, y: sh.minY, width: sh.width, height: lw),
                      CGRect(x: sh.minX, y: sh.maxY - lw, width: sh.width, height: lw),
                      CGRect(x: sh.minX, y: sh.minY, width: lw, height: sh.height),
                      CGRect(x: sh.maxX - lw, y: sh.minY, width: lw, height: sh.height)] {
                lines = CIImage(color: CIColor(red: 1, green: 0.96, blue: 0.9, alpha: 0.55)).cropped(to: e.intersection(rect)).composited(over: lines)
            }
        }
        // videoen i formerne får sin egen behandling: kontrast-mono eller RGB-split på slaget
        let inside = seed % 2 == 0 ? mono(clip, hit: hit) : rgbSplit(clip, hit: hit)
        let bg = photo.applyingFilter("CIColorControls", parameters: ["inputBrightness": -0.12])
        let comp = inside.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: mask])
        return lines.composited(over: comp).cropped(to: rect)
    }

    // MARK: STROBFY-agtige greb: hårdt sort/hvidt, tomrum, typografi, raster

    /// lille billede i et stort sort (eller hvidt) tomrum – som et værk på en væg
    private func void(_ img: CIImage, seed: Int, hit: Double) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 13 + 5))
        let white = r.next(3) == 0
        let W = rect.width, H = rect.height
        let w = W * CGFloat(14 + r.next(16)) / 100, h = H * CGFloat(30 + r.next(25)) / 100
        let box = CGRect(x: (W - w) / 2 + CGFloat(r.next(Int(W * 0.3))) - W * 0.15, y: (H - h) / 2, width: w, height: h)
        let inside = mono(img, hit: hit * 0.5).cropped(to: box)
        let bg = CIImage(color: white ? CIColor(red: 0.95, green: 0.95, blue: 0.94) : .black).cropped(to: rect)
        return inside.composited(over: bg)
    }

    /// hård tærskel: rent sort/hvidt, med vandrette skiver der forskydes på slaget
    private func threshold(_ img: CIImage, seed: Int, since: Double, bass: Float) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 29 + 1))
        let invert = r.next(2) == 0
        var out = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 4.0,
                                                                     "inputBrightness": 0.05])
        if invert { out = out.applyingFilter("CIColorInvert") }
        return breakup(out.cropped(to: rect), seed: seed &+ Int(since * 3), since: since, bass: bass)
    }

    /// kunstner / titel / album i stor fed grotesk på sort eller hvidt, med billedet brudt ind
    private func typeCard(_ img: CIImage, seed: Int, beat: Int) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 41 + 3))
        let white = r.next(2) == 0
        let lines = typeLines.isEmpty ? ["poly play"] : typeLines
        let text = lines[(beat / 4) % lines.count]
        let fg = white ? NSColor.black : NSColor.white
        let font = NSFont(name: "HelveticaNeue-Bold", size: 96) ?? NSFont.boldSystemFont(ofSize: 96)
        let para = NSMutableParagraphStyle(); para.lineSpacing = -12
        let str = NSAttributedString(string: text.replacingOccurrences(of: " ", with: "\n"),
                                     attributes: [.font: font, .foregroundColor: fg, .paragraphStyle: para, .kern: -2])
        let bg = CIImage(color: white ? CIColor(red: 0.95, green: 0.95, blue: 0.94) : .black).cropped(to: rect)
        guard let txt = CIFilter(name: "CIAttributedTextImageGenerator",
                                 parameters: ["inputText": str, "inputScaleFactor": 1.0])?.outputImage else { return bg }
        let placed = txt.transformed(by: CGAffineTransform(translationX: rect.width * 0.08,
                                                           y: rect.height * 0.62 - txt.extent.height / 2))
        var out = placed.composited(over: bg)
        if r.next(2) == 0 {   // et glimt af billedet bryder ind som vandrette skiver
            let strip = CGRect(x: 0, y: CGFloat(r.next(Int(rect.height * 0.6))), width: rect.width, height: rect.height * 0.18)
            out = mono(img, hit: 0).cropped(to: strip).composited(over: out)
        }
        return out.cropped(to: rect)
    }

    /// prikraster i ren sort/hvid
    private func halftone(_ img: CIImage, seed: Int) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 17 + 9))
        let g = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1.6])
        let out = g.applyingFilter("CIDotScreen", parameters: [
            kCIInputCenterKey: CIVector(x: rect.midX, y: rect.midY),
            kCIInputAngleKey: 0, kCIInputWidthKey: CGFloat(14 + r.next(26)), kCIInputSharpnessKey: 0.9])
        return r.next(2) == 0 ? out.applyingFilter("CIColorInvert").cropped(to: rect) : out.cropped(to: rect)
    }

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
