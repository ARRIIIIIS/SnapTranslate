import AppKit
import Combine

enum OverlayDisplayMode: Int {
    case overlay = 0
    case compare = 1
    case original = 2
}

enum EdgeHandle {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var cursor: NSCursor {
        switch self {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .crosshair
        }
    }
}

/// Custom hover-highlighted pill button with large, crisp icons/labels for the external toolbar.
private final class HoverToolbarButton: NSButton {
    private var isHovered = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.backgroundColor = nil
    }
}

/// Tracking container view for the external toolbar so hovering buttons keeps the toolbar visible.
private final class ExternalToolbarView: NSVisualEffectView {
    var onHoverChanged: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

final class OverlayContentView: NSView {
    var original: NSImage { didSet { needsDisplay = true } }
    var translated: NSImage? { didSet { needsDisplay = true } }
    var blocks: [OCRBlock] = []
    var translations: [String] = []

    var mode: OverlayDisplayMode = .overlay { didSet { needsDisplay = true } }
    var isLoading = true { didSet { needsDisplay = true } }
    var message: String? { didSet { needsDisplay = true } }
    var flashBlockIndex: Int? { didSet { needsDisplay = true } }

    var canStretchCapture = true
    private var isHoveringView = false

    var onClose: (() -> Void)?
    var onSetMode: ((OverlayDisplayMode) -> Void)?
    var onCopyImage: (() -> Void)?
    var onCopyText: (() -> Void)?
    var onCopyBlock: ((Int) -> Void)?
    var onStretchBegin: (() -> Void)?
    var onStretchDelta: ((EdgeHandle, CGFloat, CGFloat, Bool) -> Void)?
    var onMovedWindow: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onZoomDelta: ((CGFloat) -> Void)?
    var onOpacityDelta: ((CGFloat) -> Void)?
    var onResetZoom: (() -> Void)?

    private var trackingArea: NSTrackingArea?
    private var pendingSingleClick: DispatchWorkItem?

    private enum Interaction {
        case none
        case stretching(handle: EdgeHandle, startGlobal: CGPoint)
        case moving(startGlobal: CGPoint, startOrigin: CGPoint)
    }
    private var interaction: Interaction = .none

    init(original: NSImage) {
        self.original = original
        super.init(frame: .zero)
        setupContextMenu()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = trackingArea { removeTrackingArea(a) }
        let a = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(a)
        trackingArea = a
    }

