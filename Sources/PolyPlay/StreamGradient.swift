import SwiftUI
import AppKit
import CoreImage

/// stille, flydende farveforløb til streams uden cover – fire bløde felter der glider
/// rundt i hinanden med en svag hvirvel. Hver stream får sin egen palet og bane (fast pr. stream).
enum StreamGradient {
    /// én fælles, farverig palet (som en apple-pauseskærm): magenta, orange, violet, cyan, gul, blå
    static let palettes: [[UInt32]] = [
        [0xff2d78, 0xff8a00, 0x7b2cff, 0x00c2ff, 0xffd400, 0x2b5bff]
    ]

    /// stabilt tal ud fra streamens adresse (hashValue skifter ved hver opstart)
    static func seed(_ s: String) -> UInt64 {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }

    struct Blob { var color: (Double, Double, Double); var cx, cy, sp, ph: Double }

    static func blobs(_ seed: UInt64) -> [Blob] {
        var r = SeededRandom(seed: seed)
        let pal = palettes[0]
        return pal.enumerated().map { (k, c) in
            let col = (Double((c >> 16) & 255) / 255, Double((c >> 8) & 255) / 255, Double(c & 255) / 255)
            return Blob(color: col,
                        cx: 0.2 + Double(r.next(60)) / 100, cy: 0.2 + Double(r.next(60)) / 100,
                        sp: 0.08 + Double(r.next(10)) / 100, ph: Double(r.next(628)) / 100 + Double(k))
        }
    }

    /// farverne skifter helt tilfældigt: ca. hvert 20. sekund glider alle felter over i en ny,
    /// tilfældig og mættet palet
    static let paletteSeconds = 20.0
    static func randomPalette(_ n: UInt64) -> [(Double, Double, Double)] {
        var r = SeededRandom(seed: n &* 2654435761 &+ 97)
        let base = Double(r.next(1000)) / 1000
        return (0..<6).map { k in
            // spredte, men ikke ensartede farvetoner – altid kraftige
            let h = (base + Double(k) * (0.12 + Double(r.next(8)) / 100) + Double(r.next(10)) / 100).truncatingRemainder(dividingBy: 1)
            let c = NSColor(hue: h, saturation: 0.8 + Double(r.next(20)) / 100, brightness: 0.9 + Double(r.next(10)) / 100, alpha: 1)
                .usingColorSpace(.deviceRGB) ?? .white
            return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        }
    }
    static func color(_ k: Int, _ t: Double, seed: UInt64) -> (Double, Double, Double) {
        let e = t / paletteSeconds
        let i = UInt64(max(0, floor(e)))
        var f = e - floor(e)
        f = f < 0.7 ? 0 : (f - 0.7) / 0.3            // står stille, så glider over de sidste 30 %
        f = f * f * (3 - 2 * f)
        let a = randomPalette(seed &+ i)[k % 6], b = randomPalette(seed &+ i &+ 1)[k % 6]
        return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
    }

    /// felternes position (0...1) til tiden t
    static func pos(_ b: Blob, _ t: Double) -> CGPoint {
        CGPoint(x: b.cx + 0.22 * sin(t * b.sp * 0.6 + b.ph), y: b.cy + 0.22 * cos(t * b.sp * 0.5 + b.ph * 1.3))
    }

    /// samme forløb som Core Image-billede (til visuals i fuld skærm)
    static func ciImage(seed: UInt64, t: Double, size: CGSize) -> CIImage {
        let bl = blobs(seed)
        let rect = CGRect(origin: .zero, size: size)
        let c0 = color(0, t, seed: seed)
        var img = CIImage(color: CIColor(red: c0.0, green: c0.1, blue: c0.2)).cropped(to: rect)
        let R = max(size.width, size.height)
        for (k, b) in bl.enumerated() {
            let p = pos(b, t)
            let cc = color(k, t, seed: seed)
            let c = CIColor(red: cc.0, green: cc.1, blue: cc.2)
            let g = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: p.x * size.width, y: (1 - p.y) * size.height),
                "inputRadius0": 0, "inputRadius1": R * 0.55,
                "inputColor0": c, "inputColor1": CIColor(red: cc.0, green: cc.1, blue: cc.2, alpha: 0)
            ])?.outputImage
            if let g { img = g.cropped(to: rect).composited(over: img) }
        }
        return img
            .applyingFilter("CITwirlDistortion", parameters: [
                kCIInputCenterKey: CIVector(x: size.width / 2, y: size.height / 2),
                kCIInputRadiusKey: R * 0.55, kCIInputAngleKey: 0.9 * sin(t * 0.11)])
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(R) * 0.03)
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.5])
            .cropped(to: rect)
    }
}

/// coveret for en stream uden billede: forløbet tegnes ~15 gange i sekundet (let for CPU'en)
struct StreamGradientView: View {
    var key: String
    var body: some View {
        let sd = StreamGradient.seed(key)
        let bl = StreamGradient.blobs(sd)
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * 2
            Canvas { ctx, size in
                let c0 = StreamGradient.color(0, t, seed: sd)
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: c0.0, green: c0.1, blue: c0.2)))
                let R = max(size.width, size.height)
                for (k, b) in bl.enumerated() {
                    let p = StreamGradient.pos(b, t)
                    let c = CGPoint(x: p.x * size.width, y: p.y * size.height)
                    let cc = StreamGradient.color(k, t, seed: sd)
                    let col = Color(red: cc.0, green: cc.1, blue: cc.2)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - R * 0.55, y: c.y - R * 0.55, width: R * 1.1, height: R * 1.1)),
                             with: .radialGradient(Gradient(colors: [col, col.opacity(0)]), center: c,
                                                   startRadius: 0, endRadius: R * 0.55))
                }
            }
            // svag hvirvel: hele forløbet drejer meget langsomt frem og tilbage
            .rotationEffect(.degrees(14 * sin(t * 0.11)))
            .scaleEffect(1.35)
            .blur(radius: 6)
            .saturation(1.5)
        }
        .clipped()
        .drawingGroup()
    }
}
