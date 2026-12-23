<div align="center">

<img src="screenshots/icon.png" width="108" height="108" alt="SnapTranslate Icon" />

# SnapTranslate

**Native macOS In-Place Screen & Window Translator Powered by Your Own LLM API**

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B%20(Apple%20Silicon)-blue)](https://github.com/ARRIIIIIS/SnapTranslate/releases)
[![Release](https://img.shields.io/github/v/release/ARRIIIIIS/SnapTranslate)](https://github.com/ARRIIIIIS/SnapTranslate/releases/latest)
[![License](https://img.shields.io/badge/License-MIT-green)](LICENSE)
[![Built With](https://img.shields.io/badge/Built%20With-Swift%20%26%20AppKit-F05138)](Package.swift)

**English** | [简体中文](README.zh-CN.md)

</div>

![SnapTranslate In-Place Screen Overlay Preview](screenshots/hero-preview.png)

## TL;DR

Legacy macOS translation clients (such as the Electron-based Baidu Translate Mac app) suffer from high idle memory usage, rigid machine-translation lock-in, intrusive popups, and broken screenshot layouts. **SnapTranslate** is a zero-dependency, native **Swift + AppKit** menu bar translator for Apple Silicon Macs (`macOS 14+`). Press `Command + Shift + R` (`⌘⇧R`) to instantly freeze all displays, single-click any window or drag a custom region, and watch your own LLM (OpenAI, DeepSeek, Tencent Cloud TokenHub, SiliconFlow, or local Ollama) stream translations **directly in place over the original screenshot** with sRGB color-matched background reconstruction, non-blocking sticky pin behavior, live edge re-stretching, and double-click dismissal.

---

## Key Features

- **Instant Multi-Monitor Freeze & 1-Click Window Detection**: Pressing `⌘⇧R` snapshots all connected displays in parallel (~25 ms) so hover menus, tooltips, and video frames never disappear. Move across any monitor to highlight standard or floating app windows and click once to translate, or drag to select a region.
- **Seamless In-Place Overlay Rendering**: Merges wrapped Apple Vision OCR lines into coherent paragraphs, reconstructs solid surfaces in sRGB with zero patch seams, and automatically switches to Gaussian-blurred frosted inpainting on gradients, wallpapers, or video frames.
- **8-Way Parallel Micro-Batch Streaming**: Splits large windows into concurrent micro-batches over HTTP/2, disables hidden reasoning chains (`thinking: disabled` / `reasoning_effort: none`) automatically, skips non-translatable UI tokens (`0ms`), and renders each translated line onto the image as soon as it streams in.
- **Non-Blocking Sticky Workflow**: Releasing the mouse immediately returns keyboard focus to your active app while the translated overlay stays pinned on top. Keep working without waiting; **double-click anywhere on the overlay** to close it when done.
- **Live Edge Re-Stretching**: Missed a few lines on your first drag? Grab any edge or corner of the live translated card to expand the capture region from the frozen screen snapshot and incrementally translate only the newly revealed lines.
- **External Non-Obstructing Action Bar**: Large, high-contrast controls (`Original / Translated`, `Copy Text`, `Copy Image`, `Close`) float outside the screenshot boundary so zero translated text is ever covered.
- **Liquid Glass Menu Bar Control Center**: Left-click the menu bar icon for an instant Control Center popover with live endpoint latency, 1-click profile capsules, inline quick word/phrase lookup, flat display/language toggles, and recent history; right-click for a minimal native menu.
- **Privacy First**: On-device OCR runs 100% locally via Apple Vision (`VNRecognizeTextRequest`). API keys are stored in the **macOS Keychain**, and translation history stays exclusively on your Mac.

---

## Comparison

| Capability | SnapTranslate | Baidu Translate (Mac) | Bob | Browser / Generic OCR Tools |
| :--- | :--- | :--- | :--- | :--- |
| **Architecture** | Native Swift + AppKit (`~2 MB`) | Legacy Electron 11 (`200+ MB`) | Native macOS | Web / Electron / Python |
| **In-Place Image Overlay** | **Yes (sRGB + Frosted Blur)** | Basic / Low DPI | Plugin-dependent | No (Text-only popup) |
| **1-Click Whole Window Capture** | **Yes (Multi-monitor + Floating)** | Partial | No | No |
| **Live Edge Re-Stretching** | **Yes (Post-capture expand)** | No | No | No |
| **8x Parallel Line Streaming** | **Yes (Real-time top-to-bottom)** | No | No | No |
| **Bring Your Own LLM API** | **Any OpenAI-Compatible / Ollama** | Locked to Baidu MT | Yes | Varies |
| **Non-Blocking Focus Return** | **Immediate + Double-Click Close** | Steals window focus | Optional pin | Steals focus |
| **Price & License** | **Free & Open Source (MIT)** | Freemium / Ads / Quota | Paid App Store | Varies |

---

## Supported LLM Providers & Models

SnapTranslate works with **any service supporting the OpenAI Chat Completions API (`/v1/chat/completions`)** and automatically fetches model lists from `/v1/models`:

- **Tencent Cloud TokenHub (腾讯云大模型服务平台)**: `https://tokenhub.tencentmaas.com/v1` and `https://tokenhub-intl.tencentmaas.com/v1` — supports Tencent Hunyuan (`hunyuan-turbos-latest`, `hy4-flash`), `GLM-5.4`, DeepSeek V3, and aggregated models (auto-injects `thinking: {"type": "disabled"}` for GLM reasoning models).
- **DeepSeek Official API**: `https://api.deepseek.com/v1` — `deepseek-chat` (DeepSeek-V3), `deepseek-reasoner`.
- **OpenAI Official API**: `https://api.openai.com/v1` — `gpt-4.1-mini`, `gpt-4.1-nano`, `gpt-4o-mini`, `gpt-4o`.
- **SiliconFlow (硅基流动)**: `https://api.siliconflow.cn/v1` — `Qwen/Qwen2.5-7B-Instruct`, `Qwen/Qwen2.5-72B-Instruct`, `deepseek-ai/DeepSeek-V3`.
- **Ollama (Local Apple Silicon Inference)**: `http://localhost:11434/v1` — `qwen3.5`, `qwen2.5`, `gemma3`, `llama3.3` (auto-detects installed models and keeps VRAM warm).
- **LM Studio / vLLM / LiteLLM / OpenRouter / Custom Gateways**: `http://localhost:1234/v1` or any custom OpenAI-compatible `Base URL`.

---

## Installation

### Download Prebuilt Release (Recommended)

1. Download **`SnapTranslate-1.0.0.dmg`** (or `SnapTranslate-1.0.0-arm64.zip`) from [**GitHub Releases**](https://github.com/ARRIIIIIS/SnapTranslate/releases/latest).
2. Open the `.dmg` and drag **SnapTranslate.app** into **`/Applications`**.
3. Since the app uses a stable ad-hoc signature without Apple notarization, clear the macOS quarantine attribute once in Terminal before first launch:

```bash
xattr -cr "/Applications/SnapTranslate.app"
open "/Applications/SnapTranslate.app"
```

4. Click the dual-bubble icon in your macOS menu bar -> **Settings** -> **Models** to enter your API endpoint & key, and grant **Screen Recording** permission when prompted on your first `⌘⇧R`.

### Build from Source

Requirements: macOS 14.0 or later (Apple Silicon `arm64`), Xcode Command Line Tools.

```bash
git clone https://github.com/ARRIIIIIS/SnapTranslate.git
cd SnapTranslate
./build.sh      # Compiles arm64 Release, signs with stable identifier, installs to /Applications & launches
./package.sh    # Builds dist/SnapTranslate-1.0.0.dmg, -arm64.zip, and SHA256SUMS.txt
```

---

## Shortcuts & Gestures

| Action | Default Shortcut / Gesture |
| :--- | :--- |
| **Freeze Screen & Translate Window / Region** | `⌘⇧R` (Customizable) |
| **Toggle Main Split Translator Window** | `⌘⇧T` (Customizable) |
| **Translate Entire Hovered Window** | **Single-Click** on highlighted window |
| **Dismiss Translated Overlay** | **Double-Click** anywhere on the translated image |
| **Expand / Adjust Capture After Translating** | **Drag any edge or corner** of the translated overlay |
| **Move Translated Overlay** | **Drag inside** the translated overlay |
| **Zoom / Adjust Opacity** | **Scroll wheel or Pinch** to zoom · **`⌘ + Scroll`** for opacity |
| **Copy Single Paragraph / View Original** | **Single-Click** paragraph to copy · **Hover** paragraph for source tooltip |
| **Menu Bar Control Center / Quick Menu** | **Left-Click** for Control Center · **Right-Click** (or `⌥ + Click`) for minimal menu |

---

## FAQ

### What is the best lightweight Baidu Translate alternative for macOS?
**SnapTranslate** is built specifically to replace heavy Electron translators like Baidu Translate on macOS. It compiles to a ~2 MB native Apple Silicon binary, stays silently in the menu bar with near-zero idle memory, and renders LLM translations directly onto captured windows or screen regions without layout clutter.

### How do I fix "SnapTranslate is damaged and can't be opened" or "unidentified developer" on macOS?
macOS Gatekeeper flags unsigned/ad-hoc signed apps downloaded from browsers. Run `xattr -cr "/Applications/SnapTranslate.app"` once in Terminal to remove the `com.apple.quarantine` extended attribute, then open the app normally.

### Does SnapTranslate upload my screen images to external servers?
By default (**In-Place Overlay**, **Side-by-Side Compare**, and **Local OCR + LLM Card** modes), screenshots never leave your Mac. Text recognition runs 100% locally via Apple's on-device Vision framework, and only the extracted text strings are sent to the LLM endpoint you configured. Images are only sent if you explicitly switch to *Text Card -> Multimodal Vision Direct* mode.

### Why is a reasoning model (like GLM-5.4, Qwen3, or DeepSeek-R1) fast in SnapTranslate?
Reasoning models normally spend 5–20 seconds generating hidden Chain-of-Thought tokens before translating. SnapTranslate disables reasoning tokens by default (`thinking: {"type": "disabled"}` for GLM models and `reasoning_effort: "none"` for OpenAI/Qwen/Ollama endpoints, with automatic fallback if a gateway rejects extra parameters) and dispatches 8 parallel micro-batches so whole windows translate in 1–2 seconds.

---

## License

Released under the [MIT License](LICENSE).
