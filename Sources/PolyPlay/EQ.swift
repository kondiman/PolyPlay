import SwiftUI
import Combine

/// 16-bånds EQ (31.5 Hz – 16 kHz): indstillingerne huskes mellem gangene.
/// Vises som søjler i lcd-displayet (se LCD.swift).
@MainActor
final class EQSettings: ObservableObject {
    static let shared = EQSettings()
    nonisolated static let bandCount = 16
    static let frequencies: [Float] = (0..<16).map { Float(31.5 * pow(2.0, 0.6 * Double($0))) }
    static let range: Float = 12

    @Published var gains: [Float] {
        didSet { UserDefaults.standard.set(gains.map { Double($0) }, forKey: "eqGains") }
    }
    /// vis EQ i stedet for VU-meteret
    @Published var showEQ: Bool {
        didSet { UserDefaults.standard.set(showEQ, forKey: "eqShown") }
    }

    private init() {
        let saved = (UserDefaults.standard.array(forKey: "eqGains") as? [Double])?.map { Float($0) }
        gains = (saved?.count == Self.bandCount) ? saved! : Array(repeating: 0, count: Self.bandCount)
        showEQ = UserDefaults.standard.bool(forKey: "eqShown")
    }

    func set(_ i: Int, _ g: Float) {
        guard gains.indices.contains(i) else { return }
        let v = max(-Self.range, min(Self.range, g))
        // lille snap til 0 dB
        gains[i] = abs(v) < 0.4 ? 0 : v
    }

    func flat() { gains = Array(repeating: 0, count: Self.bandCount) }

    var isFlat: Bool { gains.allSatisfy { $0 == 0 } }
}

