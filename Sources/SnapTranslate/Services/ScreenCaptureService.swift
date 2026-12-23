import AppKit
import ScreenCaptureKit
import CoreGraphics

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得屏幕录制权限，请在「系统设置 → 隐私与安全性 → 屏幕录制」中允许 SnapTranslate。"
        case .displayNotFound:
            return "未找到对应的显示器。"
        case .captureFailed(let msg):
            return "截图失败：\(msg)"
        }
    }
}

/// Holds a frozen full-screen snapshot for instant zero-delay cropping and live re-stretching.
struct FrozenScreen {
    let screen: NSScreen
    let screenFrame: CGRect
    let scale: CGFloat
    let fullImage: CGImage

    func crop(globalRect: CGRect) -> CGImage? {
        let localX = max(0, globalRect.minX - screenFrame.minX)
        let localY = max(0, screenFrame.maxY - globalRect.maxY)
        let clampedW = min(globalRect.width, screenFrame.width - localX)
        let clampedH = min(globalRect.height, screenFrame.height - localY)
        guard clampedW >= 4, clampedH >= 4 else { return nil }

        let pxRect = CGRect(
            x: (localX * scale).rounded(.down),
            y: (localY * scale).rounded(.down),
            width: max(1, (clampedW * scale).rounded()),
            height: max(1, (clampedH * scale).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: fullImage.width, height: fullImage.height))

        guard pxRect.width >= 4, pxRect.height >= 4 else { return nil }
        return fullImage.cropping(to: pxRect)
    }
}

final class ScreenCaptureService {
    static let shared = ScreenCaptureService()

    private init() {}

    var hasPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    func requestPermissionIfNeeded() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        return CGRequestScreenCaptureAccess()
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Snapshots all active screens immediately, excluding specified window IDs (e.g. our own overlays).
    func freezeAllScreens(excludingWindowIDs: Set<CGWindowID> = []) async throws -> [FrozenScreen] {
        if !hasPermission {
            _ = requestPermissionIfNeeded()
            throw ScreenCaptureError.permissionDenied
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let excludedWindows = content.windows.filter { excludingWindowIDs.contains($0.windowID) }

        var targets: [(NSScreen, CGRect, CGFloat, SCDisplay)] = []
        for screen in NSScreen.screens {
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = content.displays.first(where: { $0.displayID == num }) else { continue }
            targets.append((screen, screen.frame, screen.backingScaleFactor, display))
        }

        guard !targets.isEmpty else {
            throw ScreenCaptureError.displayNotFound
        }

        let indexedTargets = Array(targets.enumerated())
        var results = [(Int, FrozenScreen)]()
        results.reserveCapacity(indexedTargets.count)

        try await withThrowingTaskGroup(of: (Int, FrozenScreen).self) { group in
            for (idx, item) in indexedTargets {
                let (screen, frame, scale, display) = item
                group.addTask {
                    let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
                    let config = SCStreamConfiguration()
                    config.width = max(1, Int(frame.width * scale))
                    config.height = max(1, Int(frame.height * scale))
                    config.showsCursor = false
                    config.capturesAudio = false

                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (idx, FrozenScreen(screen: screen, screenFrame: frame, scale: scale, fullImage: image))
                }
            }
            for try await pair in group {
                results.append(pair)
            }
        }
        return results.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}
