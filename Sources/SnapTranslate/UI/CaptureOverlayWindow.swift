import AppKit

final class CaptureOverlayCoordinator {
    static let shared = CaptureOverlayCoordinator()

    private var overlayWindows: [CaptureOverlayWindow] = []
    private var completion: ((CGRect, FrozenScreen)?) -> Void = { _ in }
    private var previousApp: NSRunningApplication?
    private var moveMonitor: Any?
    private var isCapturing = false

    private init() {}

    func beginCapture(
        frozenScreens: [FrozenScreen],
        windows: [DetectedWindow],
        onComplete: @escaping ((CGRect, FrozenScreen)?) -> Void
    ) {
        guard !isCapturing, !frozenScreens.isEmpty else { return }
        isCapturing = true
        self.previousApp = NSWorkspace.shared.frontmostApplication
        self.completion = onComplete

        overlayWindows.removeAll()
        for frozen in frozenScreens {
            let win = CaptureOverlayWindow(frozen: frozen, windows: windows) { [weak self] rect in
                self?.finishCapture(rect: rect, frozen: frozen)
            } onCancel: { [weak self] in
                self?.cancelCapture()
            }
            overlayWindows.append(win)
            win.orderFrontRegardless()
        }

        NSApp.activate(ignoringOtherApps: true)
        syncMouseAcrossScreens(at: NSEvent.mouseLocation)
        installMoveMonitor()
        NSCursor.crosshair.set()
    }

    private func installMoveMonitor() {
        if let m = moveMonitor { NSEvent.removeMonitor(m) }
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.syncMouseAcrossScreens(at: NSEvent.mouseLocation)
            return event
        }
    }

    private func syncMouseAcrossScreens(at globalPoint: CGPoint) {
        for win in overlayWindows {
            win.captureView.updateHover(at: globalPoint)
            if win.frozen.screenFrame.contains(globalPoint), !win.isKeyWindow {
                win.makeKey()
            }
        }
    }

    private func finishCapture(rect: CGRect, frozen: FrozenScreen) {
        dismissAll()
        let cb = completion
        completion = { _ in }
        cb((rect, frozen))
    }

    private func cancelCapture() {
        dismissAll()
        let cb = completion
        completion = { _ in }
        cb(nil)
    }

    private func dismissAll() {
        if let m = moveMonitor {
            NSEvent.removeMonitor(m)
            moveMonitor = nil
        }
        NSCursor.arrow.set()
        for win in overlayWindows {
            win.orderOut(nil)
        }
        overlayWindows.removeAll()
        isCapturing = false
        if let prev = previousApp, prev.bundleIdentifier != Bundle.main.bundleIdentifier {
            prev.activate()
        }
        previousApp = nil
    }
}

final class CaptureOverlayWindow: NSWindow {
    let frozen: FrozenScreen
    let captureView: CaptureOverlayView

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(
        frozen: FrozenScreen,
        windows: [DetectedWindow],
        onSelection: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.frozen = frozen
        self.captureView = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: frozen.screenFrame.size),
            frozen: frozen,
            windows: windows,
            onSelection: onSelection,
            onCancel: onCancel
        )
        super.init(
            contentRect: frozen.screenFrame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        self.level = .screenSaver
        self.isOpaque = true
        self.backgroundColor = .black
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.contentView = captureView
        self.makeFirstResponder(captureView)
    }
}

final class CaptureOverlayView: NSView {
    private let frozen: FrozenScreen
    private let backdropImage: NSImage
    private let windows: [DetectedWindow]
    private let onSelection: (CGRect) -> Void
    private let onCancel: () -> Void

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var didDrag = false
    private var hoverWindow: DetectedWindow?

    init(
        frame: NSRect,
        frozen: FrozenScreen,
        windows: [DetectedWindow],
        onSelection: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.frozen = frozen
        self.backdropImage = NSImage(cgImage: frozen.fullImage, size: frozen.screenFrame.size)
        self.windows = windows
        self.onSelection = onSelection
        self.onCancel = onCancel
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    // MARK: Hover

    private func hoveredWindow(at global: CGPoint) -> DetectedWindow? {
        guard frozen.screenFrame.contains(global) else { return nil }
        return windows.first { $0.frame.contains(global) }
    }

    func updateHover(at global: CGPoint) {
        guard startPoint == nil else { return }
        let found = hoveredWindow(at: global)
        if found?.id != hoverWindow?.id {
            hoverWindow = found
            needsDisplay = true
        }
    }

    private func localRect(of window: DetectedWindow) -> CGRect {
        let clipped = window.frame.intersection(frozen.screenFrame)
        return CGRect(
            x: clipped.minX - frozen.screenFrame.minX,
            y: clipped.minY - frozen.screenFrame.minY,
            width: clipped.width,
            height: clipped.height
        )
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: NSEvent.mouseLocation)
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(at: NSEvent.mouseLocation)
    }

    override func mouseExited(with event: NSEvent) {
        if hoverWindow != nil, !frozen.screenFrame.contains(NSEvent.mouseLocation) {
            hoverWindow = nil
            needsDisplay = true
        }
    }

