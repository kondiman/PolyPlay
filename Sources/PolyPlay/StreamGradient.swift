import SwiftUI
import CoreImage

/// stille, flydende farveforløb til streams uden cover – fire bløde felter der glider
/// rundt i hinanden med en svag hvirvel. Hver stream får sin egen palet og bane (fast pr. stream).
enum StreamGradient {
    static let palettes: [[UInt32]] = [
        [0x1b2a6b, 0x5b3fa8, 0xd16aa8, 0xf3b39a],   // aften
        [0x0d4a5c, 0x1f7fa6, 0x4b5fd1, 0x9fe0d0],   // hav
        [0x6a1f3a, 0xc2456a, 0xf08a4b, 0xf6d38a],   // solnedgang
        [0x23262d, 0x4a5568, 0x8ea3c4, 0xd9dee8]    // grafit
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
        let pal = palettes[Int(seed % UInt64(palettes.count))]
        return pal.map { c in
            let col = (Double((c >> 16) & 255) / 255, Double((c >> 8) & 255) / 255, Double(c & 255) / 255)
            return Blob(color: col,
                        cx: 0.2 + Double(r.next(60)) / 100, cy: 0.2 + Double(r.next(60)) / 100,
                        sp: 0.08 + Double(r.next(10)) / 100, ph: Double(r.next(628)) / 100)
        }
    }

    /// felternes position (0...1) til tiden t
    static func pos(_ b: Blob, _ t: Double) -> CGPoint {
        CGPoint(x: b.cx + 0.22 * sin(t * b.sp * 0.6 + b.ph), y: b.cy + 0.22 * cos(t * b.sp * 0.5 + b.ph * 1.3))
    }

    /// samme forløb som Core Image-billede (til visuals i fuld skærm)
    static func ciImage(seed: UInt64, t: Double, size: CGSize) -> CIImage {
        let bl = blobs(seed)
        let rect = CGRect(origin: .zero, size: size)
        let avg = bl.reduce((0.0, 0.0, 0.0)) { ($0.0 + $1.color.0 / 4, $0.1 + $1.color.1 / 4, $0.2 + $1.color.2 / 4) }
        var img = CIImage(color: CIColor(red: avg.0, green: avg.1, blue: avg.2)).cropped(to: rect)
        let R = max(size.width, size.height)
        for b in bl {
            let p = pos(b, t)
            let c = CIColor(red: b.color.0, green: b.color.1, blue: b.color.2)
            let g = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: p.x * size.width, y: (1 - p.y) * size.height),
                "inputRadius0": 0, "inputRadius1": R * 0.42,
                "inputColor0": c, "inputColor1": CIColor(red: b.color.0, green: b.color.1, blue: b.color.2, alpha: 0)
            ])?.outputImage
            if let g { img = g.cropped(to: rect).composited(over: img) }
        }
        return img
            .applyingFilter("CITwirlDistortion", parameters: [
                kCIInputCenterKey: CIVector(x: size.width / 2, y: size.height / 2),
                kCIInputRadiusKey: R * 0.55, kCIInputAngleKey: 0.9 * sin(t * 0.11)])
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(R) * 0.03)
            .cropped(to: rect)
    }
}

/// coveret for en stream uden billede: forløbet tegnes ~15 gange i sekundet (let for CPU'en)
struct StreamGradientView: View {
    var key: String
    var body: some View {
        let bl = StreamGradient.blobs(StreamGradient.seed(key))
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * 2
            Canvas { ctx, size in
                let avg = bl.reduce((0.0, 0.0, 0.0)) { ($0.0 + $1.color.0 / 4, $0.1 + $1.color.1 / 4, $0.2 + $1.color.2 / 4) }
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: avg.0, green: avg.1, blue: avg.2)))
                let R = max(size.width, size.height)
                for b in bl {
                    let p = StreamGradient.pos(b, t)
                    let c = CGPoint(x: p.x * size.width, y: p.y * size.height)
                    let col = Color(red: b.color.0, green: b.color.1, blue: b.color.2)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - R * 0.42, y: c.y - R * 0.42, width: R * 0.84, height: R * 0.84)),
                             with: .radialGradient(Gradient(colors: [col, col.opacity(0)]), center: c,
                                                   startRadius: 0, endRadius: R * 0.42))
                }
            }
            // svag hvirvel: hele forløbet drejer meget langsomt frem og tilbage
            .rotationEffect(.degrees(14 * sin(t * 0.11)))
            .scaleEffect(1.35)
            .blur(radius: 6)
        }
        .clipped()
        .drawingGroup()
    }
}