    private func setupContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "原位覆盖", action: #selector(menuOverlay), keyEquivalent: "").target = self
        menu.addItem(withTitle: "左右对照", action: #selector(menuCompare), keyEquivalent: "").target = self
        menu.addItem(withTitle: "查看原图", action: #selector(menuOriginal), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "复制译文文字", action: #selector(copyTextTapped), keyEquivalent: "").target = self
        menu.addItem(withTitle: "复制译文图片", action: #selector(copyImageTapped), keyEquivalent: "").target = self
        menu.addItem(withTitle: "恢复原始大小与透明度", action: #selector(resetZoomTapped), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "关闭", action: #selector(closeTapped), keyEquivalent: "").target = self
        self.menu = menu
    }

    @objc private func menuOverlay() { onSetMode?(.overlay) }
    @objc private func menuCompare() { onSetMode?(.compare) }
    @objc private func menuOriginal() { onSetMode?(.original) }
    @objc private func copyImageTapped() { onCopyImage?() }
    @objc private func copyTextTapped() { onCopyText?() }
    @objc private func resetZoomTapped() { onResetZoom?() }
    @objc private func closeTapped() {
        pendingSingleClick?.cancel()
        onClose?()
    }

    // MARK: Hit Testing

    private func hitTestEdge(at p: CGPoint) -> EdgeHandle? {
        guard canStretchCapture, mode != .compare else { return nil }
        let corner: CGFloat = 12
        if p.x <= corner && p.y >= bounds.height - corner { return .topLeft }
        if p.x >= bounds.width - corner && p.y >= bounds.height - corner { return .topRight }
        if p.x <= corner && p.y <= corner { return .bottomLeft }
        if p.x >= bounds.width - corner && p.y <= corner { return .bottomRight }

        let band: CGFloat = 7
        if p.y >= bounds.height - band { return .top }
        if p.y <= band { return .bottom }
        if p.x <= band { return .left }
        if p.x >= bounds.width - band { return .right }
        return nil
    }

    private func hitTestBlock(at p: CGPoint) -> Int? {
        guard mode != .compare, bounds.width > 1, bounds.height > 1 else { return nil }
        let nx = p.x / bounds.width
        let ny = p.y / bounds.height
        for (i, b) in blocks.enumerated() {
            if b.box.insetBy(dx: -0.01, dy: -0.01).contains(CGPoint(x: nx, y: ny)) {
                return i
            }
        }
        return nil
    }

    // MARK: Mouse & Trackpad

    override func mouseEntered(with event: NSEvent) {
        isHoveringView = true
        needsDisplay = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHoveringView = false
        NSCursor.arrow.set()
        needsDisplay = true
        onHoverChanged?(false)
    }

    override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if let edge = hitTestEdge(at: loc) {
            edge.cursor.set()
            return
        }
        if let idx = hitTestBlock(at: loc), idx < blocks.count {
            let src = blocks[idx].text
            if toolTip != src { toolTip = src }
        } else if toolTip != nil {
            toolTip = nil
        }
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            pendingSingleClick?.cancel()
            pendingSingleClick = nil
            interaction = .none
            onClose?()
            return
        }

        let loc = convert(event.locationInWindow, from: nil)
        if let edge = hitTestEdge(at: loc) {
            pendingSingleClick?.cancel()
            onStretchBegin?()
            interaction = .stretching(handle: edge, startGlobal: NSEvent.mouseLocation)
            return
        }

        interaction = .moving(startGlobal: NSEvent.mouseLocation, startOrigin: window?.frame.origin ?? .zero)
    }

    override func mouseDragged(with event: NSEvent) {
        let nowGlobal = NSEvent.mouseLocation
        switch interaction {
        case .stretching(let handle, let startGlobal):
            onStretchDelta?(handle, nowGlobal.x - startGlobal.x, nowGlobal.y - startGlobal.y, false)

        case .moving(let startGlobal, let startOrigin):
            let dx = nowGlobal.x - startGlobal.x
            let dy = nowGlobal.y - startGlobal.y
            if hypot(dx, dy) > 3 {
                pendingSingleClick?.cancel()
            }
            window?.setFrameOrigin(CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
            onMovedWindow?()

        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let current = interaction
        interaction = .none
        let nowGlobal = NSEvent.mouseLocation
        let loc = convert(event.locationInWindow, from: nil)

        switch current {
        case .stretching(let handle, let startGlobal):
            onStretchDelta?(handle, nowGlobal.x - startGlobal.x, nowGlobal.y - startGlobal.y, true)

        case .moving(let startGlobal, _):
            if event.clickCount == 1 && hypot(nowGlobal.x - startGlobal.x, nowGlobal.y - startGlobal.y) <= 3 {
                if let idx = hitTestBlock(at: loc), !isLoading {
                    pendingSingleClick?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        self?.onCopyBlock?(idx)
                    }
                    pendingSingleClick = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.23, execute: work)
                }
            }

        case .none:
            break
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            pendingSingleClick?.cancel()
            onClose?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.01 else { return }
        let factor = event.hasPreciseScrollingDeltas ? delta * 0.004 : delta * 0.04
        if event.modifierFlags.contains(.command) {
            onOpacityDelta?(factor)
        } else {
            onZoomDelta?(factor)
        }
    }

    override func magnify(with event: NSEvent) {
        onZoomDelta?(event.magnification)
    }

    // MARK: Drawing

    private func aspectFit(_ image: NSImage, in rect: CGRect) -> CGRect {
        let s = image.size
        guard s.width > 0, s.height > 0 else { return rect }
        let k = min(rect.width / s.width, rect.height / s.height)
        let w = s.width * k
        let h = s.height * k
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 10
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()

        switch mode {
        case .overlay:
            (translated ?? original).draw(in: bounds)
        case .original:
            original.draw(in: bounds)
        case .compare:
            NSColor.black.withAlphaComponent(0.22).setFill()
            bounds.fill()
            let gap: CGFloat = 10
            let cellW = (bounds.width - gap) / 2
            let left = CGRect(x: 0, y: 0, width: cellW, height: bounds.height)
            let right = CGRect(x: cellW + gap, y: 0, width: cellW, height: bounds.height)
            original.draw(in: aspectFit(original, in: left))
            (translated ?? original).draw(in: aspectFit(translated ?? original, in: right))
            tag("原文", at: CGPoint(x: left.minX + 8, y: left.maxY - 8))
            tag("译文", at: CGPoint(x: right.minX + 8, y: right.maxY - 8))
        }

        if let idx = flashBlockIndex, idx < blocks.count, mode != .compare {
            let b = blocks[idx].box
            let r = CGRect(
                x: b.minX * bounds.width,
                y: b.minY * bounds.height,
                width: b.width * bounds.width,
                height: b.height * bounds.height
            ).insetBy(dx: -4, dy: -3)
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            let p = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
            p.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
            p.lineWidth = 1.2
            p.stroke()
        }

        if let message {
            centerPill(message, color: NSColor.systemRed.withAlphaComponent(0.92))
        }
        NSGraphicsContext.restoreGraphicsState()

        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.6, dy: 0.6), xRadius: radius, yRadius: radius)
        border.lineWidth = 1.2
        if isLoading {
            NSColor.controlAccentColor.withAlphaComponent(0.92).setStroke()
        } else if isHoveringView {
            NSColor.controlAccentColor.withAlphaComponent(0.65).setStroke()
        } else {
            NSColor.white.withAlphaComponent(0.32).setStroke()
        }
        border.stroke()

        if canStretchCapture && mode != .compare && isHoveringView {
            drawCornerGrips()
        }
    }

