import Foundation

// Udfyldes ved build af scripts/stamp.sh ud fra miljøvariabler.
// Standardværdierne her bruges, hvis der ikke stampes (fx lokal udvikling).
enum BuildStamp {
    static let owner = "[dit navn]"
    static let buildID = "dev-local"
    static let secret = "poly-play-change-me"
    static let lockEnabled = false
}
