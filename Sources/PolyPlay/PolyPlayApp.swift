import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { AppDelegate.lockWindows() }
    }

    /// fast vinduesstørrelse (virker også på macOS 12)
    static func lockWindows() {
        for w in NSApp.windows where w.isVisible {
            w.styleMask.remove(.resizable)
            w.setContentSize(NSSize(width: 1000, height: 700))
            w.collectionBehavior.insert(.fullScreenNone)
        }
    }
}

@main
struct PolyPlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var library = Library()
    @StateObject private var player = Player()
    @StateObject private var streams = StreamStore()

    var body: some Scene {
        WindowGroup("poly play") {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(streams)
                .frame(width: 1000, height: 700)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
