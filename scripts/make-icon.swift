// Generates the ChargeGarden app icon: a cream leaf with a negative-space
// lightning bolt on a garden-green squircle, rendered at every iconset size.
// Artwork is full-bleed because macOS 26 scales legacy icons by their alpha
// bounds for the Liquid Glass treatment.
// Usage: swift scripts/make-icon.swift <output-iconset-dir> <preview-png-path>
import AppKit

struct IconSpec {
    let pixels: Int
    // Content grows slightly bolder at small sizes.
    var leafScale: CGFloat { pixels <= 32 ? 0.64 : pixels <= 128 ? 0.60 : 0.57 }
    var boltScale: CGFloat { pixels <= 32 ? 1.30 : 1.0 }
    var veinWidth: CGFloat { pixels <= 64 ? 0 : 0.016 } // fraction of leaf height; 0 = skip
}

func superellipsePath(in rect: CGRect, exponent: CGFloat = 4.6, steps: Int = 240) -> CGPath {
    // macOS continuous-corner approximation: superellipse |x/a|^n + |y/b|^n = 1.
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let cx = rect.midX, cy = rect.midY
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * pow(abs(c), 2 / exponent) * (c < 0 ? -1 : 1)
        let y = cy + b * pow(abs(s), 2 / exponent) * (s < 0 ? -1 : 1)
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

// MARK: - Procedural leaf

// Spine of the leaf in unit space (y-up): quadratic bezier curving gently right.
private func spinePoint(_ t: CGFloat) -> CGPoint {
    let b = CGPoint(x: 0.46, y: 0.0), c = CGPoint(x: 0.44, y: 0.52), tip = CGPoint(x: 0.60, y: 1.0)
    let u = 1 - t
    return CGPoint(x: u*u*b.x + 2*u*t*c.x + t*t*tip.x,
                   y: u*u*b.y + 2*u*t*c.y + t*t*tip.y)
}

private func spineTangent(_ t: CGFloat) -> CGVector {
    let d: CGFloat = 0.001
    let p1 = spinePoint(max(0, t - d)), p2 = spinePoint(min(1, t + d))
    let dx = p2.x - p1.x, dy = p2.y - p1.y
    let len = max(1e-6, hypot(dx, dy))
    return CGVector(dx: dx / len, dy: dy / len)
}

// Width profile: zero at both ends, fullest below the middle like a real leaf.
private func leafWidth(_ t: CGFloat) -> CGFloat {
    let peak = sin(.pi * pow(t, 0.62))
    return 0.52 * pow(max(0, peak), 0.85)
}

// Leaf outline: spine offset perpendicular by the width profile on both sides.
func leafOutline(samples: Int = 72) -> CGPath {
    let path = CGMutablePath()
    var left: [CGPoint] = [], right: [CGPoint] = []
    for i in 0...samples {
        let t = CGFloat(i) / CGFloat(samples)
        let p = spinePoint(t), tan = spineTangent(t)
        let n = CGVector(dx: -tan.dy, dy: tan.dx)
        let w = leafWidth(t) / 2
        left.append(CGPoint(x: p.x + n.dx * w, y: p.y + n.dy * w))
        right.append(CGPoint(x: p.x - n.dx * w, y: p.y - n.dy * w))
    }
    path.move(to: left[0])
    for p in left.dropFirst() { path.addLine(to: p) }
    for p in right.reversed() { path.addLine(to: p) }
    path.closeSubpath()
    return path
}

// One half of the leaf, split along the spine: used for fold shading.
// side > 0 selects the +normal half, side < 0 the -normal half.
func leafHalf(side: CGFloat, samples: Int = 72) -> CGPath {
    let path = CGMutablePath()
    var spine: [CGPoint] = [], edge: [CGPoint] = []
    for i in 0...samples {
        let t = CGFloat(i) / CGFloat(samples)
        let p = spinePoint(t), tan = spineTangent(t)
        let n = CGVector(dx: -tan.dy, dy: tan.dx)
        let w = leafWidth(t) / 2 * side
        spine.append(p)
        edge.append(CGPoint(x: p.x + n.dx * w, y: p.y + n.dy * w))
    }
    path.move(to: spine[0])
    for p in spine.dropFirst() { path.addLine(to: p) }
    for p in edge.reversed() { path.addLine(to: p) }
    path.closeSubpath()
    return path
}

// Stem: a small tapered curve extending past the leaf base.
func stemPath() -> CGPath {
    let path = CGMutablePath()
    let base = spinePoint(0)
    let tan = spineTangent(0)
    // Extend opposite the spine direction, slightly curved.
    let end = CGPoint(x: base.x - tan.dx * 0.13 + 0.015, y: base.y - tan.dy * 0.13)
    let ctrl = CGPoint(x: base.x - tan.dx * 0.08, y: base.y - tan.dy * 0.08)
    let w1: CGFloat = 0.030, w2: CGFloat = 0.012
    let n = CGVector(dx: -tan.dy, dy: tan.dx)
    path.move(to: CGPoint(x: base.x + n.dx * w1, y: base.y + n.dy * w1))
    path.addQuadCurve(to: CGPoint(x: end.x + n.dx * w2, y: end.y + n.dy * w2),
                      control: CGPoint(x: ctrl.x + n.dx * w1, y: ctrl.y + n.dy * w1))
    path.addLine(to: CGPoint(x: end.x - n.dx * w2, y: end.y - n.dy * w2))
    path.addQuadCurve(to: CGPoint(x: base.x - n.dx * w1, y: base.y - n.dy * w1),
                      control: CGPoint(x: ctrl.x - n.dx * w1, y: ctrl.y - n.dy * w1))
    path.closeSubpath()
    return path
}

// The vein follows the spine through most of the leaf.
func veinPath() -> CGPath {
    let path = CGMutablePath()
    let samples = 40
    for i in 0...samples {
        let t = 0.06 + (0.94 - 0.06) * CGFloat(i) / CGFloat(samples)
        let p = spinePoint(t)
        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    return path
}

// Renders an SF Symbol into a transparent bitmap cropped to its tight alpha bounds.
func tightSymbolBitmap(_ name: String, canvas: Int = 512) -> CGImage? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
    let config = NSImage.SymbolConfiguration(pointSize: CGFloat(canvas) * 0.72, weight: .bold)
    guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
    let s = CGFloat(canvas)
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    sym.draw(in: CGRect(x: 0, y: 0, width: s, height: s))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.bitmapData else { return nil }
    let bpr = rep.bytesPerRow
    var minX = canvas, maxX = -1, minY = canvas, maxY = -1
    for y in 0..<canvas {
        for x in 0..<canvas {
            if data[y * bpr + x * 4 + 3] > 8 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }
    guard maxX >= minX, maxY >= minY, let full = rep.cgImage else { return nil }
    let crop = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    return full.cropping(to: crop)
}

func render(spec: IconSpec) -> NSBitmapImageRep? {
    let size = spec.pixels
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
    let s = CGFloat(size)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // --- Squircle tile, full-bleed -------------------------------------------
    let tile = CGRect(x: 0, y: 0, width: s, height: s)
    let tilePath = superellipsePath(in: tile.insetBy(dx: s * 0.004, dy: s * 0.004))

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(calibratedRed: 0.463, green: 0.847, blue: 0.451, alpha: 1).cgColor, // fresh leaf green
        NSColor(calibratedRed: 0.227, green: 0.671, blue: 0.345, alpha: 1).cgColor, // mid garden green
        NSColor(calibratedRed: 0.078, green: 0.427, blue: 0.224, alpha: 1).cgColor, // deep forest green
    ] as CFArray, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(gradient,
                           start: CGPoint(x: tile.minX + tile.width * 0.15, y: tile.maxY),
                           end: CGPoint(x: tile.maxX - tile.width * 0.10, y: tile.minY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // Focal glow behind the leaf: light pools in the upper-center of the tile.
    if let bloom = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor.white.withAlphaComponent(0.16).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor,
    ] as CFArray, locations: [0, 1]) {
        ctx.saveGState()
        ctx.translateBy(x: tile.midX, y: tile.midY + tile.height * 0.16)
        ctx.scaleBy(x: tile.width * 0.46, y: tile.height * 0.40)
        ctx.translateBy(x: -0.5, y: -0.5)
        ctx.drawRadialGradient(bloom,
                               startCenter: CGPoint(x: 0.5, y: 0.5), startRadius: 0,
                               endCenter: CGPoint(x: 0.5, y: 0.5), endRadius: 0.72,
                               options: [])
        ctx.restoreGState()
    }

    // Gentle vignette for depth.
    if let vig = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor.black.withAlphaComponent(0.0).cgColor,
        NSColor.black.withAlphaComponent(0.14).cgColor,
    ] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(vig,
                               startCenter: CGPoint(x: tile.midX, y: tile.midY), startRadius: tile.width * 0.42,
                               endCenter: CGPoint(x: tile.midX, y: tile.midY), endRadius: tile.width * 0.78,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    // --- Leaf ----------------------------------------------------------------
    let leafH = tile.height * spec.leafScale
    ctx.saveGState()
    // Center slightly above geometric center, tilted stem lower-left, tip upper-right.
    ctx.translateBy(x: tile.midX + tile.width * 0.022, y: tile.midY + tile.height * 0.014)
    ctx.rotate(by: -.pi / 4.6) // ~ -39 degrees
    // Leaf-local space: origin at leaf center, leaf extends vertically ~leafH.
    // The procedural leaf is authored in a unit box, so scale it into place.
    let leafTransform = CGAffineTransform(translationX: -leafH * 0.5, y: -leafH * 0.5)
        .scaledBy(x: leafH, y: leafH)
    var lt = leafTransform
    let leaf = CGMutablePath()
    leaf.addPath(leafOutline(), transform: lt)
    let stem = CGMutablePath()
    stem.addPath(stemPath(), transform: lt)
    let vein = CGMutablePath()
    vein.addPath(veinPath(), transform: lt)
    let foldShade = CGMutablePath()
    foldShade.addPath(leafHalf(side: 1), transform: lt)
    let foldLight = CGMutablePath()
    foldLight.addPath(leafHalf(side: -1), transform: lt)

    // Depth shadow cast by the leaf onto the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: s * 0.005, height: -s * 0.011), blur: s * 0.016,
                  color: NSColor.black.withAlphaComponent(0.26).cgColor)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.addPath(leaf)
    ctx.fillPath()
    ctx.restoreGState()

    // Leaf body: clip to leaf+stem, paint a cream gradient with depth variation.
    ctx.saveGState()
    ctx.addPath(leaf)
    ctx.addPath(stem)
    ctx.clip()
    let leafGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.949, green: 0.996, blue: 0.937, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.812, green: 0.945, blue: 0.796, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(leafGradient,
                           start: CGPoint(x: 0, y: leafH * 0.5),
                           end: CGPoint(x: 0, y: -leafH * 0.5),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // Fold: one face of the leaf catches light, the other falls into soft shade,
    // split exactly along the vein.
    ctx.saveGState()
    ctx.addPath(foldShade)
    ctx.clip()
    ctx.setFillColor(NSColor(calibratedRed: 0.13, green: 0.52, blue: 0.27, alpha: 0.13).cgColor)
    ctx.fill(CGRect(x: -leafH * 0.6, y: -leafH * 0.6, width: leafH * 1.2, height: leafH * 1.2))
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(foldLight)
    ctx.clip()
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.30).cgColor)
    ctx.fill(CGRect(x: -leafH * 0.6, y: -leafH * 0.6, width: leafH * 1.2, height: leafH * 1.2))
    ctx.restoreGState()

    // Center vein: a soft translucent green line. Drawn before the bolt knockout,
    // so the hole interrupts it naturally.
    if spec.veinWidth > 0 {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(calibratedRed: 0.13, green: 0.48, blue: 0.25, alpha: 0.22).cgColor)
        ctx.setLineWidth(max(1.0, leafH * spec.veinWidth))
        ctx.setLineCap(.round)
        ctx.addPath(vein)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Bolt carved into the leaf: clip with the glyph mask, paint solid green.
    if let boltImg = tightSymbolBitmap("bolt.fill") {
        let aspect = CGFloat(boltImg.width) / CGFloat(boltImg.height)
        let boltH = leafH * 0.44 * spec.boltScale
        let boltW = boltH * aspect
        // Upright in canvas space: undo the leaf tilt, then rotate a little extra
        // against it for visual tension.
        ctx.rotate(by: .pi / 4.6 + .pi / 10.0)
        let boltRect = CGRect(x: -boltW / 2 + leafH * 0.008, y: -boltH / 2 - leafH * 0.004,
                              width: boltW, height: boltH)
        // Solid deep-green bolt: a knockout to transparency would wash out to
        // white-on-cream over light Finder backgrounds and light glass tiles.
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.clip(to: boltRect, mask: boltImg)
        let boltGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(calibratedRed: 0.094, green: 0.478, blue: 0.251, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.047, green: 0.325, blue: 0.173, alpha: 1).cgColor,
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(boltGradient,
                               start: CGPoint(x: boltRect.midX, y: boltRect.maxY),
                               end: CGPoint(x: boltRect.midX, y: boltRect.minY),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
        ctx.rotate(by: -(.pi / 4.6 + .pi / 10.0))
    }
    ctx.restoreGState() // unclip leaf/stem
    ctx.restoreGState() // unrotate/uncenter leaf space
    ctx.restoreGState() // unclip tile
    return rep
}

// MARK: - Driver
guard CommandLine.arguments.count >= 3 else {
    FileHandle.standardError.write("usage: swift make-icon.swift <iconset-dir> <preview.png>\n".data(using: .utf8)!)
    exit(2)
}
let iconsetDir = CommandLine.arguments[1]
let previewPath = CommandLine.arguments[2]
try? FileManager.default.removeItem(atPath: iconsetDir)
try FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]
for (name, px) in entries {
    guard let rep = render(spec: IconSpec(pixels: px)),
          let png = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write("render failed at \(px)\n".data(using: .utf8)!)
        exit(1)
    }
    try png.write(to: URL(fileURLWithPath: iconsetDir).appendingPathComponent(name))
}
if let rep = render(spec: IconSpec(pixels: 1024)),
   let png = rep.representation(using: .png, properties: [:]) {
    try png.write(to: URL(fileURLWithPath: previewPath))
}
print("iconset written to \(iconsetDir)")