    private func drawCornerGrips() {
        let len: CGFloat = min(10, min(bounds.width, bounds.height) * 0.2)
        guard len >= 4 else { return }
        let r = bounds.insetBy(dx: 2.2, dy: 2.2)
        let p = NSBezierPath()
        p.lineWidth = 2.2
        p.lineCapStyle = .round

        p.move(to: CGPoint(x: r.minX, y: r.maxY - len)); p.line(to: CGPoint(x: r.minX, y: r.maxY)); p.line(to: CGPoint(x: r.minX + len, y: r.maxY))
        p.move(to: CGPoint(x: r.maxX - len, y: r.maxY)); p.line(to: CGPoint(x: r.maxX, y: r.maxY)); p.line(to: CGPoint(x: r.maxX, y: r.maxY - len))
        p.move(to: CGPoint(x: r.minX, y: r.minY + len)); p.line(to: CGPoint(x: r.minX, y: r.minY)); p.line(to: CGPoint(x: r.minX + len, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - len, y: r.minY)); p.line(to: CGPoint(x: r.maxX, y: r.minY)); p.line(to: CGPoint(x: r.maxX, y: r.minY + len))

        NSColor.white.withAlphaComponent(0.90).setStroke()
        p.stroke()
    }

    private func tag(_ text: String, at topLeft: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = text.size(withAttributes: attrs)
        let r = CGRect(x: topLeft.x, y: topLeft.y - sz.height - 5, width: sz.width + 10, height: sz.height + 5)
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: r.minX + 5, y: r.minY + 2.5), withAttributes: attrs)
    }

    private func centerPill(_ text: String, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let maxW = max(120, bounds.width - 36)
        let rectText = (text as NSString).boundingRect(
            with: NSSize(width: maxW, height: 300),
            options: [.usesLineFragmentOrigin],
            attributes: attrs
        )
        let r = CGRect(
            x: bounds.midX - rectText.width / 2 - 12,
            y: min(bounds.midY, 56) - rectText.height / 2 - 7,
            width: rectText.width + 24,
            height: rectText.height + 14
        )
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
        (text as NSString).draw(with: r.insetBy(dx: 12, dy: 7), options: [.usesLineFragmentOrigin], attributes: attrs)
    }
}

/// Always-on-top, non-activating sticky translation overlay with an external Liquid Glass action bar
/// positioned outside the screenshot so zero text is ever obstructed.
@MainActor
final class OverlaySession: NSObject {
    private weak var owner: ImageOverlayController?
    private var cgImage: CGImage
    private var frozen: FrozenScreen?
    private let scale: CGFloat
    private let screen: NSScreen
    private var anchorRect: CGRect
    private var baseSize: CGSize
    private var zoomScale: CGFloat = 1.0
    private var stretchStartCaptureRect: CGRect = .zero
    private var stretchStartPanelRect: CGRect = .zero

