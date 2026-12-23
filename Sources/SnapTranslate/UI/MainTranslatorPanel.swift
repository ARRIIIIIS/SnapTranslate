import SwiftUI
import AppKit
import Combine

@MainActor
final class MainTranslatorViewModel: ObservableObject {
    @Published var inputText: String = ""
    @Published var outputText: String = ""
    @Published var isTranslating: Bool = false
    @Published var errorMessage: String?
    @Published var copied: Bool = false

    @Published var sourceLanguage: SourceLanguage = AppSettings.shared.sourceLanguage
    @Published var targetLanguage: TargetLanguage = AppSettings.shared.targetLanguage
    @Published var scene: TranslationScene = AppSettings.shared.scene

    private var translateTask: Task<Void, Never>?

    func swapLanguages() {
        guard sourceLanguage != .auto, targetLanguage != .smartZhEn else { return }
        let oldSrc = sourceLanguage
        if let newSrc = SourceLanguage(rawValue: targetLanguage.rawValue),
           let newDst = TargetLanguage(rawValue: oldSrc.rawValue) {
            sourceLanguage = newSrc
            targetLanguage = newDst
            if !outputText.isEmpty {
                inputText = outputText
                translate()
            }
        }
    }

    func translate() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        translateTask?.cancel()
        errorMessage = nil
        outputText = ""
        isTranslating = true

        let src = sourceLanguage
        let dst = targetLanguage
        let scn = scene

        AppSettings.shared.sourceLanguage = src
        AppSettings.shared.targetLanguage = dst
        AppSettings.shared.scene = scn

        translateTask = Task {
            TranslationActivity.shared.begin()
            defer { TranslationActivity.shared.end() }
            do {
                let stream = LLMService.shared.streamTranslate(
                    text: trimmed,
                    source: src,
                    target: dst,
                    scene: scn
                )
                for try await delta in stream {
                    if Task.isCancelled { return }
                    self.outputText += delta
                }
                if !Task.isCancelled {
                    isTranslating = false
                    HistoryStore.shared.add(source: trimmed, translation: outputText, kind: "窗口")
                    if AppSettings.shared.autoCopyResult && !outputText.isEmpty {
                        copyOutput()
                    }
                }
            } catch {
                if Task.isCancelled { return }
                isTranslating = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func clear() {
        translateTask?.cancel()
        inputText = ""
        outputText = ""
        errorMessage = nil
        isTranslating = false
    }

    func copyOutput() {
        guard !outputText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(outputText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copied = false
        }
    }
}

@MainActor
final class MainTranslatorPanelController: NSObject, NSWindowDelegate {
    static let shared = MainTranslatorPanelController()

    private var panel: FloatingPanel?
    let viewModel = MainTranslatorViewModel()
    private var escMonitor: Any?

    var onTriggerCapture: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private override init() {
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show(withSource src: String? = nil, translation dst: String? = nil) {
        if let src { viewModel.inputText = src }
        if let dst { viewModel.outputText = dst }

        if panel == nil {
            let p = FloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                styleMask: [.borderless, .nonactivatingPanel, .resizable],
                backing: .buffered,
                defer: false
            )
            p.minSize = NSSize(width: 480, height: 320)
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.delegate = self

            let rootView = MainTranslatorView(
                viewModel: viewModel,
                onTriggerCapture: { [weak self] in
                    self?.hide()
                    self?.onTriggerCapture?()
                },
                onOpenSettings: { [weak self] in
                    self?.onOpenSettings?()
                },
                onClose: { [weak self] in
                    self?.hide()
                }
            )
            let hosting = NSHostingView(rootView: rootView)
            hosting.wantsLayer = true
            hosting.layer?.cornerRadius = 20
            hosting.layer?.cornerCurve = .continuous
            hosting.layer?.masksToBounds = true
            p.contentView = hosting
            p.center()
            self.panel = p
        }

        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installEscMonitor()
    }

    func hide() {
        if let monitor = escMonitor {
            NSEvent.removeMonitor(monitor)
            escMonitor = nil
        }
        panel?.orderOut(nil)
    }

    private func installEscMonitor() {
        if let monitor = escMonitor {
            NSEvent.removeMonitor(monitor)
        }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            if event.keyCode == 53 { // Esc
                self.hide()
                return nil
            }
            return event
        }
    }
}

private struct MainTranslatorView: View {
    @ObservedObject var viewModel: MainTranslatorViewModel
    @ObservedObject var settings = AppSettings.shared
    let onTriggerCapture: () -> Void
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: 20)

