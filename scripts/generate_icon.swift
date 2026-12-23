import AppKit
import CoreGraphics

// Glass-style app icon: translucent bubbles over a deep, vivid gradient squircle.

let outDir = CommandLine.arguments[1]
let iconsetURL = URL(fileURLWithPath: outDir)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
}

func superellipse(_ rect: CGRect, n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = rect.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

/// Speech bubble: rounded rect plus a small tail on the bottom-left or bottom-right.
func bubblePath(_ r: CGRect, radius: CGFloat, tailLeft: Bool) -> CGPath {
    let p = CGMutablePath()
    p.addRoundedRect(in: r, cornerWidth: radius, cornerHeight: radius)
    let tail = CGMutablePath()
    let baseY = r.minY + 6
    if tailLeft {
        tail.move(to: CGPoint(x: r.minX + radius * 0.55, y: baseY))
        tail.addLine(to: CGPoint(x: r.minX + radius * 0.35, y: r.minY - 52))
        tail.addLine(to: CGPoint(x: r.minX + radius * 1.55, y: baseY))
    } else {
        tail.move(to: CGPoint(x: r.maxX - radius * 0.55, y: baseY))
        tail.addLine(to: CGPoint(x: r.maxX - radius * 0.35, y: r.minY - 52))
        tail.addLine(to: CGPoint(x: r.maxX - radius * 1.55, y: baseY))
    }
    tail.closeSubpath()
    return p.union(tail, using: .winding)
}

func drawGlyph(_ text: String, center: CGPoint, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, rounded: Bool, in ctx: CGContext) {
    var font = NSFont.systemFont(ofSize: size, weight: weight)
    if rounded, let d = font.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { font = f }
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(white: 1, alpha: alpha)
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let sz = str.size()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(10, 20, 90, 0.45))
    NSGraphicsContext.saveGraphicsState()
    str.draw(at: CGPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2))
    NSGraphicsContext.restoreGraphicsState()
    ctx.restoreGState()
}

func drawGlassBubble(_ path: CGPath, bounds: CGRect, in ctx: CGContext, strength: CGFloat) {
    // Drop shadow (soft, below)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 40, color: color(8, 14, 80, 0.55))
    ctx.addPath(path)
    ctx.setFillColor(color(255, 255, 255, 0.10))
    ctx.fillPath()
    ctx.restoreGState()

    // Glass body
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(255, 255, 255, 0.62 * strength), color(255, 255, 255, 0.20 * strength), color(200, 225, 255, 0.28 * strength)], [0, 0.55, 1]),
        start: CGPoint(x: bounds.minX, y: bounds.maxY),
        end: CGPoint(x: bounds.maxX, y: bounds.minY),
        options: []
    )
    // Inner top-left glow
    ctx.drawRadialGradient(
        gradient([color(255, 255, 255, 0.55 * strength), color(255, 255, 255, 0)]),
        startCenter: CGPoint(x: bounds.minX + bounds.width * 0.25, y: bounds.maxY - bounds.height * 0.1),
        startRadius: 0,
        endCenter: CGPoint(x: bounds.minX + bounds.width * 0.25, y: bounds.maxY - bounds.height * 0.1),
        endRadius: bounds.width * 0.7,
        options: []
    )
    ctx.restoreGState()

    // Specular rim
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(5)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(255, 255, 255, 0.95), color(255, 255, 255, 0.10), color(180, 220, 255, 0.55)], [0, 0.5, 1]),
        start: CGPoint(x: bounds.minX, y: bounds.maxY),
        end: CGPoint(x: bounds.maxX, y: bounds.minY),
        options: []
    )
    ctx.restoreGState()
}

func renderIcon(pixels: Int) -> Data? {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    guard let nsctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsctx
    let ctx = nsctx.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    ctx.interpolationQuality = .high

    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = superellipse(body)

    // Icon drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0, 0, 30, 0.5))
    ctx.addPath(bodyPath)
    ctx.setFillColor(color(20, 30, 110))
    ctx.fillPath()
    ctx.restoreGState()

    // Background
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(86, 124, 255), color(52, 70, 232), color(26, 28, 150)], [0, 0.5, 1]),
        start: CGPoint(x: body.minX + 120, y: body.maxY),
        end: CGPoint(x: body.maxX - 120, y: body.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    // Cyan glow top-left
    ctx.drawRadialGradient(
        gradient([color(70, 230, 255, 0.75), color(70, 230, 255, 0)]),
        startCenter: CGPoint(x: 260, y: 820), startRadius: 0,
        endCenter: CGPoint(x: 260, y: 820), endRadius: 520, options: []
    )
    // Magenta glow bottom-right
    ctx.drawRadialGradient(
        gradient([color(255, 88, 190, 0.70), color(255, 88, 190, 0)]),
        startCenter: CGPoint(x: 800, y: 210), startRadius: 0,
        endCenter: CGPoint(x: 800, y: 210), endRadius: 540, options: []
    )
    ctx.restoreGState()

    // Bubbles
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()

    let backRect = CGRect(x: 198, y: 452, width: 400, height: 318)
    let backPath = bubblePath(backRect, radius: 112, tailLeft: true)
    drawGlassBubble(backPath, bounds: backRect, in: ctx, strength: 0.9)
    drawGlyph("A", center: CGPoint(x: backRect.midX, y: backRect.midY - 4), size: 214, weight: .heavy, alpha: 0.95, rounded: true, in: ctx)

    let frontRect = CGRect(x: 396, y: 244, width: 430, height: 336)
    let frontPath = bubblePath(frontRect, radius: 118, tailLeft: false)
    drawGlassBubble(frontPath, bounds: frontRect, in: ctx, strength: 1.0)
    drawGlyph("文", center: CGPoint(x: frontRect.midX, y: frontRect.midY - 4), size: 216, weight: .bold, alpha: 0.98, rounded: false, in: ctx)
    ctx.restoreGState()

    // Top gloss
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(255, 255, 255, 0.34), color(255, 255, 255, 0.0)]),
        start: CGPoint(x: 0, y: body.maxY),
        end: CGPoint(x: 0, y: body.maxY - 330),
        options: []
    )
    ctx.restoreGState()

    // Edge rim light
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setLineWidth(6)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([color(255, 255, 255, 0.75), color(255, 255, 255, 0.05), color(255, 255, 255, 0.28)], [0, 0.55, 1]),
        start: CGPoint(x: body.minX, y: body.maxY),
        end: CGPoint(x: body.maxX, y: body.minY),
        options: []
    )
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (px, name) in sizes {
    if let data = renderIcon(pixels: px) {
        try data.write(to: iconsetURL.appendingPathComponent(name))
    }
}