    private var panel: FloatingPanel?
    private var toolbar: FloatingPanel?
    private var content: OverlayContentView?

    private var statusField: NSTextField?
    private var modeButton: HoverToolbarButton?
    private var copyTextBtn: HoverToolbarButton?
    private var copyImgBtn: HoverToolbarButton?
    private var hideToolbarWork: DispatchWorkItem?

    private var blocks: [OCRBlock] = []
    private var translations: [String] = []
    private var translatedImage: NSImage?
    private var preparedCanvas: PreparedOverlayCanvas?
    private var renderPending = false
    private var generationID: Int = 0
    private var mode: OverlayDisplayMode
    private var isActiveTranslating = false

    private var task: Task<Void, Never>?

    var windowIDs: [CGWindowID] {
        var out: [CGWindowID] = []
        if let n = panel?.windowNumber, n > 0 { out.append(CGWindowID(n)) }
        if let n = toolbar?.windowNumber, n > 0 { out.append(CGWindowID(n)) }
        return out
    }

    init(owner: ImageOverlayController, image: CGImage, rect: CGRect, screen: NSScreen, frozen: FrozenScreen?) {
        self.owner = owner
        self.cgImage = image
        self.frozen = frozen
        self.screen = screen
        self.scale = screen.backingScaleFactor
        let pt = CGSize(width: CGFloat(image.width) / screen.backingScaleFactor, height: CGFloat(image.height) / screen.backingScaleFactor)
        self.anchorRect = CGRect(origin: rect.origin, size: pt)
        self.baseSize = pt
        self.mode = AppSettings.shared.resultMode == .compare ? .compare : .overlay
        super.init()
    }

    // MARK: Lifecycle

    func start() {
        let ptSize = anchorRect.size
        let original = NSImage(cgImage: cgImage, size: ptSize)
        let view = OverlayContentView(original: original)
        view.mode = mode
        view.canStretchCapture = (frozen != nil)
        view.onClose = { [weak self] in self?.close() }
        view.onSetMode = { [weak self] m in self?.setMode(m) }
        view.onCopyImage = { [weak self] in self?.copyImageWithFeedback() }
        view.onCopyText = { [weak self] in self?.copyTextWithFeedback() }
        view.onCopyBlock = { [weak self] idx in self?.copyBlock(idx) }
        view.onStretchBegin = { [weak self] in self?.beginStretch() }
        view.onStretchDelta = { [weak self] h, dx, dy, commit in self?.applyStretchDelta(handle: h, dx: dx, dy: dy, commit: commit) }
        view.onMovedWindow = { [weak self] in self?.repositionToolbar() }
        view.onHoverChanged = { [weak self] hovering in self?.handleHoverChanged(hovering) }
        view.onZoomDelta = { [weak self] delta in self?.adjustZoom(by: delta) }
        view.onOpacityDelta = { [weak self] delta in self?.adjustOpacity(by: delta) }
        view.onResetZoom = { [weak self] in self?.resetZoomAndOpacity() }
        content = view

        let p = FloatingPanel(
            contentRect: CGRect(origin: .zero, size: ptSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = view
        panel = p

        buildExternalToolbar()
        applyModeLayout()

        p.orderFrontRegardless()
        if let tb = toolbar {
            p.addChildWindow(tb, ordered: .above)
            repositionToolbar()
        }

        runTranslation()
    }

    func close() {
        hideToolbarWork?.cancel()
        task?.cancel()
        task = nil
        markTranslating(false)
        if let p = panel, let tb = toolbar {
            p.removeChildWindow(tb)
        }
        toolbar?.orderOut(nil)
        panel?.orderOut(nil)
        toolbar = nil
        panel = nil
        content = nil
        frozen = nil
        preparedCanvas = nil
        owner?.sessionClosed(self)
    }

    private func markTranslating(_ active: Bool) {
        guard isActiveTranslating != active else { return }
        isActiveTranslating = active
        if active {
            TranslationActivity.shared.begin()
        } else {
            TranslationActivity.shared.end()
        }
    }

    // MARK: External Action Bar (positioned outside screenshot, large icons)

    private func buildExternalToolbar() {
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .medium)

        func makeIconBtn(_ symbol: String, _ tip: String, _ action: Selector) -> HoverToolbarButton {
            let b = HoverToolbarButton(frame: .zero)
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(iconConfig)
            b.contentTintColor = .labelColor
            b.toolTip = tip
            b.target = self
            b.action = action
            b.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                b.widthAnchor.constraint(equalToConstant: 34),
                b.heightAnchor.constraint(equalToConstant: 30)
            ])
            return b
        }