    // MARK: Input

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel()
        } else {
            super.keyDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel()
    }

    override func mouseDown(with event: NSEvent) {
        updateHover(at: NSEvent.mouseLocation)
        let loc = convert(event.locationInWindow, from: nil)
        startPoint = loc
        currentPoint = loc
        didDrag = false
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let raw = convert(event.locationInWindow, from: nil)
        let loc = CGPoint(x: min(max(0, raw.x), bounds.width), y: min(max(0, raw.y), bounds.height))
        currentPoint = loc
        if let s = startPoint, hypot(loc.x - s.x, loc.y - s.y) > 5 {
            didDrag = true
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = startPoint else {
            onCancel()
            return
        }
        let raw = convert(event.locationInWindow, from: nil)
        let end = CGPoint(x: min(max(0, raw.x), bounds.width), y: min(max(0, raw.y), bounds.height))
        startPoint = nil
        currentPoint = nil

        if !didDrag {
            // Live-query at click position so multi-monitor clicks never miss
            let globalClick = CGPoint(
                x: frozen.screenFrame.minX + end.x,
                y: frozen.screenFrame.minY + end.y
            )
            if let win = hoveredWindow(at: globalClick) ?? hoveredWindow(at: NSEvent.mouseLocation) ?? hoverWindow {
                let clipped = win.frame.intersection(frozen.screenFrame)
                if clipped.width >= 20, clipped.height >= 20 {
                    onSelection(clipped)
                    return
                }
            }
            onCancel()
            return
        }

        let localRect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        guard localRect.width >= 10, localRect.height >= 10 else {
            onCancel()
            return
        }

        onSelection(CGRect(
            x: frozen.screenFrame.minX + localRect.minX,
            y: frozen.screenFrame.minY + localRect.minY,
            width: localRect.width,
            height: localRect.height
        ))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        backdropImage.draw(in: bounds)

        if let s = startPoint, let e = currentPoint, didDrag {
            let dragRect = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
            drawFocus(dragRect, cornerRadius: 3, isWindowHover: false, label: nil)
        } else if let win = hoverWindow {
            let winRect = localRect(of: win)
            drawFocus(winRect, cornerRadius: 10, isWindowHover: true, label: win.displayLabel)
        } else {
            NSColor.black.withAlphaComponent(0.26).setFill()
            bounds.fill()
        }
    }

    private func drawFocus(_ focus: CGRect, cornerRadius: CGFloat, isWindowHover: Bool, label: String?) {
        guard focus.width > 1, focus.height > 1 else { return }

        // Dim everything outside the target
        let mask = NSBezierPath(rect: bounds)
        mask.append(NSBezierPath(roundedRect: focus, xRadius: cornerRadius, yRadius: cornerRadius))
        mask.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.32).setFill()
        mask.fill()

        if isWindowHover {
            // Subtle glass accent wash + INSET 3pt border so maximized edge-to-edge windows light up clearly!
            NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: focus, xRadius: cornerRadius, yRadius: cornerRadius).fill()

            let insetBorder = NSBezierPath(roundedRect: focus.insetBy(dx: 1.5, dy: 1.5), xRadius: max(2, cornerRadius - 1.5), yRadius: max(2, cornerRadius - 1.5))
            insetBorder.lineWidth = 3.0
            NSColor.controlAccentColor.withAlphaComponent(0.95).setStroke()
            insetBorder.stroke()

            if let label, !label.isEmpty {
                drawWindowPill(label, inside: focus)
            }
        } else {
            let outer = NSBezierPath(roundedRect: focus.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
            outer.lineWidth = 1.5
            NSColor.controlAccentColor.withAlphaComponent(0.95).setStroke()
            outer.stroke()
            drawCornerBrackets(around: focus)
        }
    }

    private func drawWindowPill(_ text: String, inside rect: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = text.size(withAttributes: attrs)
        let w = sz.width + 18
        let h = sz.height + 8
        let x = min(max(8, rect.minX + 12), bounds.width - w - 8)
        let y = min(max(8, rect.maxY - h - 12), bounds.height - h - 8)
        let pillRect = CGRect(x: x, y: y, width: w, height: h)

        NSColor.controlAccentColor.withAlphaComponent(0.88).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: h / 2, yRadius: h / 2).fill()
        text.draw(at: CGPoint(x: pillRect.minX + 9, y: pillRect.minY + 4), withAttributes: attrs)
    }

    private func drawCornerBrackets(around r: CGRect) {
        let len = min(12, min(r.width, r.height) * 0.25)
        guard len >= 4 else { return }
        let p = NSBezierPath()
        p.lineWidth = 2.5
        p.lineCapStyle = .round

        p.move(to: CGPoint(x: r.minX, y: r.maxY - len)); p.line(to: CGPoint(x: r.minX, y: r.maxY)); p.line(to: CGPoint(x: r.minX + len, y: r.maxY))
        p.move(to: CGPoint(x: r.maxX - len, y: r.maxY)); p.line(to: CGPoint(x: r.maxX, y: r.maxY)); p.line(to: CGPoint(x: r.maxX, y: r.maxY - len))
        p.move(to: CGPoint(x: r.minX, y: r.minY + len)); p.line(to: CGPoint(x: r.minX, y: r.minY)); p.line(to: CGPoint(x: r.minX + len, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - len, y: r.minY)); p.line(to: CGPoint(x: r.maxX, y: r.minY)); p.line(to: CGPoint(x: r.maxX, y: r.minY + len))

        NSColor.white.setStroke()
        p.stroke()
    }
}
