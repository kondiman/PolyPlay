import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

/// Hurtige værdier (tid + undertekst) i eget objekt, så kun videovisningen tegnes om.
@MainActor
final class VideoClock: ObservableObject {
    @Published var position: Double = 0
    @Published var subtitle: String = ""
    func reset() { position = 0; subtitle = "" }
}

@MainActor
final class VideoController: ObservableObject {
    static let fileTypes: Set<String> = ["mp4", "m4v", "mov", "mkv"]

    @Published private(set) var isActive = false
    @Published private(set) var isPlaying = false
    @Published private(set) var aspect: CGFloat = 16.0 / 9.0
    @Published private(set) var title = ""
    @Published private(set) var info = ""
    @Published private(set) var duration: Double = 0
    @Published private(set) var isFullscreen = false
    /// tidslinjen i fuld skærm: vises når musen bevæger sig, skjules efter 2,5 s
    @Published private(set) var fullscreenControlsVisible = true
    private var mouseMonitor: Any?
    private var lastMouseMove = Date()

    let clock = VideoClock()

    private(set) var backend: VideoBackend?
    private var cues: [SubtitleCue] = []
    private var timer: Timer?
    private var cursorTimer: Timer?
    private weak var player: Player?
    private var cancellables = Set<AnyCancellable>()
    private var fullscreenWindow: NSWindow?
    weak var inlineSurface: VideoSurfaceNSView?

    // MARK: kobling til musikafspilleren

    func attach(player: Player) {
        guard self.player == nil else { return }
        self.player = player
        // volume-knappen styrer også filmen
        player.$volume
            .sink { [weak self] v in self?.backend?.setVolume(Float(v * v)) }
            .store(in: &cancellables)
        // EQ'en gælder også filmlyd (mkv)
        EQSettings.shared.$gains
            .sink { [weak self] g in (self?.backend as? MKVBackend)?.setEQ(g) }
            .store(in: &cancellables)
        // starter man musik, lukker filmen
        player.$state
            .sink { [weak self] s in
                guard let self, s == .playing, self.isActive else { return }
                DispatchQueue.main.async { self.close() }
            }
            .store(in: &cancellables)
    }

    static func isVideo(_ url: URL) -> Bool {
        fileTypes.contains(url.pathExtension.lowercased())
    }

    // MARK: åbn / luk

