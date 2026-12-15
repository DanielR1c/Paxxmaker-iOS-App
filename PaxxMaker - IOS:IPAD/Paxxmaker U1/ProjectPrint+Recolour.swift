import UIKit

/// The project's plate picture shows the author's colours (e.g. a Space
/// model's). PaxxMaker slices with the filaments in the heads, so the picture
/// is repainted: every pixel of a project colour gets the colour it is really
/// printed in, its light and shade kept. The printer's display gets the same
/// picture.
nonisolated enum ThumbRecolour {
    private struct RGB { var r, g, b: Double }

    private static func rgb(_ hex: String) -> RGB? {
        let h = hex.replacingOccurrences(of: "#", with: "")
        guard h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) else { return nil }
        return RGB(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    private static func lum(_ c: RGB) -> Double { 0.299 * c.r + 0.587 * c.g + 0.114 * c.b }

    /// `from[i]` (the project's colour) → `to[i]` (the colour it is printed in).
    /// Returns nil when nothing changes.
    static func apply(_ image: UIImage, from: [String], to: [String]) -> UIImage? {
        var pairs: [(src: RGB, dst: RGB, changes: Bool)] = []
        for (i, f) in from.enumerated() {
            guard let s = rgb(f), let t = rgb(i < to.count ? to[i] : f) else { continue }
            let same = abs(s.r - t.r) + abs(s.g - t.g) + abs(s.b - t.b) < 0.02
            pairs.append((s, t, !same))
        }
        guard pairs.contains(where: { $0.changes }), let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = ctx.data else { return nil }
        let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)

        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.05 else { continue }
            let p = RGB(r: Double(px[i]) / 255 / a, g: Double(px[i + 1]) / 255 / a, b: Double(px[i + 2]) / 255 / a)
            // The project colour this pixel is a lit or shaded version of.
            // A dark grey can be a lit black or a shaded white: dark project
            // colours take the dark, colourless pixels (up to a brightness
            // limit), light ones may only darken to about half.
            let pl = lum(p)
            let chroma = max(p.r, p.g, p.b) - min(p.r, p.g, p.b)
            var best = -1, bestErr = Double.infinity, bestLight = 1.0
            for (k, pr) in pairs.enumerated() {
                let s = pr.src
                if lum(s) < 0.15 {
                    guard pl <= 0.42 else { continue }
                    let err = chroma * chroma + (pl - lum(s)) * (pl - lum(s)) * 0.1
                    if err < bestErr { bestErr = err; best = k; bestLight = 0.45 + 1.3 * pl }
                } else {
                    let ss = s.r * s.r + s.g * s.g + s.b * s.b
                    let light = min(1.4, max(0.45, (p.r * s.r + p.g * s.g + p.b * s.b) / ss))
                    let dr = p.r - s.r * light, dg = p.g - s.g * light, db = p.b - s.b * light
                    let err = dr * dr + dg * dg + db * db
                    if err < bestErr { bestErr = err; best = k; bestLight = light }
                }
            }
            // Background, plate and anything not clearly a project colour stay.
            guard best >= 0, bestErr < 0.02, pairs[best].changes else { continue }
            let t = pairs[best].dst
            let light = bestLight
            func out(_ v: Double) -> UInt8 { UInt8(max(0, min(1, v * light)) * a * 255) }
            px[i] = out(t.r); px[i + 1] = out(t.g); px[i + 2] = out(t.b)
        }
        guard let made = ctx.makeImage() else { return nil }
        return UIImage(cgImage: made, scale: image.scale, orientation: image.imageOrientation)
    }
}
