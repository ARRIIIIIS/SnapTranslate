import Foundation
import CoreGraphics

struct OCRBlock {
    let text: String
    /// Vision normalized box (origin bottom-left)
    let box: CGRect
    let lineCount: Int
}

/// Merges wrapped OCR lines into paragraph blocks so they can be translated in context.
enum BlockMerger {
    private struct Group {
        var lines: [OCRLine]
        var box: CGRect
        var right: CGFloat   // pixels
        var left: CGFloat    // pixels
    }

    static func merge(_ lines: [OCRLine], imageSize: CGSize) -> [OCRBlock] {
        let W = imageSize.width
        let H = imageSize.height
        var groups: [Group] = []

        for line in lines {
            let lineH = line.box.height * H
            var placed = false

            for gi in stride(from: groups.count - 1, through: 0, by: -1) {
                let g = groups[gi]
                guard let prev = g.lines.last else { continue }
                let prevH = prev.box.height * H
                let gap = prev.box.minY * H - line.box.maxY * H

                guard gap >= -0.3 * lineH, gap <= 0.9 * lineH else { continue }
                let ratio = lineH / max(prevH, 1)
                guard ratio > 0.75, ratio < 1.33 else { continue }
                guard abs(line.box.minX * W - g.left) < 1.8 * lineH else { continue }
                guard line.box.maxX * W <= g.right + 2.5 * lineH else { continue }

                if let last = prev.text.last, "。！？!?".contains(last) { continue }

                if g.lines.count == 1 {
                    guard prev.box.width * W >= 10 * prevH else { continue }
                } else {
                    guard abs(prev.box.maxX * W - g.right) < 2.5 * prevH else { continue }
                }

                groups[gi].lines.append(line)
                groups[gi].box = g.box.union(line.box)
                groups[gi].right = max(g.right, line.box.maxX * W)
                groups[gi].left = min(g.left, line.box.minX * W)
                placed = true
                break
            }

            if !placed {
                groups.append(Group(lines: [line], box: line.box, right: line.box.maxX * W, left: line.box.minX * W))
            }
        }

        return groups.map { g in
            var text = g.lines[0].text
            for l in g.lines.dropFirst() {
                text = join(text, l.text)
            }
            return OCRBlock(text: text, box: g.box, lineCount: g.lines.count)
        }
    }

    private static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x2E80...0x9FFF).contains(v) || (0xAC00...0xD7AF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.hasSuffix("-"), let nb = b.first, nb.isLetter, !isCJK(nb) {
            return String(a.dropLast()) + b
        }
        if let la = a.last, let fb = b.first, isCJK(la) || isCJK(fb) {
            return a + b
        }
        return a + " " + b
    }
}
