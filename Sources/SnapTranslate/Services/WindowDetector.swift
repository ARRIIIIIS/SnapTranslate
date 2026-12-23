import AppKit
import CoreGraphics

struct DetectedWindow {
    let id: CGWindowID
    /// Frame in AppKit global coordinates (origin bottom-left of primary screen)
    let frame: CGRect
    let owner: String
    let title: String

    var displayLabel: String {
        let o = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !o.isEmpty && !t.isEmpty && t != o {
            let shortTitle = t.count > 24 ? String(t.prefix(24)) + "…" : t
            return "\(o) · \(shortTitle)"
        }
        return !o.isEmpty ? o : t
    }
}

enum WindowDetector {
    private static let ignoredOwners: Set<String> = [
        "Window Server", "Dock", "程序坞", "Control Center", "控制中心",
        "Notification Center", "通知中心", "Spotlight", "SystemUIServer",
        "Wallpaper", "Dynamic Notch", "Thaw", "Bartender 5"
    ]

    /// Visible normal and floating app windows (layers 0..<20), ordered front to back.
    static func onScreenWindows() -> [DetectedWindow] {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let myPID = Int(ProcessInfo.processInfo.processIdentifier)
        var result: [DetectedWindow] = []

        for info in list {
            let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
            // Include standard windows (0) and floating app windows like WeChat viewer / popups / PiP (1..<20),
            // while excluding desktop widgets (<0), Dock (20), and menu bar / notch (>=24).
            guard layer >= 0 && layer < 20 else { continue }

            let pid = (info[kCGWindowOwnerPID as String] as? Int) ?? 0
            guard pid != myPID else { continue }

            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if ignoredOwners.contains(owner) { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1
            guard alpha > 0.05 else { continue }

            if let mem = info[kCGWindowMemoryUsage as String] as? Int, mem < 512 {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let b = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  b.width >= 60, b.height >= 60 else { continue }

            let frame = CGRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
            let id = CGWindowID((info[kCGWindowNumber as String] as? Int) ?? 0)
            let title = (info[kCGWindowName as String] as? String) ?? ""
            result.append(DetectedWindow(id: id, frame: frame, owner: owner, title: title))
        }
        return result
    }
}
