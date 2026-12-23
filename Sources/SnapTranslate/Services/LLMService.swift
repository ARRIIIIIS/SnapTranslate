import Foundation
import AppKit

enum LLMError: LocalizedError {
    case notConfigured
    case invalidURL
    case httpError(Int, String)
    case emptyResponse
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "请先在设置中填写 API 地址和模型名称"
        case .invalidURL:
            return "API 地址格式无效"
        case .httpError(let code, let detail):
            switch code {
            case 401, 403: return "API Key 无效或无权限（\(detail)）"
            case 404: return "接口或模型不存在，请检查地址与模型名（\(detail)）"
            case 429: return "请求过于频繁或额度不足（\(detail)）"
            case 500...599: return "服务端错误 \(code)（\(detail)）"
            default: return "请求失败 \(code)：\(detail)"
            }
        case .emptyResponse:
            return "模型未返回有效内容"
        case .network(let msg):
            return msg
        }
    }
}

/// Removes `<think>…</think>` reasoning blocks from a streamed response.
struct ThinkFilter {
    private var buffer = ""
    private var inThink = false

    mutating func feed(_ s: String) -> String {
        buffer += s
        var out = ""
        while true {
            if inThink {
                if let r = buffer.range(of: "</think>") {
                    buffer = String(buffer[r.upperBound...])
                    inThink = false
                    while buffer.hasPrefix("\n") { buffer.removeFirst() }
                } else {
                    if buffer.count > 8 { buffer = String(buffer.suffix(8)) }
                    break
                }
            } else {
                if let r = buffer.range(of: "<think>") {
                    out += buffer[..<r.lowerBound]
                    buffer = String(buffer[r.upperBound...])
                    inThink = true
                } else {
                    let tag = "<think>"
                    var hold = 0
                    var k = min(tag.count - 1, buffer.count)
                    while k >= 1 {
                        if buffer.hasSuffix(String(tag.prefix(k))) { hold = k; break }
                        k -= 1
                    }
                    out += buffer.dropLast(hold)
                    buffer = String(buffer.suffix(hold))
                    break
                }
            }
        }
        return out
    }

    mutating func flush() -> String {
        let r = inThink ? "" : buffer
        buffer = ""
        return r
    }
}

final class LLMService {
    static let shared = LLMService()

    private let session: URLSession
    private let cacheLock = NSLock()
    private var lineCache: [String: String] = [:]
    private var unsupportedNoThinkKeys: Set<String> = []

    private static let numberedLineRegex = try! NSRegularExpression(pattern: #"^\s*(\d+)\s*[\.\|、:：]\s*(.*)$"#)

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 180
        config.httpMaximumConnectionsPerHost = 12
        self.session = URLSession(configuration: config)
    }

    // MARK: Public API

