import SwiftUI
import AppKit
import Combine

@MainActor
final class FloatingResultViewModel: ObservableObject {
    @Published var sourceText: String = ""
    @Published var translatedText: String = ""
    @Published var statusText: String = "正在识别..."
    @Published var isLoading: Bool = true
    @Published var errorMessage: String?
    @Published var isMissingConfig: Bool = false
    @Published var isMissingPermission: Bool = false
    @Published var isPinned: Bool = false
    @Published var showSourceText: Bool = false
    @Published var targetLanguage: TargetLanguage = AppSettings.shared.targetLanguage
    @Published var copied: Bool = false

    var capturedImage: CGImage?
    private var currentTask: Task<Void, Never>?

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    func processImage(_ image: CGImage) {
        self.capturedImage = image
        runTranslation()
    }

    func retranslate() {
        runTranslation()
    }

    func copyTranslation() {
        guard !translatedText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translatedText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copied = false
        }
    }

    private func runTranslation() {
        currentTask?.cancel()
        errorMessage = nil
        isMissingConfig = false
        isMissingPermission = false
        translatedText = ""
        isLoading = true

        let settings = AppSettings.shared
        let target = targetLanguage
        let image = capturedImage

        currentTask = Task {
            TranslationActivity.shared.begin()
            defer { TranslationActivity.shared.end() }
            do {
                if settings.captureMode == .visionDirect, let image {
                    statusText = "Vision 翻译中..."
                    try await streamImageTranslation(image: image, target: target, settings: settings)
                } else {
                    if sourceText.isEmpty, let image {
                        statusText = "识别文字中..."
                        let text = try await OCRService.shared.recognizeText(from: image)
                        if Task.isCancelled { return }
                        self.sourceText = text
                    }

                    guard !sourceText.isEmpty else {
                        throw OCRError.noTextFound
                    }

                    statusText = "翻译中..."
                    let stream = LLMService.shared.streamTranslate(
                        text: sourceText,
                        source: .auto,
                        target: target,
                        scene: settings.scene,
                        settings: settings
                    )
                    for try await delta in stream {
                        if Task.isCancelled { return }
                        self.translatedText += delta
                    }
                }

                if !Task.isCancelled {
                    isLoading = false
                    statusText = ""
                    HistoryStore.shared.add(source: sourceText, translation: translatedText, kind: "卡片")
                    if settings.autoCopyResult && !translatedText.isEmpty {
                        copyTranslation()
                    }
                }
            } catch {
                if Task.isCancelled { return }
                isLoading = false
                statusText = ""
                if let llmErr = error as? LLMError, case .notConfigured = llmErr {
                    isMissingConfig = true
                } else if let capErr = error as? ScreenCaptureError, case .permissionDenied = capErr {
                    isMissingPermission = true
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    private func streamImageTranslation(image: CGImage, target: TargetLanguage, settings: AppSettings) async throws {
        let stream = LLMService.shared.streamTranslateImage(
            image,
            source: .auto,
            target: target,
            scene: settings.scene,
            settings: settings
        )
        for try await delta in stream {
            if Task.isCancelled { return }
            self.translatedText += delta
        }
    }
}

@MainActor
final class FloatingResultPanelController: NSObject, NSWindowDelegate {
    static let shared = FloatingResultPanelController()

    private var panel: FloatingPanel?
    private let viewModel = FloatingResultViewModel()
    private var escMonitor: Any?

    var onOpenSettings: (() -> Void)?
    var onExpandToMain: ((String, String) -> Void)?

    private override init() {
        super.init()
    }

    func showCaptureResult(near globalRect: CGRect, on screen: NSScreen, image: CGImage) {
        viewModel.sourceText = ""
        viewModel.targetLanguage = AppSettings.shared.targetLanguage
        viewModel.showSourceText = false
        viewModel.isPinned = true
        presentPanel(near: globalRect, on: screen)
        viewModel.processImage(image)
    }

    func showError(_ error: Error, near globalRect: CGRect, on screen: NSScreen) {
        viewModel.cancel()
        viewModel.sourceText = ""
        viewModel.translatedText = ""
        viewModel.isLoading = false
        viewModel.isMissingConfig = false
        viewModel.isMissingPermission = (error as? ScreenCaptureError).map {
            if case .permissionDenied = $0 { return true }
            return false
        } ?? false
        viewModel.errorMessage = error.localizedDescription
        presentPanel(near: globalRect, on: screen)
    }

    func dismiss() {
        viewModel.cancel()
        if let monitor = escMonitor {
            NSEvent.removeMonitor(monitor)
            escMonitor = nil
        }
        panel?.orderOut(nil)
    }

    private func presentPanel(near rect: CGRect, on screen: NSScreen) {
        let width: CGFloat = 400
        let height: CGFloat = 240

        if panel == nil {
            let p = FloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.delegate = self

            let rootView = FloatingResultView(
                viewModel: viewModel,
                onClose: { [weak self] in self?.dismiss() },
                onOpenSettings: { [weak self] in
                    self?.dismiss()
                    self?.onOpenSettings?()
                },
                onExpandToMain: { [weak self] src, dst in
                    self?.dismiss()
                    self?.onExpandToMain?(src, dst)
                }
            )
            let hosting = NSHostingView(rootView: rootView)
            hosting.wantsLayer = true
            hosting.layer?.cornerRadius = 16
            hosting.layer?.cornerCurve = .continuous
            hosting.layer?.masksToBounds = true
            p.contentView = hosting
            self.panel = p
        }

        guard let panel else { return }

        // Position below selection, or above if not enough space; clamp inside visibleFrame
        let visible = screen.visibleFrame
        var x = rect.minX
        var y = rect.minY - height - 10
        if y < visible.minY + 8 {
            y = rect.maxY + 10
        }
        if y + height > visible.maxY - 8 {
            y = visible.maxY - height - 8
        }
        if x + width > visible.maxX - 8 {
            x = visible.maxX - width - 8
        }
        if x < visible.minX + 8 {
            x = visible.minX + 8
        }

        panel.level = .statusBar
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        panel.orderFrontRegardless()

        installEscMonitor()
    }

    private func installEscMonitor() {
        if let monitor = escMonitor {
            NSEvent.removeMonitor(monitor)
        }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                self?.dismiss()
                return nil
            }
            return event
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !viewModel.isPinned {
            dismiss()
        }
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct FloatingResultView: View {
    @ObservedObject var viewModel: FloatingResultViewModel
    let onClose: () -> Void
    let onOpenSettings: () -> Void
    let onExpandToMain: (String, String) -> Void

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: 16)

            VStack(alignment: .leading, spacing: 0) {
                headerBar
                Divider().opacity(0.35)
                contentBody
                footerBar
            }
        }
        .frame(width: 400, height: 240)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onClose()
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.32), Color.primary.opacity(0.10), Color.white.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text("SnapTranslate")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            Spacer()

            Picker("", selection: $viewModel.targetLanguage) {
                ForEach(TargetLanguage.allCases) { lang in
                    Text(lang.rawValue).tag(lang)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 96)
            .onChange(of: viewModel.targetLanguage) { _, _ in
                viewModel.retranslate()
            }

            Button {
                viewModel.isPinned.toggle()
            } label: {
                Image(systemName: viewModel.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(viewModel.isPinned ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(viewModel.isPinned ? "取消置顶" : "置顶窗口（失焦不关闭）")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var contentBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !viewModel.sourceText.isEmpty && viewModel.showSourceText {
                    Text(viewModel.sourceText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if let error = viewModel.errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.red)
                            .textSelection(.enabled)

                        HStack(spacing: 8) {
                            if viewModel.isMissingConfig {
                                Button("打开 API 设置", action: onOpenSettings)
                                    .controlSize(.small)
                                    .buttonStyle(.borderedProminent)
                            } else if viewModel.isMissingPermission {
                                Button("前往系统设置授权") {
                                    ScreenCaptureService.shared.openScreenRecordingSettings()
                                }
                                .controlSize(.small)
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button("重试") {
                                    viewModel.retranslate()
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                } else if viewModel.translatedText.isEmpty && viewModel.isLoading {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(viewModel.statusText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                } else {
                    Text(viewModel.translatedText)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.primary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            if !viewModel.sourceText.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewModel.showSourceText.toggle()
                    }
                } label: {
                    Label(viewModel.showSourceText ? "收起原文" : "查看原文", systemImage: "doc.plaintext")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if viewModel.isLoading && !viewModel.translatedText.isEmpty {
                ProgressView()
                    .controlSize(.mini)
            }

            Spacer()

            Button {
                onExpandToMain(viewModel.sourceText, viewModel.translatedText)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("在主窗口中打开")

            Button {
                viewModel.copyTranslation()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.copied ? "checkmark" : "doc.on.doc")
                    Text(viewModel.copied ? "已复制" : "复制")
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(viewModel.copied ? Color.green : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.translatedText.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.03))
    }
}