    func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "play"
        panel.message = "choose a film (mp4, mov, m4v or mkv)"
        panel.allowedContentTypes = ["mp4", "m4v", "mov", "mkv"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    func open(_ url: URL) {
        guard Self.isVideo(url) else { return }
        // gammel film ud
        stopTimer()
        backend?.close()
        backend = nil

        if player?.state == .playing { player?.pause() }

        let b: VideoBackend = url.pathExtension.lowercased() == "mkv" ? MKVBackend(url: url) : AVPlayerBackend(url: url)
        backend = b
        cues = Subtitles.load(for: url)
        clock.reset()

        Task { @MainActor [weak self] in
            var current = b
            do {
                do {
                    try await current.prepare()
                } catch VideoError.needsFFmpeg {
                    // macOS kan ikke vise billedet selv → samme fil via ffmpeg + Macens afkoder
                    current.close()
                    guard let self, self.backend === current else { return }
                    let fb = MKVBackend(url: url)
                    self.backend = fb
                    current = fb
                    try await fb.prepare()
                }
                guard let self, self.backend === current else { current.close(); return }
                self.title = url.lastPathComponent
                self.info = current.infoText
                self.duration = current.duration
                self.aspect = current.aspect
                let vol = self.player?.volume ?? 0.7
                current.setVolume(Float(vol * vol))
                (current as? MKVBackend)?.setEQ(EQSettings.shared.gains)
                if self.isActive {
                    self.inlineSurface?.attach(current.layer)
                } else {
                    withAnimation(.easeInOut(duration: 0.45)) { self.isActive = true }
                }
                current.play()
                self.isPlaying = true
                self.startTimer()
            } catch {
                current.close()
                guard let self else { return }
                if self.backend === current { self.backend = nil }
                self.showError(url.lastPathComponent, error.localizedDescription)
            }
        }
    }

    /// stop: luk filmen og rul displayet op igen
    func close() {
        guard backend != nil || isActive else { return }
        stopTimer()
        exitFullscreen()
        backend?.close()
        backend = nil
        cues = []
        isPlaying = false
        clock.reset()
        withAnimation(.easeInOut(duration: 0.45)) { isActive = false }
    }

    private func showError(_ file: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = "cannot play \(file)"
        alert.informativeText = message
        alert.addButton(withTitle: "ok")
        alert.runModal()
    }

    // MARK: styring

    func play() {
        guard let b = backend else { return }
        b.play()
        isPlaying = true
    }

    func pause() {
        backend?.pause()
        isPlaying = false
        if isFullscreen && !fullscreenControlsVisible {
            withAnimation(.easeOut(duration: 0.2)) { fullscreenControlsVisible = true }
        }
    }

    func togglePause() { isPlaying ? pause() : play() }

    func seek(toFraction f: Double) {
        guard duration > 0 else { return }
        seek(to: max(0, min(1, f)) * duration)
    }

    func skip(_ delta: Double) {
        guard let b = backend else { return }
        seek(to: b.currentTime + delta)
    }

    private func seek(to t: Double) {
        guard let b = backend else { return }
        let target = max(0, duration > 0 ? min(t, duration - 1) : t)
        b.seek(target)
        clock.position = target
        clock.subtitle = Subtitles.text(at: target, in: cues)
    }

    // MARK: ur

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let b = backend else { return }
        if let f = b.failure {
            let name = title
            close()
            showError(name, f)
            return
        }
        if b.isFinished {
            close()
            return
        }
        let t = b.currentTime
        if abs(t - clock.position) > 0.05 { clock.position = t }
        let s = Subtitles.text(at: t, in: cues)
        if s != clock.subtitle { clock.subtitle = s }
    }

    // MARK: fuld skærm (eget sort vindue over hele skærmen)

    func toggleFullscreen() {
        isFullscreen ? exitFullscreen() : enterFullscreen()
    }

    func enterFullscreen() {
        guard backend != nil, !isFullscreen else { return }
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        guard let screen else { return }
        let win = FullscreenWindow(contentRect: screen.frame, styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        win.hasShadow = false
        win.acceptsMouseMovedEvents = true
        isFullscreen = true
        win.contentView = NSHostingView(rootView: FullscreenVideoView(video: self, clock: clock))
        win.setFrame(screen.frame, display: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        win.makeKeyAndOrderFront(nil)
        fullscreenWindow = win

        // vis tidslinjen ved musebevægelse
        fullscreenControlsVisible = true
        lastMouseMove = Date()
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return e
        }
        // skjul tidslinje og mus når musen har stået stille i 2,5 s (ikke under pause)
        let ct = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isFullscreen, self.isPlaying else { return }
                guard Date().timeIntervalSince(self.lastMouseMove) >= 2.5 else { return }
                if self.fullscreenControlsVisible {
                    withAnimation(.easeOut(duration: 0.3)) { self.fullscreenControlsVisible = false }
                }
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
        RunLoop.main.add(ct, forMode: .common)
        cursorTimer = ct
    }

    private func mouseMoved() {
        lastMouseMove = Date()
        if isFullscreen && !fullscreenControlsVisible {
            withAnimation(.easeOut(duration: 0.2)) { fullscreenControlsVisible = true }
        }
    }

    func exitFullscreen() {
        guard let win = fullscreenWindow else { return }
        cursorTimer?.invalidate()
        cursorTimer = nil
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
        fullscreenControlsVisible = true
        NSCursor.setHiddenUntilMouseMoves(false)
        NSApp.presentationOptions = []
        isFullscreen = false
        win.orderOut(nil)
        win.contentView = nil
        fullscreenWindow = nil
        if let b = backend { inlineSurface?.attach(b.layer) }
    }
}

final class FullscreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - flade der viser videolaget

final class VideoSurfaceNSView: NSView {
    private weak var hosted: CALayer?
    private let root = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // "layer-hosting": vi ejer selv laget, så AppKit ikke rører ved videolaget
        root.backgroundColor = NSColor.black.cgColor
        root.masksToBounds = true
        layer = root
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// klik går videre til SwiftUI (dobbeltklik = fuld skærm, træk og slip)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func attach(_ l: CALayer?) {
        guard let l else { return }
        if l.superlayer !== root {
            l.removeFromSuperlayer()
            root.addSublayer(l)
        }
        // følg altid fladens størrelse
        if hosted !== l {
            l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            l.isOpaque = true
            hosted = l
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            l.frame = root.bounds
            CATransaction.commit()
        }
        layoutHosted()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutHosted()
    }

