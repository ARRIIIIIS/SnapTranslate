import SwiftUI
import AppKit
import Combine

@MainActor
final class MenuBarPopoverViewModel: ObservableObject {
    @Published var quickInput: String = ""
    @Published var quickOutput: String = ""
    @Published var quickError: String?
    @Published var isQuickTranslating: Bool = false
    @Published var quickCopied: Bool = false
    @Published var copiedHistoryID: UUID?

    @Published var probeOnline: Bool?
    @Published var probeDetail: String = ""

    private var quickTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?

    func probeActiveProfile() {
        probeTask?.cancel()
        let settings = AppSettings.shared
        let profile = settings.activeProfile
        let key = settings.apiKey(for: profile.id)
        probeOnline = nil
        probeDetail = profile.model

        guard settings.isConfigured else {
            probeOnline = false
            probeDetail = "未配置模型"
            return
        }

        probeTask = Task {
            if profile.isLocal {
                await settings.autoSelectLocalModel()
            }
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let models = try await LLMService.shared.fetchModels(baseURL: profile.baseURL, apiKey: key)
                if Task.isCancelled { return }
                let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
                let currentModel = AppSettings.shared.modelName
                probeOnline = true
                probeDetail = models.isEmpty ? "\(currentModel) · \(ms)ms" : "\(currentModel) · 在线 \(ms)ms"
            } catch {
                if Task.isCancelled { return }
                // Some OpenAI-compatible gateways disable GET /models; only mark offline for local endpoints
                if profile.isLocal {
                    probeOnline = false
                    probeDetail = "本地服务未启动"
                } else {
                    probeOnline = true
                    probeDetail = AppSettings.shared.modelName
                }
            }
        }
    }

    func submitQuickTranslate() {
        let trimmed = quickInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        quickTask?.cancel()
        quickOutput = ""
        quickError = nil
        isQuickTranslating = true
        TranslationActivity.shared.begin()

        let settings = AppSettings.shared
        let target = settings.targetLanguage
        let scene = settings.scene

        quickTask = Task {
            defer { TranslationActivity.shared.end() }
            do {
                let stream = LLMService.shared.streamTranslate(
                    text: trimmed,
                    source: .auto,
                    target: target,
                    scene: scene,
                    settings: settings
                )
                for try await delta in stream {
                    if Task.isCancelled { return }
                    self.quickOutput += delta
                }
                if !Task.isCancelled {
                    isQuickTranslating = false
                    HistoryStore.shared.add(source: trimmed, translation: quickOutput, kind: "速查")
                    if settings.autoCopyResult && !quickOutput.isEmpty {
                        copyQuickOutput()
                    }
                }
            } catch {
                if Task.isCancelled { return }
                isQuickTranslating = false
                quickError = error.localizedDescription
            }
        }
    }

    func clearQuick() {
        quickTask?.cancel()
        quickInput = ""
        quickOutput = ""
        quickError = nil
        isQuickTranslating = false
    }

    func copyQuickOutput() {
        guard !quickOutput.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(quickOutput, forType: .string)
        quickCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.quickCopied = false
        }
    }

    func copyHistory(_ entry: HistoryEntry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.translation, forType: .string)
        copiedHistoryID = entry.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            if self?.copiedHistoryID == entry.id {
                self?.copiedHistoryID = nil
            }
        }
    }
}

private final class AutoSizingHostingView<Content: View>: NSHostingView<Content> {
    var onIntrinsicHeightChanged: ((CGFloat) -> Void)?
    private var lastHeight: CGFloat = 0

    override func layout() {
        super.layout()
        let h = fittingSize.height
        if abs(h - lastHeight) > 0.5 {
            lastHeight = h
            onIntrinsicHeightChanged?(h)
        }
    }
}

@MainActor
final class MenuBarPopoverController: NSObject, NSWindowDelegate {
    static let shared = MenuBarPopoverController()

    private var panel: FloatingPanel?
    private let viewModel = MenuBarPopoverViewModel()
    private var escMonitor: Any?
    private var topAnchorY: CGFloat = 0
    private let panelWidth: CGFloat = 344

    var onTriggerCapture: (() -> Void)?
    var onOpenMainWindow: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?

    private override init() {
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if isVisible {
            dismiss()
        } else {
            show(relativeTo: button)
        }
    }

    func show(relativeTo button: NSStatusBarButton) {
        let width = panelWidth

        if panel == nil {
            let p = FloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: 420),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .popUpMenu
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.delegate = self

            let root = MenuBarPopoverView(
                viewModel: viewModel,
                onTriggerCapture: { [weak self] in
                    self?.dismiss()
                    self?.onTriggerCapture?()
                },
                onOpenMainWindow: { [weak self] in
                    self?.dismiss()
                    self?.onOpenMainWindow?()
                },
                onOpenSettings: { [weak self] in
                    self?.dismiss()
                    self?.onOpenSettings?()
                },
                onQuit: { [weak self] in
                    self?.dismiss()
                    self?.onQuit?()
                }
            )
            let hosting = AutoSizingHostingView(rootView: root)
            hosting.wantsLayer = true
            hosting.layer?.cornerRadius = 18
            hosting.layer?.cornerCurve = .continuous
            hosting.layer?.masksToBounds = true
            hosting.onIntrinsicHeightChanged = { [weak self] newHeight in
                self?.resizeKeepingTopAnchor(newHeight)
            }
            p.contentView = hosting
            self.panel = p
        }

        guard let panel, let contentView = panel.contentView else { return }
        viewModel.probeActiveProfile()

