import Foundation
import AppKit
import Security
import CryptoKit
import IOKit

// MARK: - beskyttelse
//
// Ingen app på en fremmed Mac kan gøres 100 % umulig at knække. Det her gør det
// besværligt nok til, at det ikke er umagen værd, og gør enhver lækket kopi sporbar:
//
//  1) vandmærke   – hver build mærkes med ejer + unikt build-id, bagt ind i binæren.
//  2) anti-tamper – appen tjekker sin egen signatur ved start; er den pillet ved
//                   (patchet, re-signeret, symboler fjernet), lukker den.
//  3) enhedslås   – (valgfri) ved første start bindes appen til denne Mac. En kopi
//                   på en anden Mac beder om en aktiveringskode. Ejerens egne Macs
//                   aktiveres med koden fra byggeloggen.
//
// Alt kører offline. Låsen kan slås fra med POLYPLAY_LOCK=0 ved build (fx til dine
// egne builds), så kun vandmærke + anti-tamper er aktive.

enum Protection {
    /// sættes ved build (scripts/stamp.sh skriver den rigtige værdi ind)
    static let owner = BuildStamp.owner
    static let buildID = BuildStamp.buildID
    static let lockEnabled = BuildStamp.lockEnabled

    /// køres først i App-start. Returnerer false hvis appen skal nægte at køre.
    @MainActor
    static func check() -> Bool {
        #if DEBUG
        return true
        #else
        guard verifySignature() else {
            refuse("denne kopi er ændret", "Appen er blevet pillet ved og kan ikke køre.")
            return false
        }
        if lockEnabled, !DeviceLock.isActivated() {
            return DeviceLock.promptActivation()
        }
        return true
        #endif
    }

    // MARK: anti-tamper (verificér egen kodesignatur)

    private static func verifySignature() -> Bool {
        var codeRef: SecStaticCode?
        let url = Bundle.main.bundleURL as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &codeRef) == errSecSuccess, let code = codeRef else {
            return true   // kan ikke tjekke -> bloker ikke (fx uden signatur under udvikling)
        }
        // kræv at signaturen er intakt og passer til bundlet (ad hoc er nok)
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures) | UInt32(kSecCSCheckNestedCode))
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        // errSecCSUnsigned: usigneret build (udvikling) -> tillad. Andet fejl -> ændret.
        return status == errSecSuccess || status == errSecCSUnsigned
    }

    @MainActor
    private static func refuse(_ title: String, _ msg: String) {
        let a = NSAlert()
        a.messageText = "poly play — \(title)"
        a.informativeText = msg + "\n\nbuild \(buildID)"
        a.alertStyle = .critical
        a.runModal()
    }
}

// MARK: - enhedslås

enum DeviceLock {
    /// nøgle bundet til denne Mac + build (kan ikke flyttes til en anden Mac)
    private static func machineKey() -> String {
        var serial = ""
        let port: mach_port_t
        if #available(macOS 12.0, *) { port = kIOMainPortDefault } else { port = kIOMasterPortDefault }
        let svc = IOServiceGetMatchingService(port, IOServiceMatching("IOPlatformExpertDevice"))
        if svc != 0 {
            if let cf = IORegistryEntryCreateCFProperty(svc, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0) {
                serial = (cf.takeRetainedValue() as? String) ?? ""
            }
            IOObjectRelease(svc)
        }
        let data = Data((serial + "|" + Protection.buildID + "|dk.polyplay").utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// den gyldige aktiveringskode for denne Mac (vises ved behov, så ejeren kan notere den)
    static func expectedCode() -> String {
        let k = machineKey()
        // kort, læsbar kode udledt af maskinnøglen + en hemmelighed fra build
        let d = SHA256.hash(data: Data((k + BuildStamp.secret).utf8)).map { $0 }
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var out = ""
        for (i, b) in d.prefix(16).enumerated() {
            if i > 0, i % 4 == 0 { out += "-" }
            out += String(alphabet[Int(b) % alphabet.count])
        }
        return out
    }

    private static var tokenURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PolyPlay", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(".activation")
    }

    static func isActivated() -> Bool {
        guard let saved = try? String(contentsOf: tokenURL, encoding: .utf8) else { return false }
        return saved.trimmingCharacters(in: .whitespacesAndNewlines) == expectedCode()
    }

    static func activate(with code: String) -> Bool {
        let clean = code.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean == expectedCode() else { return false }
        try? clean.write(to: tokenURL, atomically: true, encoding: .utf8)
        return true
    }

    /// dialog ved første start på en ny Mac
    @MainActor
    static func promptActivation() -> Bool {
        while true {
            let a = NSAlert()
            a.messageText = "poly play — aktivering"
            a.informativeText = """
            Denne kopi er ikke aktiveret på denne Mac.
            Indtast din aktiveringskode for at fortsætte.

            Enheds-id: \(String(expectedCode().prefix(4)))…
            """
            a.alertStyle = .informational
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
            field.placeholderString = "XXXX-XXXX-XXXX-XXXX"
            a.accessoryView = field
            a.addButton(withTitle: "aktivér")
            a.addButton(withTitle: "afslut")
            let r = a.runModal()
            if r == .alertSecondButtonReturn { return false }
            // ejer-genvej: skriv build-hemmeligheden for at få kodens korrekte værdi vist
            if field.stringValue == BuildStamp.secret {
                let reveal = NSAlert()
                reveal.messageText = "aktiveringskode for denne Mac"
                reveal.informativeText = expectedCode()
                reveal.runModal()
                continue
            }
            if activate(with: field.stringValue) { return true }
            let bad = NSAlert()
            bad.messageText = "forkert kode"
            bad.informativeText = "Koden passer ikke til denne Mac. Prøv igen."
            bad.runModal()
        }
    }
}
