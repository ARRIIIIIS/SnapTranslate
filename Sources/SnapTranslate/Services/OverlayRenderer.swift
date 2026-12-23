import AppKit
import CoreGraphics
import CoreImage

/// Precomputed per-screenshot styling & blur cache so line-by-line streaming renders in < 5ms per frame.
final class PreparedOverlayCanvas {
    fileprivate struct BlockMeta {
        let box: CGRect
        let lineCount: Int
        let bg: NSColor
        let fg: NSColor
        let isComplexBackdrop: Bool
        let maxAvailableHeight: CGFloat
        let floorY: CGFloat
    }

    private let image: CGImage
    private let blocks: [OCRBlock]
    private let metas: [BlockMeta]
    private let blurredBackdrop: CGImage?
    private let scale: CGFloat

    fileprivate init(
        image: CGImage,
        blocks: [OCRBlock],
        metas: [BlockMeta],
        blurredBackdrop: CGImage?,
        scale: CGFloat
    ) {
        self.image = image
        self.blocks = blocks
        self.metas = metas
        self.blurredBackdrop = blurredBackdrop
        self.scale = scale
    }

    func render(translations: [String]) -> NSImage? {
        let w = image.width
        let h = image.height
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
        )?.retagging(with: .sRGB),
        let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }

        let W = CGFloat(w)
        let H = CGFloat(h)
        let fullBounds = CGRect(x: 0, y: 0, width: W, height: H)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.draw(image, in: fullBounds)

        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.lineHeightMultiple = 1.05

        for (idx, block) in blocks.enumerated() {
            guard idx < translations.count, idx < metas.count else { break }
            let translated = translations[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            if translated.isEmpty || translated == block.text { continue }

            let meta = metas[idx]
            let box = meta.box
            let multi = meta.lineCount > 1
            let lineH = box.height / CGFloat(meta.lineCount)

            let maxWidth = multi ? box.width : max(box.width, min(box.width * 1.65, W - box.minX - 4))
            let minFont = max(lineH * 0.38, 9)
            var fontSize = max(lineH * 0.78, minFont)
            var attrs: [NSAttributedString.Key: Any] = [:]
            var bounding = CGRect.zero
            let targetHeight = min(multi ? box.height * 1.10 : box.height * 1.22, meta.maxAvailableHeight)

            while true {
                attrs = [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                    .foregroundColor: meta.fg,
                    .paragraphStyle: para
                ]
                bounding = (translated as NSString).boundingRect(
                    with: NSSize(width: maxWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin],
                    attributes: attrs
                )
                if bounding.height <= targetHeight || fontSize <= minFont { break }
                fontSize = max(minFont, fontSize * 0.93)
            }

            let textHeight = ceil(bounding.height)
            var textY = multi ? box.maxY - textHeight : box.midY - textHeight / 2
            if textY < meta.floorY {
                textY = max(2, min(box.minY, meta.floorY))
            }

            let textRect = CGRect(
                x: box.minX,
                y: textY,
                width: min(ceil(bounding.width) + 2, maxWidth + 2),
                height: textHeight
            )

            let fillRect = box.union(textRect)
                .insetBy(dx: -3, dy: -2)
                .intersection(fullBounds)

            if meta.isComplexBackdrop, let blurImg = blurredBackdrop {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: fillRect, xRadius: 5, yRadius: 5).addClip()
                ctx.cgContext.draw(blurImg, in: fullBounds)
                meta.bg.withAlphaComponent(0.46).setFill()
                fillRect.fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                meta.bg.setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: 3, yRadius: 3).fill()
            }

            (translated as NSString).draw(
                with: textRect,
                options: [.usesLineFragmentOrigin],
                attributes: attrs
            )
        }

        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: NSSize(width: W / scale, height: H / scale))
        img.addRepresentation(rep)
        return img
    }
}