            VStack(spacing: 0) {
                topToolbar
                splitEditorArea
                bottomStatusBar
            }
        }
        .frame(minWidth: 500, minHeight: 340)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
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

    private var topToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Picker("", selection: $viewModel.sourceLanguage) {
                    ForEach(SourceLanguage.allCases) { lang in
                        Text(lang.rawValue).tag(lang)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 94)

                Button {
                    viewModel.swapLanguages()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(viewModel.sourceLanguage == .auto || viewModel.targetLanguage == .smartZhEn)

                Picker("", selection: $viewModel.targetLanguage) {
                    ForEach(TargetLanguage.allCases) { lang in
                        Text(lang.rawValue).tag(lang)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 94)
            }

            Picker("", selection: $viewModel.scene) {
                ForEach(TranslationScene.allCases) { s in
                    Text(s.rawValue).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 172)

            Spacer()

            HStack(spacing: 12) {
                Button(action: onTriggerCapture) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Button(action: onOpenSettings) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 20, height: 20)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var splitEditorArea: some View {
        HStack(spacing: 10) {
            // Left: Source input card
            VStack(alignment: .leading, spacing: 6) {
                QuickTextEditor(
                    text: $viewModel.inputText,
                    placeholder: "输入或粘贴文本…",
                    enterToSubmit: settings.enterToTranslate,
                    onSubmit: { viewModel.translate() }
                )

                HStack {
                    if !viewModel.inputText.isEmpty {
                        Button("清空") {
                            viewModel.clear()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        viewModel.translate()
                    } label: {
                        Text(viewModel.isTranslating ? "翻译中…" : "翻译")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isTranslating)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )

            // Right: Translation output card
            VStack(alignment: .leading, spacing: 6) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let err = viewModel.errorMessage {
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        } else if viewModel.outputText.isEmpty {
                            Text(viewModel.isTranslating ? "翻译中…" : "")
                                .font(.system(size: 13.5))
                                .foregroundStyle(.tertiary)
                        } else {
                            Text(viewModel.outputText)
                                .font(.system(size: 14))
                                .lineSpacing(4)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack {
                    if viewModel.isTranslating {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer()
                    if !viewModel.outputText.isEmpty {
                        Button {
                            viewModel.copyOutput()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: viewModel.copied ? "checkmark" : "doc.on.doc")
                                Text(viewModel.copied ? "已复制" : "复制")
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(viewModel.copied ? Color.green : Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .padding(.horizontal, 12)
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(settings.isConfigured ? Color.green.opacity(0.85) : Color.orange)
                .frame(width: 6, height: 6)
            Text("\(settings.activeProfile.name) · \(settings.modelName)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if !viewModel.inputText.isEmpty {
                Text("\(viewModel.inputText.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct QuickTextEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let enterToSubmit: Bool
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = SubmitTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.placeholderString = placeholder
        textView.enterToSubmit = enterToSubmit
        textView.onSubmit = onSubmit

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? SubmitTextView else { return }
        if textView.string != text {
            textView.string = text
        }
        textView.enterToSubmit = enterToSubmit
        textView.onSubmit = onSubmit
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: QuickTextEditor

        init(_ parent: QuickTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

private final class SubmitTextView: NSTextView {
    var placeholderString: String = ""
    var enterToSubmit: Bool = true
    var onSubmit: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
            let inset = textContainerInset
            placeholderString.draw(at: NSPoint(x: inset.width + 5, y: inset.height), withAttributes: attrs)
        }
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = (event.keyCode == 36 || event.keyCode == 76)
        if isReturn {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.contains(.command) {
                onSubmit?()
                return
            }
            if enterToSubmit && !flags.contains(.shift) && !hasMarkedText() {
                onSubmit?()
                return
            }
        }
        super.keyDown(with: event)
    }
}