        let status = NSTextField(labelWithString: "翻译中…")
        status.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        status.textColor = .secondaryLabelColor
        statusField = status

        let mBtn = HoverToolbarButton(frame: .zero)
        mBtn.title = "原图"
        mBtn.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        mBtn.contentTintColor = .labelColor
        mBtn.toolTip = "切换 译图 / 原图（右键可切左右对照）"
        mBtn.target = self
        mBtn.action = #selector(cycleModeTapped)
        mBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            mBtn.heightAnchor.constraint(equalToConstant: 30)
        ])
        modeButton = mBtn

        let tBtn = makeIconBtn("doc.on.doc", "复制译文文字", #selector(copyTextWithFeedback))
        let iBtn = makeIconBtn("photo.on.rectangle", "复制译文图片", #selector(copyImageWithFeedback))
        let xBtn = makeIconBtn("xmark", "关闭（也可双击图片关闭）", #selector(closeTapped))
        copyTextBtn = tBtn
        copyImgBtn = iBtn

        let stack = NSStackView(views: [status, mBtn, tBtn, iBtn, xBtn])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let effect = ExternalToolbarView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 13
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        effect.onHoverChanged = { [weak self] hovering in
            self?.handleHoverChanged(hovering)
        }

        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])

        let tb = FloatingPanel(
            contentRect: CGRect(origin: .zero, size: effect.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        tb.level = .statusBar
        tb.isOpaque = false
        tb.backgroundColor = .clear
        tb.hasShadow = false
        tb.hidesOnDeactivate = false
        tb.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        tb.contentView = effect
        toolbar = tb
        syncToolbarItems(loading: true, statusText: "翻译中…")
    }

    private func syncToolbarItems(loading: Bool, statusText: String? = nil) {
        if let statusText {
            statusField?.stringValue = statusText
            statusField?.isHidden = false
        } else {
            statusField?.isHidden = true
        }
        modeButton?.isHidden = loading
        copyTextBtn?.isHidden = loading
        copyImgBtn?.isHidden = loading

        switch mode {
        case .overlay:  modeButton?.title = "原图"
        case .original: modeButton?.title = "译图"
        case .compare:  modeButton?.title = "覆盖"
        }

        if let tb = toolbar, let root = tb.contentView {
            let sz = root.fittingSize
            tb.setContentSize(NSSize(width: max(sz.width, 80), height: max(sz.height, 40)))
            repositionToolbar()
        }
    }

    private func repositionToolbar() {
        guard let panel, let toolbar else { return }
        let pf = panel.frame
        let sz = toolbar.frame.size
        let currentScreen = NSScreen.screens.first(where: { $0.frame.intersects(pf) }) ?? screen
        let visible = currentScreen.visibleFrame

        // Place 7pt below bottom-right of screenshot; flip to 7pt above top-right if near bottom of screen
        var y = pf.minY - sz.height - 7
        if y < visible.minY + 4 {
            y = pf.maxY + 7
        }
        var x = pf.maxX - sz.width
        x = min(max(x, visible.minX + 6), visible.maxX - sz.width - 6)
        toolbar.setFrameOrigin(CGPoint(x: x, y: y))
    }

    private func handleHoverChanged(_ hovering: Bool) {
        hideToolbarWork?.cancel()
        if hovering {
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.12
                toolbar?.animator().alphaValue = 1.0
            }
            return
        }
        scheduleToolbarAutoHide(after: 0.35)
    }

    private func scheduleToolbarAutoHide(after delay: TimeInterval) {
        hideToolbarWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, let toolbar = self.toolbar else { return }
            if self.isActiveTranslating { return }
            let mouse = NSEvent.mouseLocation
            let combined = panel.frame.union(toolbar.frame).insetBy(dx: -16, dy: -16)
            if combined.contains(mouse) { return }
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.22
                toolbar.animator().alphaValue = 0.0
            }
        }
        hideToolbarWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Live Stretch

    private func beginStretch() {
        stretchStartCaptureRect = anchorRect
        stretchStartPanelRect = panel?.frame ?? anchorRect
    }

    private func applyStretchDelta(handle: EdgeHandle, dx: CGFloat, dy: CGFloat, commit: Bool) {
        guard let frozen, let panel, let content else { return }
        let cdx = dx / zoomScale
        let cdy = dy / zoomScale

        var minX = stretchStartCaptureRect.minX
        var maxX = stretchStartCaptureRect.maxX
        var minY = stretchStartCaptureRect.minY
        var maxY = stretchStartCaptureRect.maxY

        switch handle {
        case .topLeft:     minX += cdx; maxY += cdy
        case .top:         maxY += cdy
        case .topRight:    maxX += cdx; maxY += cdy
        case .right:       maxX += cdx
        case .bottomRight: maxX += cdx; minY += cdy
        case .bottom:      minY += cdy
        case .bottomLeft:  minX += cdx; minY += cdy
        case .left:        minX += cdx
        }

        let sf = frozen.screenFrame
        minX = max(sf.minX, minX)
        maxX = min(sf.maxX, maxX)
        minY = max(sf.minY, minY)
        maxY = min(sf.maxY, maxY)

        let minSize: CGFloat = 28
        if maxX - minX < minSize {
            if handle == .left || handle == .topLeft || handle == .bottomLeft { minX = max(sf.minX, maxX - minSize) }
            else { maxX = min(sf.maxX, minX + minSize) }
        }
        if maxY - minY < minSize {
            if handle == .bottom || handle == .bottomLeft || handle == .bottomRight { minY = max(sf.minY, maxY - minSize) }
            else { maxY = min(sf.maxY, minY + minSize) }
        }

        let newCapture = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        guard newCapture.width >= 20, newCapture.height >= 20,
              let cropped = frozen.crop(globalRect: newCapture) else { return }

        let pMinX = stretchStartPanelRect.minX + (newCapture.minX - stretchStartCaptureRect.minX) * zoomScale
        let pMinY = stretchStartPanelRect.minY + (newCapture.minY - stretchStartCaptureRect.minY) * zoomScale
        let pW = (newCapture.width * zoomScale).rounded()
        let pH = (newCapture.height * zoomScale).rounded()
        let newPanelFrame = CGRect(x: pMinX, y: pMinY, width: pW, height: pH)

        task?.cancel()
        anchorRect = newCapture
        baseSize = newCapture.size
        cgImage = cropped
        content.translated = nil
        content.message = nil
        content.isLoading = true
        content.original = NSImage(cgImage: cropped, size: newCapture.size)
        panel.setFrame(newPanelFrame, display: true, animate: false)
        toolbar?.alphaValue = 1.0
        syncToolbarItems(loading: true, statusText: "拉伸区域…")

        if commit {
            runTranslation()
        }
    }

    // MARK: Zoom & Opacity

    private func adjustZoom(by delta: CGFloat) {
        guard let panel, baseSize.width > 0 else { return }
        let next = min(max(zoomScale * (1 + delta), 0.35), 2.6)
        guard abs(next - zoomScale) > 0.002 else { return }
        zoomScale = next
        let currentBase = (mode == .compare) ? CGSize(width: baseSize.width * 2 + 10, height: baseSize.height) : baseSize
        let newW = (currentBase.width * zoomScale).rounded()
        let newH = (currentBase.height * zoomScale).rounded()
        let old = panel.frame
        let newOrigin = CGPoint(x: old.midX - newW / 2, y: old.midY - newH / 2)
        panel.setFrame(CGRect(origin: newOrigin, size: CGSize(width: newW, height: newH)), display: true)
        repositionToolbar()
    }

    private func adjustOpacity(by delta: CGFloat) {
        guard let panel else { return }
        panel.alphaValue = min(max(panel.alphaValue + delta, 0.28), 1.0)
    }

    private func resetZoomAndOpacity() {
        guard let panel, baseSize.width > 0 else { return }
        zoomScale = 1.0
        panel.alphaValue = 1.0
        let targetSize = (mode == .compare) ? CGSize(width: baseSize.width * 2 + 10, height: baseSize.height) : baseSize
        let old = panel.frame
        let origin = CGPoint(x: old.midX - targetSize.width / 2, y: old.midY - targetSize.height / 2)
        panel.setFrame(CGRect(origin: origin, size: targetSize), display: true)
        repositionToolbar()
    }

    // MARK: Translation (Parallel Micro-Batches + Live Line-by-Line Streaming Render)

    private func runTranslation() {
        task?.cancel()
        generationID += 1
        let gen = generationID
        let settings = AppSettings.shared
        let image = cgImage
        let scale = self.scale
        let isLocal = settings.activeProfile.isLocal

        markTranslating(true)
        content?.isLoading = true
        content?.message = nil
        toolbar?.alphaValue = 1.0
        syncToolbarItems(loading: true, statusText: "识别中…")

        task = Task { [weak self] in
            do {
                let lines = try await OCRService.shared.recognizeLines(from: image)
                if Task.isCancelled { return }
                guard let self, self.generationID == gen else { return }

                let blocks = BlockMerger.merge(lines, imageSize: CGSize(width: image.width, height: image.height))
                self.blocks = blocks
                self.translations = blocks.map { $0.text }
                self.preparedCanvas = OverlayRenderer.prepare(image: image, blocks: blocks, scale: scale)
                self.content?.blocks = blocks
                self.content?.translations = self.translations
                self.syncToolbarItems(loading: true, statusText: "翻译中…")

                // Cloud APIs: small 5-block micro-batches with 8x concurrency so whole windows finish in ~1-2s
                let batchSize = isLocal ? 14 : 5
                let concurrency = isLocal ? 2 : 8
                let batches: [[Int]] = stride(from: 0, to: blocks.count, by: batchSize).map {
                    Array($0..<min($0 + batchSize, blocks.count))
                }

                let onStreamed: @Sendable (Int, String) -> Void = { [weak self] globalIdx, translatedLine in
                    Task { @MainActor in
                        self?.receiveStreamedLine(gen: gen, index: globalIdx, text: translatedLine)
                    }
                }

                var i = 0
                while i < batches.count {
                    let wave = Array(batches[i..<min(i + concurrency, batches.count)])
                    try await withThrowingTaskGroup(of: ([Int], [String]).self) { group in
                        for idxs in wave {
                            let texts = idxs.map { blocks[$0].text }
                            let target = settings.targetLanguage
                            let scene = settings.scene
                            group.addTask {
                                let r = try await LLMService.shared.translateLines(
                                    texts,
                                    target: target,
                                    scene: scene,
                                    settings: settings
                                ) { localIdx, translatedLine in
                                    onStreamed(idxs[localIdx], translatedLine)
                                }
                                return (idxs, r)
                            }
                        }
                        for try await (idxs, r) in group {
                            guard self.generationID == gen else { return }
                            for (k, idx) in idxs.enumerated() where k < r.count {
                                self.translations[idx] = r[k]
                            }
                            self.scheduleCoalescedRender(gen: gen)
                        }
                    }
                    i += concurrency
                }

                if Task.isCancelled { return }
                guard self.generationID == gen else { return }
                self.flushRenderNow()
                self.markTranslating(false)
                self.content?.isLoading = false
                self.syncToolbarItems(loading: false, statusText: nil)
                self.scheduleToolbarAutoHide(after: 2.0)

                let source = blocks.map { $0.text }.joined(separator: "\n")
                HistoryStore.shared.add(source: source, translation: self.translations.joined(separator: "\n"), kind: "截图")
                if settings.autoCopyResult { self.copyText() }
            } catch {
                if Task.isCancelled { return }
                guard let self, self.generationID == gen else { return }
                self.markTranslating(false)
                if let llmErr = error as? LLMError, case .notConfigured = llmErr {
                    self.close()
                    SettingsWindowController.shared.showModelsTab()
                    return
                }
                self.content?.isLoading = false
                self.syncToolbarItems(loading: false, statusText: nil)
                self.content?.message = error.localizedDescription
            }
        }
    }

    private func receiveStreamedLine(gen: Int, index: Int, text: String) {
        guard generationID == gen, index < translations.count else { return }
        guard translations[index] != text else { return }
        translations[index] = text
        scheduleCoalescedRender(gen: gen)
    }

    private func scheduleCoalescedRender(gen: Int) {
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [weak self] in
            guard let self, self.generationID == gen else { return }
            self.renderPending = false
            self.flushRenderNow()
        }
    }

    private func flushRenderNow() {
        content?.translations = translations
        if let img = preparedCanvas?.render(translations: translations) {
            translatedImage = img
            content?.translated = img
        }
    }

    // MARK: Display Mode & Actions

    @objc private func cycleModeTapped() {
        switch mode {
        case .overlay:  setMode(.original)
        case .original: setMode(.overlay)
        case .compare:  setMode(.overlay)
        }
    }

    @objc private func closeTapped() {
        close()
    }

    private func setMode(_ next: OverlayDisplayMode) {
        guard mode != next else { return }
        mode = next
        applyModeLayout()
        syncToolbarItems(loading: isActiveTranslating, statusText: isActiveTranslating ? "翻译中…" : nil)
    }

    private func applyModeLayout() {
        guard let panel else { return }
        let visible = screen.visibleFrame
        let currentOrigin = (panel.frame.origin.x == 0 && panel.frame.origin.y == 0) ? anchorRect.origin : panel.frame.origin
        var frame = CGRect(origin: currentOrigin, size: CGSize(width: baseSize.width * zoomScale, height: baseSize.height * zoomScale))

        if mode == .compare {
            let gap: CGFloat = 10
            var w = (baseSize.width * 2 + gap) * zoomScale
            var h = baseSize.height * zoomScale
            let maxW = visible.width - 16
            if w > maxW {
                let s = maxW / w
                w = maxW
                h *= s
            }
            var x = currentOrigin.x
            if x + w > visible.maxX - 8 { x = visible.maxX - 8 - w }
            x = max(x, visible.minX + 8)
            var y = currentOrigin.y
            y = min(y, visible.maxY - 8 - h)
            y = max(y, visible.minY + 12)
            frame = CGRect(x: x, y: y, width: w, height: h)
        }

        content?.mode = mode
        panel.setFrame(frame, display: true, animate: false)
        repositionToolbar()
    }

    // MARK: Clipboard

    @objc private func copyTextWithFeedback() {
        copyText()
        flashButton(copyTextBtn, symbol: "doc.on.doc")
    }

    @objc private func copyImageWithFeedback() {
        copyImage()
        flashButton(copyImgBtn, symbol: "photo.on.rectangle")
    }

    private func flashButton(_ button: HoverToolbarButton?, symbol: String) {
        guard let button else { return }
        let cfg = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
        button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        button.contentTintColor = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak button] in
            let origCfg = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .medium)
            button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(origCfg)
            button?.contentTintColor = .labelColor
        }
    }

    private func copyBlock(_ index: Int) {
        guard index < translations.count else { return }
        let text = translations[index].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)

        content?.flashBlockIndex = index
        toolbar?.alphaValue = 1.0
        syncToolbarItems(loading: false, statusText: "已复制该段")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self else { return }
            if self.content?.flashBlockIndex == index {
                self.content?.flashBlockIndex = nil
            }
            if !self.isActiveTranslating {
                self.syncToolbarItems(loading: false, statusText: nil)
                self.scheduleToolbarAutoHide(after: 0.8)
            }
        }
    }

    private func copyText() {
        guard !translations.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translations.joined(separator: "\n"), forType: .string)
    }

    private func copyImage() {
        guard let img = translatedImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
    }
}

@MainActor
final class ImageOverlayController: ObservableObject {
    static let shared = ImageOverlayController()

    @Published private(set) var sessionCount: Int = 0
    private var sessions: [OverlaySession] = []

    private init() {}

    var hasPinned: Bool { !sessions.isEmpty }

    var activeWindowIDs: Set<CGWindowID> {
        var ids = Set<CGWindowID>()
        for s in sessions {
            for id in s.windowIDs { ids.insert(id) }
        }
        return ids
    }

    func present(image: CGImage, rect: CGRect, screen: NSScreen, frozen: FrozenScreen? = nil) {
        let s = OverlaySession(owner: self, image: image, rect: rect, screen: screen, frozen: frozen)
        sessions.append(s)
        sessionCount = sessions.count
        s.start()
    }

    func dismiss() {}

    func closeAllPinned() {
        let all = sessions
        sessions.removeAll()
        sessionCount = 0
        for s in all { s.close() }
    }

    func sessionClosed(_ s: OverlaySession) {
        sessions.removeAll { $0 === s }
        sessionCount = sessions.count
    }
}
