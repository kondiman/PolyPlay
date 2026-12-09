import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: opacity)
    }
}

/// hvilket "apparat" appen er klædt som: nad er mørk front med lyse tekster
enum Skin {
    static var isNAD: Bool { UserDefaults.standard.string(forKey: "displayStyle") == "nad" }
    static var isDN: Bool { UserDefaults.standard.string(forKey: "displayStyle") == "dn" }
}

enum Theme {
    static var text: Color { Skin.isNAD ? Color(hex: 0xe6e6e3) : Skin.isDN ? Color(hex: 0x141414) : Color(hex: 0x222321) }
    static var secondary: Color { Skin.isNAD ? Color(hex: 0xa9aaa7) : Color(hex: 0x4d4f4c) }
    static var line: Color { Skin.isNAD ? Color(hex: 0x252628) : Color(hex: 0xb9bbb8) }
    /// lyskanten under/til højre for linjer
    static var lineHi: Color { Skin.isNAD ? Color(hex: 0x55575a) : .white }
    static let indicator = Color(hex: 0xfbfbf8)

    static var front: LinearGradient {
        Skin.isNAD
            ? LinearGradient(colors: [Color(hex: 0x3f4042), Color(hex: 0x353638)], startPoint: .top, endPoint: .bottom)
            : Skin.isDN
            ? LinearGradient(colors: [Color(hex: 0xecebe6), Color(hex: 0xdddcd6)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [Color(hex: 0xecedec), Color(hex: 0xdbdcda)], startPoint: .top, endPoint: .bottom)
    }
    static let knobSide = LinearGradient(stops: [.init(color: Color(hex: 0x8a8c8c), location: 0),
                                                 .init(color: Color(hex: 0x4a4b4c), location: 0.55),
                                                 .init(color: Color(hex: 0x232425), location: 1)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
    static let knobTop = LinearGradient(colors: [Color(hex: 0x666869), Color(hex: 0x505253)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let greenSide = LinearGradient(stops: [.init(color: Color(hex: 0xc3d3b4), location: 0),
                                                  .init(color: Color(hex: 0x718760), location: 0.55),
                                                  .init(color: Color(hex: 0x43553a), location: 1)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
    static let greenTop = LinearGradient(colors: [Color(hex: 0xa6bb93), Color(hex: 0x84a072)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
    static let bezel = LinearGradient(colors: [Color(hex: 0x9a9c99), .white],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)

    // display
    static let displayBG = LinearGradient(colors: [Color(hex: 0x2a2c2a), Color(hex: 0x353835)],
                                          startPoint: .top, endPoint: .bottom)
    static let lcd = Color(hex: 0xbcd6a6)
    static let lcdDim = Color(hex: 0x7f9a6c)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

func formatTime(_ t: Double) -> String {
    guard t.isFinite, t >= 0 else { return "--:--" }
    let s = Int(t.rounded(.down))
    if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
    return String(format: "%02d:%02d", s / 60, s % 60)
}
