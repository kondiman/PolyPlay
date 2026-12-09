import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// ⌘W skjuler bare vinduet – appen (og musikken) kører videre i dock'en
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // dock-ikonet: play-tasten lyser grønt, så længe appen kører (slukket ikon i finder/dock når lukket)
        if let url = Bundle.main.url(forResource: "AppIconLit", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = img
        }
        // beskyttelse: anti-tamper + (valgfri) enhedslås. Nægter den, lukkes appen.
        guard Protection.check() else {
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { AppDelegate.lockWindows() }
    }

    /// klik på ikonet i dock'en: vis vinduet igen
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for w in sender.windows where w.canBecomeMain {
                w.makeKeyAndOrderFront(nil)
                return false
            }
        }
        return true   // intet vindue tilbage: SwiftUI åbner et nyt
    }

    /// fast vinduesstørrelse (virker også på macOS 12)
    static func lockWindows() {
        for w in NSApp.windows where w.isVisible && w.canBecomeMain && !(w is FullscreenWindow) {
            w.styleMask.remove(.resizable)
            w.setContentSize(NSSize(width: PolyPlayApp.size.width, height: PolyPlayApp.size.height))
            w.collectionBehavior.insert(.fullScreenNone)
        }
    }
}

@main
struct PolyPlayApp: App {
    static let size = CGSize(width: 960, height: 800)

    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var library = Library()
    @StateObject private var player = Player()
    @StateObject private var streams = StreamStore()
    @StateObject private var browser = Browser()
    @StateObject private var video = VideoController()
    @AppStorage("displayStyle") private var displayStyle = DisplayStyle.classic.rawValue

    var body: some Scene {
        WindowGroup("poly play") {
            ContentView(browser: browser)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(streams)
                .environmentObject(video)
                .frame(width: PolyPlayApp.size.width, height: PolyPlayApp.size.height)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("choose music folder …") { library.chooseFolder() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandMenu("display") {
                Button((displayStyle == DisplayStyle.classic.rawValue ? "✓ " : "   ") + "classic") {
                    displayStyle = DisplayStyle.classic.rawValue
                }
                .keyboardShortcut("1", modifiers: .command)
                Button((displayStyle == DisplayStyle.mpc.rawValue ? "✓ " : "   ") + "mpc") {
                    displayStyle = DisplayStyle.mpc.rawValue
                }
                .keyboardShortcut("2", modifiers: .command)
            }
        }
    }
}