        contentView.layoutSubtreeIfNeeded()
        let fittingH = max(260, min(620, contentView.fittingSize.height))

        let btnRect = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
            ?? CGRect(x: NSEvent.mouseLocation.x - 12, y: NSEvent.mouseLocation.y - 12, width: 24, height: 24)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(btnRect) }) ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame

        var x = btnRect.midX - width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - width - 8)
        topAnchorY = btnRect.minY - 6
        let y = topAnchorY - fittingH

        panel.setFrame(NSRect(x: x, y: y, width: width, height: fittingH), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installEscMonitor()
    }

    private func resizeKeepingTopAnchor(_ rawHeight: CGFloat) {
        guard let panel, panel.isVisible, topAnchorY > 0 else { return }
        let h = max(260, min(620, rawHeight.rounded()))
        let old = panel.frame
        guard abs(old.height - h) > 0.5 else { return }
        panel.setFrame(NSRect(x: old.minX, y: topAnchorY - h, width: panelWidth, height: h), display: true)
    }

    func dismiss() {
        if let m = escMonitor {
            NSEvent.removeMonitor(m)
            escMonitor = nil
        }
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss()
    }

    private func installEscMonitor() {
        if let m = escMonitor { NSEvent.removeMonitor(m) }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == 53 {
                self.dismiss()
                return nil
            }
            return event
        }
    }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: MenuBarPopoverViewModel
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var activity = TranslationActivity.shared
    @ObservedObject private var overlays = ImageOverlayController.shared
    @ObservedObject private var history = HistoryStore.shared

    let onTriggerCapture: () -> Void
    let onOpenMainWindow: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: 18)

            VStack(alignment: .leading, spacing: 11) {
                headerRow
                profileCapsules
                actionTiles
                quickLookupCard
                flatControlsCard
                if !history.entries.isEmpty {
                    recentHistorySection
                }
            }
            .padding(13)
        }
        .frame(width: 344)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.34), Color.primary.opacity(0.10), Color.white.opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    // MARK: 1. Header

    private var headerRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 7.5, height: 7.5)

            VStack(alignment: .leading, spacing: 1) {
                Text("SnapTranslate")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(activity.isTranslating ? "正在翻译 (\(activity.activeCount))…" : viewModel.probeDetail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button(action: onOpenSettings) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("设置")

            Button(action: onQuit) {
                Image(systemName: "power")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("退出")
        }
    }

    private var statusDotColor: Color {
        if activity.isTranslating { return .accentColor }
        switch viewModel.probeOnline {
        case .some(true): return .green
        case .some(false): return .orange
        case .none: return .gray.opacity(0.6)
        }
    }

    // MARK: 2. Profile Switcher Capsules

    private var profileCapsules: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(settings.profiles) { p in
                    let isSelected = (p.id == settings.activeProfileID)
                    Button {
                        settings.activeProfileID = p.id
                        viewModel.probeActiveProfile()
                    } label: {
                        Text(p.name)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.82))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Color.accentColor : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 3. Primary Action Tiles

    private var actionTiles: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                actionTile(
                    icon: "viewfinder",
                    title: "截图翻译",
                    shortcut: settings.hotkeyCapture.label,
                    prominent: true,
                    action: onTriggerCapture
                )
                actionTile(
                    icon: "macwindow",
                    title: "翻译窗口",
                    shortcut: settings.hotkeyMain.label,
                    prominent: false,
                    action: onOpenMainWindow
                )
            }

            if overlays.sessionCount > 0 {
                Button {
                    overlays.closeAllPinned()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                        Text("关闭全部悬浮译图（\(overlays.sessionCount)）")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actionTile(icon: String, title: String, shortcut: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(prominent ? Color.accentColor : Color.primary)
                    .frame(width: 26, height: 26)
                    .background(
                        (prominent ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07)),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(shortcut)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 4. Quick Lookup Input

    private var quickLookupCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)

                TextField("速查单词或短句，回车即译…", text: $viewModel.quickInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit {
                        viewModel.submitQuickTranslate()
                    }

                if !viewModel.quickInput.isEmpty {
                    Button {
                        viewModel.clearQuick()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if viewModel.isQuickTranslating || !viewModel.quickOutput.isEmpty || viewModel.quickError != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let err = viewModel.quickError {
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.red)
                    } else if viewModel.quickOutput.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("翻译中…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(viewModel.quickOutput)
                            .font(.system(size: 12.5))
                            .lineSpacing(2.5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack {
                            Spacer()
                            Button {
                                viewModel.copyQuickOutput()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: viewModel.quickCopied ? "checkmark" : "doc.on.doc")
                                    Text(viewModel.quickCopied ? "已复制" : "复制")
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(viewModel.quickCopied ? Color.green : Color.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(9)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    // MARK: 5. Flat Direct Controls (Zero Submenus)

    private var flatControlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("呈现")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)

                Picker("", selection: $settings.resultMode) {
                    ForEach(ResultMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            HStack {
                Text("语种")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach([TargetLanguage.smartZhEn, .zhCN, .en, .ja, .ko]) { lang in
                            let active = (settings.targetLanguage == lang)
                            Button {
                                settings.targetLanguage = lang
                            } label: {
                                Text(lang.rawValue)
                                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        active ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 6. Recent 3 History Items

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("最近记录")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 2)

            ForEach(Array(history.entries.prefix(3))) { entry in
                let copied = (viewModel.copiedHistoryID == entry.id)
                Button {
                    viewModel.copyHistory(entry)
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(entry.translation)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(entry.source)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(copied ? Color.green : Color.secondary.opacity(0.6))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