    func streamTranslate(
        text: String,
        source: SourceLanguage,
        target: TargetLanguage,
        scene: TranslationScene,
        settings: AppSettings = .shared
    ) -> AsyncThrowingStream<String, Error> {
        let resolvedTarget = resolveTarget(target, for: text)
        let systemPrompt = buildSystemPrompt(source: source, target: resolvedTarget, scene: scene, custom: settings.customSystemPrompt)
        let messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": text]
        ]
        return streamChatCompletions(messages: messages, settings: settings)
    }

    func streamTranslateImage(
        _ cgImage: CGImage,
        source: SourceLanguage,
        target: TargetLanguage,
        scene: TranslationScene,
        settings: AppSettings = .shared
    ) -> AsyncThrowingStream<String, Error> {
        guard let dataURL = encodePNGBase64(cgImage) else {
            return AsyncThrowingStream { $0.finish(throwing: LLMError.emptyResponse) }
        }

        let systemPrompt = buildSystemPrompt(source: source, target: target, scene: scene, custom: settings.customSystemPrompt)
        let userContent: [[String: Any]] = [
            ["type": "text", "text": "请识别图片中的全部文字并直接输出翻译结果。"],
            ["type": "image_url", "image_url": ["url": dataURL]]
        ]
        let messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": userContent]
        ]
        return streamChatCompletions(messages: messages, settings: settings)
    }

    /// Translates screen text blocks with per-line caching, local 0ms noise filtering, and live line-by-line streaming callbacks.
    func translateLines(
        _ lines: [String],
        target: TargetLanguage,
        scene: TranslationScene,
        settings: AppSettings = .shared,
        onLine: (@Sendable (Int, String) -> Void)? = nil
    ) async throws -> [String] {
        guard !lines.isEmpty else { return [] }

        var results = lines
        var pendingZhIndices: [Int] = []
        var pendingOtherIndices: [Int] = []
        let cachePrefix = "\(settings.activeProfileID)|\(settings.modelName)|\(scene.rawValue)|\(settings.customSystemPrompt)|"

        for (i, line) in lines.enumerated() {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let dirTarget: TargetLanguage
            if target == .smartZhEn {
                dirTarget = isPredominantlyChinese(clean) ? .en : .zhCN
            } else {
                dirTarget = target
            }

            if shouldSkipTranslation(clean, target: dirTarget) {
                continue
            }

            let key = cachePrefix + dirTarget.rawValue + "|" + clean
            if let hit = lineCacheGet(key) {
                results[i] = hit
                onLine?(i, hit)
                continue
            }

            if dirTarget == .en && target == .smartZhEn {
                pendingZhIndices.append(i)
            } else {
                pendingOtherIndices.append(i)
            }
        }

        if pendingZhIndices.isEmpty && pendingOtherIndices.isEmpty {
            return results
        }

        if target == .smartZhEn {
            if pendingZhIndices.isEmpty {
                let sub = try await streamSingleDirection(
                    indices: pendingOtherIndices, allLines: lines, target: .zhCN,
                    scene: scene, cachePrefix: cachePrefix, settings: settings, onLine: onLine
                )
                for (k, idx) in pendingOtherIndices.enumerated() where k < sub.count { results[idx] = sub[k] }
            } else if pendingOtherIndices.isEmpty {
                let sub = try await streamSingleDirection(
                    indices: pendingZhIndices, allLines: lines, target: .en,
                    scene: scene, cachePrefix: cachePrefix, settings: settings, onLine: onLine
                )
                for (k, idx) in pendingZhIndices.enumerated() where k < sub.count { results[idx] = sub[k] }
            } else {
                let zhIdx = pendingZhIndices
                let otherIdx = pendingOtherIndices
                async let rEn = streamSingleDirection(
                    indices: zhIdx, allLines: lines, target: .en,
                    scene: scene, cachePrefix: cachePrefix, settings: settings, onLine: onLine
                )
                async let rZh = streamSingleDirection(
                    indices: otherIdx, allLines: lines, target: .zhCN,
                    scene: scene, cachePrefix: cachePrefix, settings: settings, onLine: onLine
                )
                let (enOut, zhOut) = try await (rEn, rZh)
                for (k, idx) in zhIdx.enumerated() where k < enOut.count { results[idx] = enOut[k] }
                for (k, idx) in otherIdx.enumerated() where k < zhOut.count { results[idx] = zhOut[k] }
            }
        } else {
            let allPending = pendingOtherIndices
            let sub = try await streamSingleDirection(
                indices: allPending, allLines: lines, target: target,
                scene: scene, cachePrefix: cachePrefix, settings: settings, onLine: onLine
            )
            for (k, idx) in allPending.enumerated() where k < sub.count { results[idx] = sub[k] }
        }

        return results
    }

    func fetchModels(baseURL: String, apiKey: String) async throws -> [String] {
        guard let url = URL(string: normalizedBase(baseURL) + "/models") else { throw LLMError.invalidURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LLMError.emptyResponse }
            guard (200...299).contains(http.statusCode) else {
                throw LLMError.httpError(http.statusCode, parseErrorMessage(from: String(data: data, encoding: .utf8) ?? ""))
            }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = obj["data"] as? [[String: Any]] else { return [] }
            return list.compactMap { $0["id"] as? String }.sorted()
        } catch let e as URLError {
            throw mapURLError(e, host: url.host)
        }
    }

    func testConnection(
        baseURL: String,
        apiKey: String,
        model: String,
        temperature: Double,
        disableThinking: Bool
    ) async throws -> (model: String, latencyMs: Int) {
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, !trimmedModel.isEmpty else { throw LLMError.notConfigured }
        guard let url = URL(string: normalizedBase(trimmedURL) + "/chat/completions") else { throw LLMError.invalidURL }

        let start = CFAbsoluteTimeGetCurrent()
        var body: [String: Any] = [
            "model": trimmedModel,
            "messages": [["role": "user", "content": "Reply with OK"]],
            "temperature": temperature,
            "stream": false,
            "max_tokens": 16
        ]
        if disableThinking {
            applyNoThink(to: &body, model: trimmedModel, isLocal: trimmedURL.contains("localhost") || trimmedURL.contains("127.0.0.1"))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        do {
            var (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 400, disableThinking {
                body.removeValue(forKey: "thinking")
                body.removeValue(forKey: "reasoning_effort")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                (data, response) = try await session.data(for: request)
            }
            guard let http = response as? HTTPURLResponse else { throw LLMError.emptyResponse }
            guard (200...299).contains(http.statusCode) else {
                throw LLMError.httpError(http.statusCode, parseErrorMessage(from: String(data: data, encoding: .utf8) ?? ""))
            }
        } catch let e as URLError {
            throw mapURLError(e, host: request.url?.host)
        }

        let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
        return (trimmedModel, elapsed)
    }

    // MARK: Streaming Single-Direction Batch

    private func streamSingleDirection(
        indices: [Int],
        allLines: [String],
        target: TargetLanguage,
        scene: TranslationScene,
        cachePrefix: String,
        settings: AppSettings,
        onLine: (@Sendable (Int, String) -> Void)?
    ) async throws -> [String] {
        let subLines = indices.map { allLines[$0] }
        guard !subLines.isEmpty else { return [] }

        let base = buildSystemPrompt(source: .auto, target: target, scene: scene, custom: settings.customSystemPrompt)
        let clean = subLines.map { $0.replacingOccurrences(of: "\n", with: " ") }
        let targetName = target.rawValue

        if subLines.count == 1 {
            // Single block: zero numbering overhead, direct translation!
            let messages: [[String: Any]] = [
                ["role": "system", "content": base],
                ["role": "user", "content": clean[0]]
            ]
            var full = ""
            for try await delta in streamChatCompletions(messages: messages, settings: settings) {
                full += delta
            }
            let trimmed = full.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let key = cachePrefix + target.rawValue + "|" + subLines[0].trimmingCharacters(in: .whitespacesAndNewlines)
                lineCacheSet(key, trimmed)
                onLine?(indices[0], trimmed)
                return [trimmed]
            }
            return subLines
        }

        let numberedUser = """
        将下面每一行翻译成\(targetName)，保持「编号. 译文」格式，行数与编号必须完全一致，不要解释：
        \(clean.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        """
        let messages: [[String: Any]] = [
            ["role": "system", "content": base],
            ["role": "user", "content": numberedUser]
        ]

        var out = subLines
        var matchedCount = 0
        var fullRaw = ""
        var lineBuffer = ""

        func consumeCompleteLine(_ rawLine: String) {
            guard let (num, text) = parseSingleNumberedLine(rawLine),
                  num >= 1, num <= subLines.count else { return }
            let k = num - 1
            let val = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { return }
            out[k] = val
            matchedCount += 1
            let key = cachePrefix + target.rawValue + "|" + subLines[k].trimmingCharacters(in: .whitespacesAndNewlines)
            lineCacheSet(key, val)
            onLine?(indices[k], val)
        }

        for try await delta in streamChatCompletions(messages: messages, settings: settings) {
            fullRaw += delta
            lineBuffer += delta
            while let nl = lineBuffer.firstIndex(of: "\n") {
                let completed = String(lineBuffer[..<nl])
                lineBuffer = String(lineBuffer[lineBuffer.index(after: nl)...])
                consumeCompleteLine(completed)
            }
        }
        if !lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            consumeCompleteLine(lineBuffer)
        }

        if matchedCount == 0 {
            let plain = fullRaw.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            if plain.count == subLines.count {
                for (k, val) in plain.enumerated() where !val.isEmpty {
                    out[k] = val
                    let key = cachePrefix + target.rawValue + "|" + subLines[k].trimmingCharacters(in: .whitespacesAndNewlines)
                    lineCacheSet(key, val)
                    onLine?(indices[k], val)
                }
            }
        }
        return out
    }

    private func parseSingleNumberedLine(_ s: String) -> (Int, String)? {
        let range = NSRange(s.startIndex..., in: s)
        guard let m = Self.numberedLineRegex.firstMatch(in: s, range: range),
              let r1 = Range(m.range(at: 1), in: s),
              let r2 = Range(m.range(at: 2), in: s),
              let n = Int(s[r1]) else { return nil }
        return (n, String(s[r2]))
    }

    // MARK: Fast Local Non-Translatable Filter (0ms)

    private func shouldSkipTranslation(_ text: String, target: TargetLanguage) -> Bool {
        if text.isEmpty { return true }

        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return true
        }
        if (text.hasPrefix("/") || text.hasPrefix("~/")) && !text.contains(" ") {
            return true
        }

        var cjk = 0
        var kanaHangul = 0
        var latin = 0
        var otherLetters = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                cjk += 1
            } else if (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v) {
                kanaHangul += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                latin += 1
            } else if CharacterSet.letters.contains(scalar) {
                otherLetters += 1
            }
        }

        let totalLetters = cjk + kanaHangul + latin + otherLetters
        // Pure numbers, timestamps (00:01:24), percentages (100%), math/UI symbols (+ - × /), etc.
        if totalLetters == 0 { return true }

        // Single ASCII letter or keyboard shortcut like ⌘⇧R / Cmd+Shift+R
        if cjk == 0 && kanaHangul == 0 && otherLetters == 0 {
            if latin <= 1 && text.count <= 4 { return true }
            if text.contains("⌘") || text.contains("⇧") || text.contains("⌥") || text.contains("⌃") {
                if latin <= 2 { return true }
            }
        }

        // Already purely in target language
        if target == .zhCN && cjk > 0 && latin == 0 && kanaHangul == 0 && otherLetters == 0 {
            return true
        }
        if target == .en && latin > 0 && cjk == 0 && kanaHangul == 0 && otherLetters == 0 {
            return true
        }

        return false
    }

    // MARK: Request Plumbing & Automatic No-Think Fallback

    private func streamChatCompletions(
        messages: [[String: Any]],
        settings: AppSettings
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let profileKey = "\(settings.activeProfileID)|\(settings.modelName)"
                    let allowNoThink = settings.disableThinking && !isNoThinkUnsupported(profileKey)
                    var request = try buildRequest(messages: messages, stream: true, maxTokens: nil, allowNoThink: allowNoThink, settings: settings)
                    let host = request.url?.host

                    var bytes: URLSession.AsyncBytes
                    var response: URLResponse
                    do {
                        (bytes, response) = try await session.bytes(for: request)
                    } catch let e as URLError {
                        throw mapURLError(e, host: host)
                    }

                    // If an OpenAI-compatible gateway rejects the no-think parameter with 400, remember & retry cleanly
                    if let http = response as? HTTPURLResponse, http.statusCode == 400, allowNoThink {
                        markNoThinkUnsupported(profileKey)
                        request = try buildRequest(messages: messages, stream: true, maxTokens: nil, allowNoThink: false, settings: settings)
                        (bytes, response) = try await session.bytes(for: request)
                    }

                    guard let http = response as? HTTPURLResponse else {
                        continuation.finish(throwing: LLMError.emptyResponse)
                        return
                    }

                    if !(200...299).contains(http.statusCode) {
                        var errorBody = ""
                        for try await line in bytes.lines {
                            errorBody += line
                            if errorBody.count > 2000 { break }
                        }
                        continuation.finish(throwing: LLMError.httpError(http.statusCode, parseErrorMessage(from: errorBody)))
                        return
                    }

                    var filter = ThinkFilter()
                    var hasYielded = false
                    do {
                        for try await line in bytes.lines {
                            if Task.isCancelled { break }
                            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard trimmed.hasPrefix("data:") else { continue }
                            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            if payload == "[DONE]" { break }

                            if let delta = extractDeltaText(from: payload), !delta.isEmpty {
                                let out = filter.feed(delta)
                                if !out.isEmpty {
                                    hasYielded = true
                                    continuation.yield(out)
                                }
                            }
                        }
                    } catch let e as URLError {
                        throw mapURLError(e, host: host)
                    }

                    let tail = filter.flush()
                    if !tail.isEmpty {
                        hasYielded = true
                        continuation.yield(tail)
                    }

                    if !hasYielded && !Task.isCancelled {
                        continuation.finish(throwing: LLMError.emptyResponse)
                    } else {
                        continuation.finish()
                    }
                } catch {
                    if !Task.isCancelled {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func buildRequest(
        messages: [[String: Any]],
        stream: Bool,
        maxTokens: Int?,
        allowNoThink: Bool,
        settings: AppSettings
    ) throws -> URLRequest {
        guard settings.isConfigured else { throw LLMError.notConfigured }

        guard let url = URL(string: normalizedBase(settings.baseURL) + "/chat/completions") else {
            throw LLMError.invalidURL
        }

        let trimmedModel = settings.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "model": trimmedModel,
            "messages": messages,
            "temperature": settings.temperature,
            "stream": stream
        ]
        if let maxTokens { body["max_tokens"] = maxTokens }
        if allowNoThink {
            applyNoThink(to: &body, model: trimmedModel, isLocal: settings.activeProfile.isLocal)
        }
        if settings.activeProfile.isLocal {
            body["keep_alive"] = "60m"
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func applyNoThink(to body: inout [String: Any], model: String, isLocal: Bool) {
        let lower = model.lowercased()
        if !isLocal && lower.contains("glm") {
            body["thinking"] = ["type": "disabled"]
        } else {
            body["reasoning_effort"] = "none"
        }
    }

    private func normalizedBase(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        if cleaned.hasSuffix("/chat/completions") {
            cleaned = String(cleaned.dropLast("/chat/completions".count))
        }
        return cleaned
    }

    private func mapURLError(_ e: URLError, host: String?) -> LLMError {
        let h = host ?? "服务"
        switch e.code {
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed:
            return .network("无法连接到 \(h)，请确认服务已启动且地址正确")
        case .timedOut:
            return .network("请求超时：模型响应过慢或服务不可达")
        case .notConnectedToInternet:
            return .network("网络未连接")
        case .cancelled:
            return .network("请求已取消")
        default:
            return .network("网络错误：\(e.localizedDescription)")
        }
    }

    // MARK: Language & Prompt Helpers

    private func resolveTarget(_ target: TargetLanguage, for text: String) -> TargetLanguage {
        guard target == .smartZhEn else { return target }
        return isPredominantlyChinese(text) ? .en : .zhCN
    }

    private func isPredominantlyChinese(_ text: String) -> Bool {
        var cjk = 0
        var latin = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                cjk += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                latin += 1
            }
        }
        return cjk > 0 && cjk * 2 >= latin
    }

    private func buildSystemPrompt(
        source: SourceLanguage,
        target: TargetLanguage,
        scene: TranslationScene,
        custom: String
    ) -> String {
        let targetInstruction: String
        switch target {
        case .smartZhEn:
            targetInstruction = "如果原文主要是中文，则翻译为自然地道的英文；如果原文是外文（英文/日文/韩文等），则翻译为自然流畅的简体中文。"
        default:
            targetInstruction = "将原文翻译为「\(target.rawValue)」。"
        }

        let sourceHint = source == .auto ? "" : "原文语言为「\(source.rawValue)」。"
        let customTrimmed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        let customHint = customTrimmed.isEmpty ? "" : "\n附加要求：\(customTrimmed)"

        return """
        你是一个专业、克制的翻译引擎。\(sourceHint)\(targetInstruction)
        风格要求：\(scene.styleInstruction)\(customHint)
        输出规则：只输出译文正文，不要添加任何解释、前缀、引号或客套话；保留原有段落与换行结构。
        """
    }

    private func extractDeltaText(from jsonString: String) -> String? {
        guard let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }
        if let delta = first["delta"] as? [String: Any], let content = delta["content"] as? String {
            return content
        }
        if let message = first["message"] as? [String: Any], let content = message["content"] as? String {
            return content
        }
        return nil
    }

    private func parseErrorMessage(from body: String) -> String {
        if let data = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String { return msg }
            if let err = obj["error"] as? String { return err }
            if let msg = obj["message"] as? String { return msg }
        }
        return body.isEmpty ? "未知错误" : String(body.prefix(160))
    }

    private func encodePNGBase64(_ cgImage: CGImage) -> String? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        return "data:image/png;base64,\(data.base64EncodedString())"
    }

    // MARK: Thread-Safe Caches

    private func lineCacheGet(_ key: String) -> String? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return lineCache[key]
    }

    private func lineCacheSet(_ key: String, _ value: String) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if lineCache.count > 1500 { lineCache.removeAll() }
        lineCache[key] = value
    }

    private func isNoThinkUnsupported(_ key: String) -> Bool {
        cacheLock.lock(); defer { cacheLock.unlock() }
        return unsupportedNoThinkKeys.contains(key)
    }

    private func markNoThinkUnsupported(_ key: String) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        unsupportedNoThinkKeys.insert(key)
    }
}