enum OverlayRenderer {

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private struct Pixels {
        let w: Int
        let h: Int
        var data: [UInt8]

        init?(_ image: CGImage) {
            w = image.width
            h = image.height
            data = [UInt8](repeating: 0, count: w * h * 4)
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let ok: Bool = data.withUnsafeMutableBytes { ptr in
                guard let ctx = CGContext(
                    data: ptr.baseAddress,
                    width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            if !ok { return nil }
        }

        func rgb(_ x: Int, _ yTop: Int) -> (Double, Double, Double) {
            let cx = min(max(x, 0), w - 1)
            let cy = min(max(yTop, 0), h - 1)
            let i = (cy * w + cx) * 4
            return (Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
        }
    }

    static func prepare(image: CGImage, blocks: [OCRBlock], scale: CGFloat) -> PreparedOverlayCanvas? {
        guard let pixels = Pixels(image) else { return nil }
        let W = CGFloat(image.width)
        let H = CGFloat(image.height)

        let pixelBoxes: [CGRect] = blocks.map { b in
            CGRect(x: b.box.minX * W, y: b.box.minY * H, width: b.box.width * W, height: b.box.height * H)
        }

        var metas: [PreparedOverlayCanvas.BlockMeta] = []
        metas.reserveCapacity(blocks.count)
        var anyComplex = false

        for (idx, block) in blocks.enumerated() {
            let box = pixelBoxes[idx].insetBy(dx: -1, dy: -1)
            let lineH = box.height / CGFloat(block.lineCount)
            let (bg, fg, isComplex) = sampleStyle(for: box, pixels: pixels)
            if isComplex { anyComplex = true }

            var floorY: CGFloat = 2
            for j in (idx + 1)..<pixelBoxes.count {
                let other = pixelBoxes[j]
                guard other.maxY <= box.minY + lineH * 0.4 else { continue }
                let overlapX = min(box.maxX, other.maxX) - max(box.minX, other.minX)
                if overlapX > 4 {
                    floorY = max(floorY, other.maxY + 3)
                }
            }
            let maxAvailable = max(box.height * 0.92, box.maxY - floorY)
            metas.append(.init(
                box: box,
                lineCount: block.lineCount,
                bg: bg,
                fg: fg,
                isComplexBackdrop: isComplex,
                maxAvailableHeight: maxAvailable,
                floorY: floorY
            ))
        }

        var blurred: CGImage?
        if anyComplex {
            let ci = CIImage(cgImage: image)
            let radius = max(14.0, Double(min(W, H)) * 0.02)
            let out = ci.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius]).cropped(to: ci.extent)
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            blurred = ciContext.createCGImage(out, from: ci.extent, format: .RGBA8, colorSpace: space)
        }

        return PreparedOverlayCanvas(image: image, blocks: blocks, metas: metas, blurredBackdrop: blurred, scale: scale)
    }

    static func render(
        image: CGImage,
        blocks: [OCRBlock],
        translations: [String],
        scale: CGFloat
    ) -> NSImage? {
        prepare(image: image, blocks: blocks, scale: scale)?.render(translations: translations)
    }

    private static func sampleStyle(for box: CGRect, pixels: Pixels) -> (NSColor, NSColor, Bool) {
        let h = pixels.h
        let x0 = Int(box.minX.rounded(.down))
        let x1 = Int(box.maxX.rounded(.up))
        let top = h - Int(box.maxY.rounded(.up))
        let bottom = h - Int(box.minY.rounded(.down))

        var rs: [Double] = [], gs: [Double] = [], bs: [Double] = []
        func add(_ x: Int, _ y: Int) {
            let p = pixels.rgb(x, y)
            rs.append(p.0); gs.append(p.1); bs.append(p.2)
        }

        let stepX = max(1, (x1 - x0) / 40)
        var x = x0
        while x <= x1 {
            add(x, top - 2); add(x, bottom + 2)
            x += stepX
        }
        let stepY = max(1, (bottom - top) / 12)
        var y = top
        while y <= bottom {
            add(x0 - 2, y); add(x1 + 2, y)
            y += stepY
        }

        func median(_ a: [Double]) -> Double {
            let s = a.sorted()
            return s.isEmpty ? 255 : s[s.count / 2]
        }
        let bgR = median(rs), bgG = median(gs), bgB = median(bs)

        var devSum = 0.0
        for i in 0..<rs.count {
            devSum += abs(rs[i] - bgR) + abs(gs[i] - bgG) + abs(bs[i] - bgB)
        }
        let meanDev = rs.isEmpty ? 0 : devSum / Double(rs.count)
        let isComplex = meanDev > 26.0

        var best = 0.0
        var fgRGB = (bgR, bgG, bgB)
        let inStepX = max(1, (x1 - x0) / 120)
        var iy = max(top, 0)
        while iy <= min(bottom, h - 1) {
            var ix = x0
            while ix <= x1 {
                let p = pixels.rgb(ix, iy)
                let d = abs(p.0 - bgR) + abs(p.1 - bgG) + abs(p.2 - bgB)
                if d > best {
                    best = d
                    fgRGB = p
                }
                ix += inStepX
            }
            iy += 1
        }

        let bgColor = NSColor(srgbRed: bgR / 255, green: bgG / 255, blue: bgB / 255, alpha: 1)
        let lum = 0.299 * bgR + 0.587 * bgG + 0.114 * bgB
        let fgColor: NSColor
        if !isComplex && best > 150 {
            fgColor = NSColor(srgbRed: fgRGB.0 / 255, green: fgRGB.1 / 255, blue: fgRGB.2 / 255, alpha: 1)
        } else {
            fgColor = lum > 142
                ? NSColor(srgbRed: 0.06, green: 0.06, blue: 0.08, alpha: 1)
                : NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1)
        }
        return (bgColor, fgColor, isComplex)
    }
}