    override func layout() {
        super.layout()
        layoutHosted()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let s = window?.backingScaleFactor { root.contentsScale = s; hosted?.contentsScale = s }
        layoutHosted()
    }

    private func layoutHosted() {
        let same = root.frame == bounds && (hosted == nil || hosted?.frame == bounds)
        if same { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = bounds
        hosted?.frame = root.bounds
        CATransaction.commit()
    }
}

struct VideoSurface: NSViewRepresentable {
    @ObservedObject var video: VideoController
    var fullscreen: Bool

    func makeNSView(context: Context) -> VideoSurfaceNSView {
        let v = VideoSurfaceNSView(frame: .zero)
        if !fullscreen { video.inlineSurface = v }
        attachIfOwner(v)
        return v
    }

    func updateNSView(_ v: VideoSurfaceNSView, context: Context) {
        attachIfOwner(v)
    }

    private func attachIfOwner(_ v: VideoSurfaceNSView) {
        // laget kan kun sidde ét sted: i fuld skærm ejer fuldskærmsvinduet det
        if fullscreen == video.isFullscreen {
            v.attach(video.backend?.layer)
        }
    }
}

// MARK: - undertekst

/// Undertekst der selv lytter på uret, så resten af videovisningen ikke tegnes om.
struct ClockSubtitle: View {
    @ObservedObject var clock: VideoClock
    var hidden: Bool = false
    var fontSize: CGFloat
    var lift: CGFloat = 0
    var body: some View {
        SubtitleOverlay(text: hidden ? "" : clock.subtitle, fontSize: fontSize, lift: lift)
    }
}

struct SubtitleOverlay: View {
    var text: String
    var fontSize: CGFloat
    var lift: CGFloat = 0

    var body: some View {
        VStack {
            Spacer()
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .shadow(color: .black, radius: 1.5, x: 0, y: 0)
                    .shadow(color: .black.opacity(0.9), radius: 3, x: 0, y: 1)
                    .padding(.horizontal, fontSize * 2)
                    .padding(.bottom, fontSize * 1.2 + lift)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - inline (displayet der er rullet ned)

struct VideoDisplayView: View {
    @ObservedObject var video: VideoController
    let clock: VideoClock
    var width: CGFloat
    var height: CGFloat
    @State private var hover = false

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Color.black
                VideoSurface(video: video, fullscreen: false)
                if video.isFullscreen {
                    Text("shown in full screen · double-click or esc to return")
                        .font(Theme.font(12))
                        .foregroundColor(Theme.lcdDim)
                }
                ClockSubtitle(clock: clock, hidden: video.isFullscreen,
                              fontSize: max(13, min(24, height * 0.044)))
                if hover && !video.isFullscreen { infoBar }
            }
            .frame(width: width, height: height)
            // ingen afrunding/klipning af selve videoen (koster en ekstra tegning pr. billede)
            .overlay(Rectangle().stroke(Color(hex: 0x9a9c99), lineWidth: 1).allowsHitTesting(false))
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white).offset(y: 1))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture(count: 2) { video.toggleFullscreen() }

