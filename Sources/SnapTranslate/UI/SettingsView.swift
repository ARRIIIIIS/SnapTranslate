import SwiftUI
import AppKit

final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    private init() {}

    func show() {
        if window == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "SnapTranslate 设置"
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: SettingsView())
            win.center()
            self.window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showModelsTab() {
        UserDefaults.standard.set(1, forKey: "st_settingsTab")
        show()
    }
}

struct SettingsView: View {
    @AppStorage("st_settingsTab") private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsTab()
                .tabItem { Label("通用", systemImage: "gearshape") }
                .tag(0)
            ModelsSettingsTab()
                .tabItem { Label("模型", systemImage: "cpu") }
                .tag(1)
            HistorySettingsTab()
                .tabItem { Label("历史", systemImage: "clock.arrow.circlepath") }
                .tag(2)
            AboutSettingsTab()
                .tabItem { Label("关于", systemImage: "info.circle") }
                .tag(3)
        }
        .frame(width: 700, height: 520)
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("快捷键") {
                HStack {
                    Text("框选 / 窗口翻译")
                    Spacer()
                    HotKeyRecorder(combo: $settings.hotkeyCapture)
                }
                HStack {
                    Text("打开翻译窗口")
                    Spacer()
                    HotKeyRecorder(combo: $settings.hotkeyMain)
                }
            }

            Section("截图翻译") {
                Picker("结果呈现", selection: $settings.resultMode) {
                    ForEach(ResultMode.allCases) { Text($0.title).tag($0) }
                }
                Picker("目标语言", selection: $settings.targetLanguage) {
                    ForEach(TargetLanguage.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("翻译风格", selection: $settings.scene) {
                    ForEach(TranslationScene.allCases) { Text($0.rawValue).tag($0) }
                }
                if settings.resultMode == .card {
                    Picker("文字卡片识别方式", selection: $settings.captureMode) {
                        ForEach(CaptureMode.allCases) { Text($0.title).tag($0) }
                    }
                }
            }

            Section("行为") {
                Toggle("翻译完成后自动复制译文", isOn: $settings.autoCopyResult)
                Toggle("主窗口按 Enter 直接翻译（Shift+Enter 换行）", isOn: $settings.enterToTranslate)
                Toggle("保存翻译历史（仅存本机）", isOn: $settings.saveHistory)
                Toggle("登录时自动启动", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.launchAtLogin = $0 }
                ))
                VStack(alignment: .leading, spacing: 4) {
                    Text("附加提示词（可选）")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("例如：保留专业英文缩写不翻译", text: $settings.customSystemPrompt)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Hotkey recorder

private struct HotKeyRecorder: View {
    @Binding var combo: HotKeyCombo
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "按下新的快捷键…" : combo.label)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .frame(minWidth: 120)
        }
        .buttonStyle(.bordered)
        .tint(recording ? .accentColor : nil)
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option) else {
                NSSound.beep()
                return nil
            }

            var carbon: UInt32 = 0
            var label = ""
            if flags.contains(.control) { carbon |= 4096; label += "⌃" }
            if flags.contains(.option) { carbon |= 2048; label += "⌥" }
            if flags.contains(.shift) { carbon |= 512; label += "⇧" }
            if flags.contains(.command) { carbon |= 256; label += "⌘" }
            label += keyName(event)

            combo = HotKeyCombo(keyCode: UInt32(event.keyCode), modifiers: carbon, label: label)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    private func keyName(_ event: NSEvent) -> String {
        switch event.keyCode {
        case 49: return "Space"
        case 36: return "↩"
        case 48: return "⇥"
        case 51: return "⌫"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            let s = (event.charactersIgnoringModifiers ?? "").uppercased()
            return s.isEmpty ? "Key\(event.keyCode)" : s
        }
    }
}

// MARK: - Models

