import AppKit
import Carbon
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var hotkeyObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenuForEditShortcuts()
        setupStatusBar()
        registerHotKeys()
        setupWiring()

        hotkeyObserver = NotificationCenter.default.addObserver(forName: .hotkeysChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.registerHotKeys() }
        }

        TranslationActivity.shared.$activeCount
            .receive(on: RunLoop.main)
            .sink { [weak self] count in
                self?.statusItem?.button?.image = self?.menuBarIcon(active: count > 0)
            }
            .store(in: &cancellables)

        AppSettings.shared.$activeProfileID
            .removeDuplicates()
            .sink { _ in
                Task { await AppSettings.shared.autoSelectLocalModel() }
            }
            .store(in: &cancellables)

        OCRService.shared.warmUp()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyManager.shared.unregisterAll()
    }

    // MARK: Status Bar (Retina Dual-Bubble Icon + Left/Right Click Split)

    private func menuBarIcon(active: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 19, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            func bubble(_ r: CGRect, radius: CGFloat, tailLeft: Bool) -> NSBezierPath {
                let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
                let tail = NSBezierPath()
                if tailLeft {
                    tail.move(to: CGPoint(x: r.minX + 2.0, y: r.minY + 0.6))
                    tail.line(to: CGPoint(x: r.minX + 0.8, y: r.minY - 2.1))
                    tail.line(to: CGPoint(x: r.minX + 4.4, y: r.minY + 0.6))
                } else {
                    tail.move(to: CGPoint(x: r.maxX - 2.0, y: r.minY + 0.6))
                    tail.line(to: CGPoint(x: r.maxX - 0.8, y: r.minY - 2.1))
                    tail.line(to: CGPoint(x: r.maxX - 4.4, y: r.minY + 0.6))
                }
                tail.close()
                p.append(tail)
                return p
            }

            // Back speech bubble (crisp outline)
            let backRect = CGRect(x: 1.4, y: 8.2, width: 9.8, height: 7.8)
            let back = bubble(backRect, radius: 2.8, tailLeft: true)
            back.lineWidth = 1.4
            back.lineJoinStyle = .round
            back.stroke()

            // Negative-space halo around front bubble so the two bubbles interlock cleanly
            let frontRect = CGRect(x: 7.2, y: 3.2, width: 10.2, height: 8.0)
            let front = bubble(frontRect, radius: 2.9, tailLeft: false)
            NSGraphicsContext.current?.compositingOperation = .clear
            let halo = NSBezierPath(roundedRect: frontRect.insetBy(dx: -1.1, dy: -1.1), xRadius: 3.6, yRadius: 3.6)
            halo.fill()

            // Front speech bubble (solid fill)
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            front.fill()

            // Subtle glyph bar cutout inside front bubble
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(roundedRect: CGRect(x: 9.7, y: 7.3, width: 5.2, height: 1.25), xRadius: 0.6, yRadius: 0.6).fill()
            NSBezierPath(roundedRect: CGRect(x: 9.7, y: 5.3, width: 3.4, height: 1.25), xRadius: 0.6, yRadius: 0.6).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver

            // Live background-translation dot (top-right corner)
            if active {
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: CGRect(x: 13.8, y: 12.6, width: 4.8, height: 4.8)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: CGRect(x: 14.5, y: 13.3, width: 3.4, height: 3.4)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = menuBarIcon(active: false)
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseUp) || (event?.modifierFlags.contains(.option) == true)

        if isRightClick {
            MenuBarPopoverController.shared.dismiss()
            showQuickContextMenu(from: sender)
        } else {
            MenuBarPopoverController.shared.toggle(relativeTo: sender)
        }
    }

    // MARK: Right-Click Native Minimal Menu

    private func showQuickContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        let settings = AppSettings.shared
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)

        func makeItem(_ title: String, symbol: String, action: Selector, combo: HotKeyCombo? = nil, keyEq: String = "", mask: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
            let ke: String
            let mods: NSEvent.ModifierFlags
            if let combo {
                (ke, mods) = menuKeyEquivalent(for: combo)
            } else {
                ke = keyEq
                mods = keyEq.isEmpty ? [] : mask
            }
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ke)
            item.keyEquivalentModifierMask = mods
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(iconCfg)
            return item
        }

        menu.addItem(makeItem("截图翻译", symbol: "viewfinder", action: #selector(menuTriggerCapture), combo: settings.hotkeyCapture))
        menu.addItem(makeItem("打开翻译窗口", symbol: "macwindow", action: #selector(menuToggleMain), combo: settings.hotkeyMain))

        let count = ImageOverlayController.shared.sessionCount
        if count > 0 {
            menu.addItem(makeItem("关闭全部悬浮译图（\(count)）", symbol: "xmark.circle", action: #selector(menuClosePinned)))
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("设置…", symbol: "slider.horizontal.3", action: #selector(menuOpenSettings), keyEq: ","))
        menu.addItem(makeItem("退出 SnapTranslate", symbol: "power", action: #selector(menuQuit), keyEq: "q"))

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    private func menuKeyEquivalent(for combo: HotKeyCombo) -> (String, NSEvent.ModifierFlags) {
        var mask: NSEvent.ModifierFlags = []
        if (combo.modifiers & UInt32(cmdKey)) != 0 { mask.insert(.command) }
        if (combo.modifiers & UInt32(shiftKey)) != 0 { mask.insert(.shift) }
        if (combo.modifiers & UInt32(optionKey)) != 0 { mask.insert(.option) }
        if (combo.modifiers & UInt32(controlKey)) != 0 { mask.insert(.control) }

        let stripped = combo.label
            .replacingOccurrences(of: "⌘", with: "")
            .replacingOccurrences(of: "⇧", with: "")
            .replacingOccurrences(of: "⌥", with: "")
            .replacingOccurrences(of: "⌃", with: "")
            .lowercased()
        let key = stripped.count == 1 ? stripped : ""
        return (key, key.isEmpty ? [] : mask)
    }

    // MARK: Hotkeys & Wiring

    private func registerHotKeys() {
        let s = AppSettings.shared
        HotKeyManager.shared.unregisterAll()
        HotKeyManager.shared.register(id: 1, keyCode: s.hotkeyCapture.keyCode, modifiers: s.hotkeyCapture.modifiers) { [weak self] in
            self?.triggerCaptureTranslation()
        }
        HotKeyManager.shared.register(id: 2, keyCode: s.hotkeyMain.keyCode, modifiers: s.hotkeyMain.modifiers) {
            MainTranslatorPanelController.shared.toggle()
        }
    }

    private func setupWiring() {
        MenuBarPopoverController.shared.onTriggerCapture = { [weak self] in
            self?.triggerCaptureTranslation()
        }
        MenuBarPopoverController.shared.onOpenMainWindow = {
            MainTranslatorPanelController.shared.show()
        }
        MenuBarPopoverController.shared.onOpenSettings = {
            SettingsWindowController.shared.show()
        }
        MenuBarPopoverController.shared.onQuit = {
            NSApp.terminate(nil)
        }

        FloatingResultPanelController.shared.onOpenSettings = {
            SettingsWindowController.shared.showModelsTab()
        }
        FloatingResultPanelController.shared.onExpandToMain = { src, dst in
            MainTranslatorPanelController.shared.show(withSource: src, translation: dst)
        }
        MainTranslatorPanelController.shared.onTriggerCapture = { [weak self] in
            self?.triggerCaptureTranslation()
        }
        MainTranslatorPanelController.shared.onOpenSettings = {
            SettingsWindowController.shared.show()
        }
    }

    private func triggerCaptureTranslation() {
        MenuBarPopoverController.shared.dismiss()
        let windows = WindowDetector.onScreenWindows()
        let excluded = ImageOverlayController.shared.activeWindowIDs
        FloatingResultPanelController.shared.dismiss()
        ImageOverlayController.shared.dismiss()

        Task { @MainActor in
            do {
                let frozenScreens = try await ScreenCaptureService.shared.freezeAllScreens(excludingWindowIDs: excluded)
                CaptureOverlayCoordinator.shared.beginCapture(frozenScreens: frozenScreens, windows: windows) { result in
                    guard let (rect, frozen) = result else { return }
                    guard let cgImage = frozen.crop(globalRect: rect) else { return }
                    if AppSettings.shared.resultMode == .card {
                        FloatingResultPanelController.shared.showCaptureResult(near: rect, on: frozen.screen, image: cgImage)
                    } else {
                        ImageOverlayController.shared.present(image: cgImage, rect: rect, screen: frozen.screen, frozen: frozen)
                    }
                }
            } catch {
                let mouse = NSEvent.mouseLocation
                let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens[0]
                let anchor = CGRect(x: mouse.x - 20, y: mouse.y - 20, width: 40, height: 40)
                FloatingResultPanelController.shared.showError(error, near: anchor, on: screen)
            }
        }
    }

    private func setupMainMenuForEditShortcuts() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
    }

    // MARK: Menu Actions

    @objc private func menuTriggerCapture() { triggerCaptureTranslation() }
    @objc private func menuToggleMain() { MainTranslatorPanelController.shared.toggle() }
    @objc private func menuOpenSettings() { SettingsWindowController.shared.show() }
    @objc private func menuClosePinned() { ImageOverlayController.shared.closeAllPinned() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