            VideoTimeBar(video: video, clock: clock)
                .frame(width: width)
        }
    }

    private var infoBar: some View {
        VStack {
            HStack {
                Text(video.title).font(Theme.font(13, .medium)).foregroundColor(Color(hex: 0xf1f2ef))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 16)
                Text(video.info).font(Theme.font(11)).foregroundColor(Color(hex: 0xd6d8d4)).fixedSize()
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            .background(LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
            Spacer()
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

struct VideoTimeBar: View {
    @ObservedObject var video: VideoController
    @ObservedObject var clock: VideoClock
    @State private var dragFraction: Double?

    private var progress: Double {
        guard video.duration > 0 else { return 0 }
        return min(1, clock.position / video.duration)
    }

    var body: some View {
        HStack(spacing: 16) {
            Text(formatTime(clock.position))
                .font(.system(size: 13).monospacedDigit())
                .foregroundColor(Theme.lcd)
                .frame(width: 62, alignment: .leading)
            GeometryReader { geo in
                let frac: Double = dragFraction ?? progress
                let x: CGFloat = geo.size.width * CGFloat(frac)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x1d1f1d)).frame(height: 3)
                    Capsule().fill(Theme.lcdDim).frame(width: max(0, x), height: 3)
                    Circle().fill(Theme.lcd).frame(width: 9, height: 9).offset(x: x - 4.5)
                }
                .frame(height: 14)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let f: Double = Double(g.location.x / max(1, geo.size.width))
                            dragFraction = max(0, min(1, f))
                        }
                        .onEnded { g in
                            let f: Double = Double(g.location.x / max(1, geo.size.width))
                            video.seek(toFraction: max(0, min(1, f)))
                            dragFraction = nil
                        }
                )
            }
            Text("−" + formatTime(max(0, video.duration - clock.position)))
                .font(.system(size: 12).monospacedDigit())
                .foregroundColor(Theme.lcdDim)
                .frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.displayBG))
    }
}

// MARK: - fuld skærm

struct FullscreenVideoView: View {
    @ObservedObject var video: VideoController
    let clock: VideoClock

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                VideoSurface(video: video, fullscreen: true)
                ClockSubtitle(clock: clock, fontSize: max(20, geo.size.height * 0.038),
                              lift: video.fullscreenControlsVisible ? 90 : 0)
                    .animation(.easeOut(duration: 0.25), value: video.fullscreenControlsVisible)
                if video.fullscreenControlsVisible {
                    VStack(spacing: 10) {
                        Spacer()
                        HStack {
                            Text(video.title)
                                .font(Theme.font(13, .medium))
                                .foregroundColor(Color(hex: 0xe6e8e3))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 16)
                            Text(video.info)
                                .font(Theme.font(11))
                                .foregroundColor(Color(hex: 0xb9bcb7))
                                .fixedSize()
                        }
                        .shadow(color: .black.opacity(0.8), radius: 2)
                        VideoTimeBar(video: video, clock: clock)
                            .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                    }
                    .frame(maxWidth: min(980, geo.size.width - 80))
                    .padding(.bottom, 44)
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { video.exitFullscreen() }
        }
        .ignoresSafeArea()
    }
}

// MARK: - træk og slip af filmfiler

struct VideoDropModifier: ViewModifier {
    @ObservedObject var video: VideoController
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(Theme.lcd, lineWidth: 2)
                    .opacity(targeted ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        if VideoController.isVideo(url) { video.open(url) }
                    }
                }
                return true
            }
    }
}

extension View {
    func acceptsVideoDrop(_ video: VideoController) -> some View {
        modifier(VideoDropModifier(video: video))
    }
}
