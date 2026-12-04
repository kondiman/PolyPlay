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
        if mode != .off {
            let grace = Date().timeIntervalSince(startedAt) < 1.5
            // aktivitet: idle-tiden er faldet siden sidst
            if !canRun || (!grace && idle + 0.25 < lastIdle) { stop(); return }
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
        win.contentView = NSHostingView(rootView: VisualsScreen(engine: engine, player: player))
        win.setFrame(screen.frame, display: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        win.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        fsWindow = win
        startedAt = Date()
        mode = .fullscreen
    }
}

// MARK: - visning

/// billedet fra motoren + kunstner · titel, småt i hjørnet
struct VisualsScreen: View {
    @ObservedObject var engine: VisualsEngine
    @ObservedObject var player: Player

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VisualsLayerView(engine: engine)
            VStack(alignment: .leading, spacing: 4) {
                Text(caption)
                    .font(Theme.font(12))
                    .foregroundColor(Color.white.opacity(0.45))
                if !engine.label.isEmpty {
                    Text(engine.label)
                        .font(Theme.font(11))
                        .foregroundColor(Color.white.opacity(0.28))
                        .transition(.opacity)
                }
            }
            .padding(.leading, 36)
            .padding(.bottom, 30)
        }
        .background(Color.black)
        .contentShape(Rectangle())
        .onTapGesture { VisualsController.shared.stop() }
    }

    private var caption: String {
        if let t = player.current { return t.artist.lowercased() + " · " + t.title.lowercased() }
        if let p = player.streamParts { return p.artist + " · " + p.title }
        return player.currentStream?.name.lowercased() ?? ""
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

    enum Scene: CaseIterable { case fog, spectral, blocks, breakup, shards }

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
    private var scene: Scene = .fog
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
        prepareSource(chosen)
        guard let base, let soft else { return }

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
        let sinceBeat = t - lastBeatT
        let pos = beat % 4
        // tempo og mood: 0 = roligt/ambient, 1 = hårdt og hurtigt
        let rate = Double(onsetsRecent.count) / 8.0                       // anslag pr. sekund
        let intensity = min(1, max(0, rate / 2.6 * 0.6 + Double(energyAvg) * 0.8))
        let dark = brightAvg < 0.18

        // --- scene: skiftes hver anden takt (eller hvert 8. sekund uden takt)
        let barsDone = (beat - sceneBeat) / 8
        if (onBeat && pos == 0 && barsDone >= 1) || t - sceneStart > (rate < 0.4 ? 9 : 16) {
            scene = pickScene(intensity)
            sceneStart = t
            sceneBeat = beat
            flash = intensity > 0.25 ? 1 : 0.6
            // næste billede fra albummets univers; efter det sidste tilbage til coveret
            if !pool.isEmpty {
                poolIdx = poolIdx + 1 >= pool.count ? -1 : poolIdx + 1
                label = poolIdx >= 0 ? pool[poolIdx].label : ""
            }
        }
        flash = max(0, flash - 1.0 / 30.0 / 0.6)

        // --- billedet
        var img = drift(base, soft, mid: mid)
        switch scene {
        case .fog: break
        case .spectral: img = spectral(img, spec: s, bass: bass)
        case .blocks: img = blocks(img, seed: beat, since: sinceBeat)
        case .breakup: img = breakup(img, seed: beat, since: sinceBeat, bass: bass)
        case .shards: img = shards(img, seed: beat, bass: bass, since: sinceBeat)
        }

        // dobbelteksponering på stortrommen
        if sinceBeat < 0.5 {
            let k = CGFloat(1 - sinceBeat / 0.5) * 0.45
            let a = Double(beat) * 2.4
            let ghost = img.transformed(by: CGAffineTransform(translationX: CGFloat(cos(a)) * 40, y: CGFloat(sin(a)) * 26))
            let lit = ghost.applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: img])
            img = mix(img, lit, k)
        }

        // efterslæb: tidligere billeder hænger ved (længere spor når det er roligt)
        if let prev {
            let keep = scene == .fog || scene == .spectral ? 0.72 - 0.25 * intensity : 0.45 - 0.2 * intensity
            img = mix(img, prev, CGFloat(keep))
        }

        // pixels på 4-slaget (kun når der er gang i den)
        if pos == 3, sinceBeat < 0.3, intensity > 0.3 {
            let k = 1 - sinceBeat / 0.3
            img = img.applyingFilter("CIPixellate", parameters: [
                "inputScale": 8 + 40 * k, "inputCenter": CIVector(x: 0, y: 0)]).cropped(to: rect)
        }

        // farve-flash med blur ved sceneskift
        if flash > 0.01 {
            let k = CGFloat(pow(flash, 2))
            let bl = img.clampedToExtent().applyingGaussianBlur(sigma: Double(4 + 26 * k)).cropped(to: rect)
            let c0 = dark ? CIColor(red: 0.45, green: 0.06, blue: 0.05) : CIColor(red: 0.78, green: 0.22, blue: 0.10)
            let tint = bl.applyingFilter("CIFalseColor", parameters: [
                "inputColor0": c0, "inputColor1": CIColor(red: 0.98, green: 0.91, blue: 0.80)])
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

        img = img.applyingFilter("CIVignette", parameters: ["inputIntensity": 0.7, "inputRadius": 1.6]).cropped(to: rect)

        guard let cg = ctx.createCGImage(img, from: rect) else { return }
        prev = CIImage(cgImage: cg)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in layers.allObjects { l.contents = cg }
        CATransaction.commit()
    }

    private func loadPool(_ player: Player) {
        let artist: String
        var title = ""
        var year = 0
        if let t = player.current {
            artist = t.artist
            title = t.title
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
        guard !artist.isEmpty else { return }
        Task { [weak self] in
            let imgs = await ArtistImages.shared.images(for: artist, title: title, year: year)
            guard let self, self.poolKey == key else { return }
            self.pool = imgs
        }
    }

    private func pickScene(_ intensity: Double) -> Scene {
        let pool: [Scene]
        switch intensity {
        case ..<0.33: pool = [.fog, .spectral, .fog, .shards]
        case ..<0.66: pool = [.spectral, .blocks, .shards, .fog]
        default:      pool = [.breakup, .shards, .blocks, .spectral]
        }
        var next = pool.randomElement() ?? .fog
        if next == scene { next = pool.randomElement() ?? .fog }
        return next
    }

    // MARK: kildebilledet (coveret), dæmpet og varmt

    private func prepareSource(_ art: NSImage?) {
        if base != nil, art === srcNS { return }
        srcNS = art
        var src: CIImage
        if let art, let cg = art.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            src = CIImage(cgImage: cg)
        } else {
            // intet cover: en blød gradient, så der stadig er noget at arbejde med
            src = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: 720),
                "inputColor0": CIColor(red: 0.12, green: 0.11, blue: 0.10),
                "inputColor1": CIColor(red: 0.80, green: 0.76, blue: 0.70)])?.outputImage?
                .cropped(to: CGRect(x: 0, y: 0, width: 720, height: 720)) ?? CIImage(color: .gray).cropped(to: rect)
        }
        // fyld billedet (lidt større end skærmen, så der er plads til at drive)
        let e = src.extent
        let scale = max(size.width / e.width, size.height / e.height) * 1.18
        src = src.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ne = src.extent
        src = src.transformed(by: CGAffineTransform(translationX: (size.width - ne.width) / 2, y: (size.height - ne.height) / 2))
        // dæmpede, varme farver: creme / umbra / grå
        src = src.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.32, "inputContrast": 1.05])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.95, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.92, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.86, w: 0),
                "inputBiasVector": CIVector(x: 0.04, y: 0.035, z: 0.03, w: 0)])
        base = src.clampedToExtent()
        soft = src.clampedToExtent().applyingGaussianBlur(sigma: 16)
    }

    /// langsom drift + flydende bølger efter mellemtonerne
    private func drift(_ b: CIImage, _ s: CIImage, mid: Float) -> CIImage {
        let dx = CGFloat(sin(t * 0.17)) * 60, dy = CGFloat(cos(t * 0.13)) * 34
        let z = 1 + CGFloat(sin(t * 0.21)) * 0.05
        let tr = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .scaledBy(x: z, y: z).translatedBy(x: -size.width / 2 + dx, y: -size.height / 2 + dy)
        var img = mix(b.transformed(by: tr), s.transformed(by: tr), 0.4)
        img = img.applyingFilter("CITwirlDistortion", parameters: [
            "inputCenter": CIVector(x: size.width * (0.5 + 0.2 * CGFloat(sin(t * 0.07))), y: size.height * 0.5),
            "inputRadius": 820,
            "inputAngle": 0.15 * sin(t * 0.6) + Double(mid) * 0.5])
        return img.cropped(to: rect)
    }

    // MARK: scener

    /// mange linjer, én søjle pr. frekvensbånd: dyb tone = få brede linjer, høj = mange tynde.
    /// coveret ses gennem linjerne; bagved et mørkt, vredet ekko af billedet.
    private func spectral(_ img: CIImage, spec: [Float], bass: Float) -> CIImage {
        let w = 640, h = 360
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return img }
        cg.setFillColor(gray: 0, alpha: 1)
        cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let n = min(32, SpectrumAnalyzer.bands)
        let colW = CGFloat(w) / CGFloat(n)
        for b in 0..<n {
            let e = CGFloat(b < spec.count ? spec[b] : 0)
            let spacing = max(3, 30 * pow(0.92, CGFloat(b)))
            let thick = max(0.6, spacing * (0.1 + 0.6 * e))
            let phase = CGFloat((t * Double(5 + b)).truncatingRemainder(dividingBy: Double(spacing)))
            cg.setFillColor(gray: 0.3 + 0.7 * e, alpha: 1)
            let x0 = CGFloat(b) * colW + colW * 0.14
            var y = -spacing + phase
            while y < CGFloat(h) {
                cg.fill(CGRect(x: x0, y: y, width: colW * 0.72, height: thick))
                y += spacing
            }
        }
        guard let m = cg.makeImage() else { return img }
        let mask = CIImage(cgImage: m).transformed(by: CGAffineTransform(scaleX: size.width / CGFloat(w), y: size.height / CGFloat(h)))
        let back = img.applyingFilter("CITwirlDistortion", parameters: [
            "inputCenter": CIVector(x: size.width / 2, y: size.height / 2), "inputRadius": 700,
            "inputAngle": Double(bass) * 1.6])
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": -1.6]).cropped(to: rect)
        return img.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: mask]).cropped(to: rect)
    }

    /// blokke af udsnit der bytter plads på slagene
    private func blocks(_ img: CIImage, seed: Int, since: Double) -> CIImage {
        let gc = 8, gr = 4
        let tw = size.width / CGFloat(gc), th = size.height / CGFloat(gr)
        var perm = Array(0..<(gc * gr))
        for b in 0...(seed % 4) {
            var r = SeededRandom(seed: UInt64(seed - b + 99))
            for _ in 0..<(3 + r.next(3)) {
                let i = r.next(perm.count), j = r.next(perm.count)
                perm.swapAt(i, j)
            }
        }
        let snap = CGFloat(min(1, since / 0.08))
        var out = img
        for (k, src) in perm.enumerated() where src != k {
            let d = CGRect(x: CGFloat(k % gc) * tw, y: CGFloat(k / gc) * th, width: tw, height: th)
            let s = CGRect(x: CGFloat(src % gc) * tw, y: CGFloat(src / gc) * th, width: tw, height: th)
            let tile = img.cropped(to: s).transformed(by: CGAffineTransform(translationX: d.minX - s.minX, y: d.minY - s.minY))
            out = mix(out, tile.composited(over: out), snap)
            // fin lys kant
            let edge = CIImage(color: CIColor(red: 0.9, green: 0.87, blue: 0.82, alpha: 0.5))
            out = edge.cropped(to: CGRect(x: d.minX, y: d.minY, width: d.width, height: 1)).composited(over: out)
            out = edge.cropped(to: CGRect(x: d.minX, y: d.minY, width: 1, height: d.height)).composited(over: out)
        }
        return out.cropped(to: rect)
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
                let sh = (CGFloat(r.next(200)) / 100 - 1) * size.width * 0.22 * decay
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

    /// billedet vredet i stumper: udsnit roteres og forskydes oven på et mørkt, vredet billede
    private func shards(_ img: CIImage, seed: Int, bass: Float, since: Double) -> CIImage {
        var r = SeededRandom(seed: UInt64(seed * 13 + 5))
        let twist = Double(bass) * 1.4 + 0.2 * sin(t * 0.4)
        let back = img.applyingFilter("CITwirlDistortion", parameters: [
            "inputCenter": CIVector(x: size.width * CGFloat(0.3 + Double(r.next(40)) / 100), y: size.height * 0.5),
            "inputRadius": 600, "inputAngle": twist])
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": -0.9]).cropped(to: rect)
        var out = back
        let count = 6 + r.next(10)
        let hit = CGFloat(exp(-since * 3))
        for _ in 0..<count {
            let w = CGFloat(80 + r.next(380)), h = CGFloat(40 + r.next(260))
            let x = CGFloat(r.next(Int(size.width - w))), y = CGFloat(r.next(Int(size.height - h)))
            let ang = (CGFloat(r.next(200)) / 100 - 1) * (0.06 + 0.3 * CGFloat(bass)) * (0.4 + hit)
            let off = CGPoint(x: (CGFloat(r.next(200)) / 100 - 1) * 60 * hit, y: (CGFloat(r.next(200)) / 100 - 1) * 30 * hit)
            let piece = img.cropped(to: CGRect(x: x, y: y, width: w, height: h))
            let c = CGPoint(x: x + w / 2, y: y + h / 2)
            let tr = CGAffineTransform(translationX: c.x + off.x, y: c.y + off.y).rotated(by: ang).translatedBy(x: -c.x, y: -c.y)
            out = piece.transformed(by: tr).composited(over: out)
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