private struct ModelsSettingsTab: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var selection: String = AppSettings.shared.activeProfileID
    @State private var availableModels: [String] = []
    @State private var status: String?
    @State private var statusOK = true
    @State private var busy = false

    private var profileIndex: Int? {
        settings.profiles.firstIndex { $0.id == selection }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .onAppear { selection = settings.activeProfileID }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(settings.profiles) { p in
                    HStack {
                        Image(systemName: p.id == settings.activeProfileID ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(p.id == settings.activeProfileID ? Color.accentColor : Color.secondary)
                            .onTapGesture { settings.activeProfileID = p.id }
                        Text(p.name).lineLimit(1)
                    }
                    .tag(p.id)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: selection) { _, _ in
                availableModels = []
                status = nil
            }

            Divider()
            HStack {
                Menu {
                    ForEach(ProfileTemplate.all) { t in
                        Button(t.name) {
                            let p = t.makeProfile()
                            settings.addProfile(p)
                            selection = p.id
                        }
                    }
                    Divider()
                    Button("自定义") {
                        let p = ModelProfile(name: "自定义", baseURL: "http://localhost:11434/v1", model: "")
                        settings.addProfile(p)
                        selection = p.id
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 34)

                Button {
                    if let id = profileIndex.map({ settings.profiles[$0].id }) {
                        settings.removeProfile(id)
                        selection = settings.activeProfileID
                    }
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .disabled(settings.profiles.count <= 1)
                Spacer()
            }
            .padding(8)
        }
        .frame(width: 200)
    }

    @ViewBuilder
    private var detail: some View {
        if let idx = profileIndex {
            let id = settings.profiles[idx].id
            Form {
                Section("连接") {
                    TextField("名称", text: $settings.profiles[idx].name)
                    TextField("Base URL", text: $settings.profiles[idx].baseURL)
                    SecureField("API Key（本地服务可留空）", text: Binding(
                        get: { settings.apiKey(for: id) },
                        set: { settings.setAPIKey($0, for: id) }
                    ))
                    HStack {
                        TextField("模型", text: $settings.profiles[idx].model)
                        Menu {
                            if availableModels.isEmpty {
                                Text("点击右侧刷新获取")
                            }
                            ForEach(availableModels, id: \.self) { m in
                                Button(m) { settings.profiles[idx].model = m }
                            }
                        } label: {
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 28)
                        .disabled(availableModels.isEmpty)
                        Button {
                            refreshModels(idx)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("从服务获取模型列表")
                    }
                }

                Section("参数") {
                    Toggle("关闭模型思考（发送 reasoning_effort=none，Qwen3 等推理模型快 10 倍以上）", isOn: $settings.profiles[idx].disableThinking)
                    HStack {
                        Text("Temperature")
                        Slider(value: $settings.temperature, in: 0...1, step: 0.1)
                        Text(String(format: "%.1f", settings.temperature))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .trailing)
                    }
                }

                Section {
                    HStack {
                        Button(settings.activeProfileID == id ? "当前使用中" : "设为当前模型") {
                            settings.activeProfileID = id
                        }
                        .disabled(settings.activeProfileID == id)

                        Button {
                            test(id)
                        } label: {
                            if busy { ProgressView().controlSize(.small) } else { Text("测试连接") }
                        }
                        .disabled(busy)

                        if let status {
                            Text(status)
                                .font(.system(size: 12))
                                .foregroundStyle(statusOK ? .green : .red)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            Text("请选择一个模型配置").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func refreshModels(_ idx: Int) {
        let p = settings.profiles[idx]
        busy = true
        status = nil
        Task {
            do {
                let models = try await LLMService.shared.fetchModels(baseURL: p.baseURL, apiKey: settings.apiKey(for: p.id))
                await MainActor.run {
                    availableModels = models
                    busy = false
                    statusOK = true
                    status = models.isEmpty ? "服务未返回模型" : "获取到 \(models.count) 个模型"
                }
            } catch {
                await MainActor.run {
                    busy = false
                    statusOK = false
                    status = error.localizedDescription
                }
            }
        }
    }

    private func test(_ id: String) {
        guard let profile = settings.profiles.first(where: { $0.id == id }) else { return }
        let key = settings.apiKey(for: id)
        let temp = settings.temperature
        busy = true
        status = nil
        Task {
            do {
                let r = try await LLMService.shared.testConnection(
                    baseURL: profile.baseURL,
                    apiKey: key,
                    model: profile.model,
                    temperature: temp,
                    disableThinking: profile.disableThinking
                )
                await MainActor.run {
                    busy = false
                    statusOK = true
                    status = "连接成功（\(r.model)，\(r.latencyMs) ms）"
                }
            } catch {
                await MainActor.run {
                    busy = false
                    statusOK = false
                    status = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - History

private struct HistorySettingsTab: View {
    @ObservedObject private var store = HistoryStore.shared

    var body: some View {
        VStack(spacing: 0) {
            if store.entries.isEmpty {
                Text("暂无翻译历史")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.entries) { e in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(e.kind)
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                                Text(e.date, style: .time)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(e.translation, forType: .string)
                                } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless)
                                .help("复制译文")
                                Button {
                                    store.remove(e.id)
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                            }
                            Text(e.source)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Text(e.translation)
                                .font(.system(size: 13))
                                .lineLimit(3)
                        }
                        .padding(.vertical, 3)
                    }
                }
                Divider()
                HStack {
                    Text("共 \(store.entries.count) 条").foregroundStyle(.secondary).font(.system(size: 12))
                    Spacer()
                    Button("清空历史", role: .destructive) { store.clear() }
                }
                .padding(10)
            }
        }
    }
}

// MARK: - About

private struct AboutSettingsTab: View {
    var body: some View {
        VStack(spacing: 10) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 96, height: 96)
            }
            Text("SnapTranslate").font(.system(size: 22, weight: .semibold))
            Text("版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("截图即译，译文原位覆盖。API Key 保存在系统钥匙串，翻译历史仅存本机。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
