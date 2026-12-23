<div align="center">

<img src="screenshots/icon.png" width="108" height="108" alt="SnapTranslate Icon" />

# SnapTranslate

**macOS 原生截图与窗口原位覆盖翻译工具 · 自定义接入你自己的大模型 API**

[![Platform](https://img.shields.io/badge/平台-macOS%2014%2B%20(Apple%20Silicon)-blue)](https://github.com/ARRIIIIIS/SnapTranslate/releases)
[![Release](https://img.shields.io/github/v/release/ARRIIIIIS/SnapTranslate)](https://github.com/ARRIIIIIS/SnapTranslate/releases/latest)
[![License](https://img.shields.io/badge/协议-MIT-green)](LICENSE)
[![Built With](https://img.shields.io/badge/技术栈-Swift%20%26%20AppKit-F05138)](Package.swift)

[English](README.md) | **简体中文**

</div>

![SnapTranslate 原位覆盖截图翻译预览](screenshots/hero-preview.png)

## TL;DR（简介）

传统 macOS 翻译客户端（如基于旧版 Electron 的百度翻译 Mac 端）体积臃肿、后台常驻耗内存、强绑定生硬机翻，且截图翻译排版粗糙。**SnapTranslate** 是一款零第三方依赖、纯原生 **Swift + AppKit** 构建的 Apple Silicon（`macOS 14+`）轻量菜单栏翻译工具。按下 `Command + Shift + R`（`⌘⇧R`）瞬间冻结所有显示器画面，**单击任意应用窗口**或**拖拽框选区域**，即可调用你自己的大模型接口（腾讯 TokenHub、DeepSeek、OpenAI、硅基流动或本地 Ollama）将译文**按原背景色与原字色直接原位覆盖在截图上**——松手立刻归还焦点不耽误干活，支持边缘继续拉伸补截、8 路并发逐行流式上屏，看完**双击即关**。

---

## 核心特性

- **多屏瞬间冻结 + 单击窗口即译**：按下 `⌘⇧R` 并行定格所有外接显示器画面（约 25ms），悬停下拉菜单、Tooltip 和视频画面不会消失；跨屏移动鼠标自动高亮常规窗口与浮动窗口（如微信图片查看器），单击直接整窗翻译，拖拽则自由框选。
- **sRGB 无痕原位覆盖 + 复杂背景毛玻璃擦除**：将 Apple Vision 本地识别出的折行自动合并为完整段落翻译；纯色界面采用 sRGB 精确取色无痕回填，渐变、海报或视频背景自动切换为局部高斯模糊衬底，并内置上下行碰撞检测防止叠字。
- **云端 8 路并发微批次 + 逐行流式渲染**：大窗口自动拆分为 5 段一组的微批次并发请求，默认关闭推理模型隐藏思考链（GLM 自动注入 `thinking: {"type": "disabled"}`，通用模型注入 `reasoning_effort: "none"`），本地 `0ms` 跳过纯数字/时间码/URL，SSE 流每吐出一行立即上屏。
- **默认固定置顶 · 不抢焦点 · 双击关闭**：松手瞬间自动把键盘焦点还给你正在工作的软件，译图置顶常驻后台异步完成渲染；你可以继续写代码或回消息，看完后**双击译图任意位置**立即关闭。
- **译图就地继续拉伸**：第一次框选没截全不必重来，直接拖动译图的**四边或四角**即可从冻结快照中向外扩出遗漏区域，松手立即增量补翻（已译行命中单行缓存 `0ms` 秒出）。
- **外置大图标操作栏（零遮挡）**：「原图/译图切换、复制文字、复制图片、关闭」独立挂载在截图右下/右上外侧，绝不遮挡截图内任何文字，拖动或滚轮缩放译图时同步跟随。
- **Liquid Glass 菜单栏控制中心**：左键点击菜单栏图标弹出控制中心卡片（实时探测接口延迟、一键切换模型胶囊、内置单词/短句速查框、平铺切换呈现模式与语种、最近 3 条记录单击即复制）；右键弹出带原生对齐快捷键的极简菜单。
- **隐私与安全**：OCR 识别全程在本地由 macOS Vision 框架完成，图片默认不上传；API Key 保存在 **macOS 系统钥匙串（Keychain）**，历史记录仅保存在本机。

---

## 横向对比

| 能力维度 | SnapTranslate | 百度翻译 Mac 版 | Bob | 浏览器插件 / 普通 OCR 工具 |
| :--- | :--- | :--- | :--- | :--- |
| **原生架构与体积** | **原生 Swift + AppKit（约 2 MB）** | 旧版 Electron 11（200+ MB） | 原生 macOS | Web / Electron / Python |
| **截图原位覆盖排版** | **支持（sRGB 无痕 + 渐变模糊衬底）** | 基础覆盖、色块明显 | 依赖第三方插件 | 不支持（仅弹窗显示文字） |
| **多屏窗口自动识别单击即译** | **支持（含浮动层应用窗口）** | 部分支持 | 不支持 | 不支持 |
| **译后边缘继续拉伸补截** | **支持（增量缓存秒出）** | 不支持 | 不支持 | 不支持 |
| **8 路并发逐行流式上屏** | **支持（从上到下实时刷出）** | 不支持 | 不支持 | 不支持 |
| **自定义大模型 API（BYOK）** | **任意 OpenAI 兼容接口 / Ollama** | 锁定百度机翻 | 支持 | 视工具而定 |
| **不打断工作流（焦点归还）** | **松手归还焦点 + 双击即关** | 抢占窗口焦点 | 需手动点固定 | 抢占焦点 |
| **授权与费用** | **免费开源（MIT）** | 会员制 / 广告 / 限额 | 付费买断 | 视工具而定 |

---

## 支持的大模型平台与接口

SnapTranslate 兼容所有遵循 **OpenAI Chat Completions 协议（`/v1/chat/completions`）** 的服务，并支持通过 `/v1/models` 一键拉取模型列表：

- **腾讯云大模型服务平台（Tencent Cloud TokenHub）**：`https://tokenhub.tencentmaas.com/v1` 及国际站 `https://tokenhub-intl.tencentmaas.com/v1` —— 支持腾讯混元（`hunyuan-turbos-latest`、`hy4-flash`）、`GLM-5.4`、DeepSeek 系列等聚合模型。
- **DeepSeek 官方接口**：`https://api.deepseek.com/v1` —— `deepseek-chat`（DeepSeek-V3）、`deepseek-reasoner`。
- **硅基流动（SiliconFlow）**：`https://api.siliconflow.cn/v1` —— `Qwen/Qwen2.5-7B-Instruct`、`Qwen/Qwen2.5-72B-Instruct`、`deepseek-ai/DeepSeek-V3`。
- **OpenAI 官方接口**：`https://api.openai.com/v1` —— `gpt-4.1-mini`、`gpt-4.1-nano`、`gpt-4o-mini`、`gpt-4o`。
- **Ollama 本地推理**：`http://localhost:11434/v1` —— `qwen3.5`、`qwen2.5`、`gemma3`、`llama3.3`（自动识别已安装模型并保持内存常驻）。
- **LM Studio / vLLM / LiteLLM / OpenRouter / 各类自建与中转网关**：填入对应 `Base URL` 与 `API Key` 即可使用。

---

## 安装与使用

### 下载安装包（推荐）

1. 前往 [**GitHub Releases**](https://github.com/ARRIIIIIS/SnapTranslate/releases/latest) 下载 **`SnapTranslate-1.0.0.dmg`**（或 `SnapTranslate-1.0.0-arm64.zip`）。
2. 打开 `.dmg`，将 **SnapTranslate.app** 拖入 **`/Applications`（应用程序）** 文件夹。
3. 由于采用开源 Ad-Hoc 签名（未经过 Apple 付费公证），首次从网络下载打开前请在终端执行一次解锁命令：

```bash
xattr -cr "/Applications/SnapTranslate.app"
open "/Applications/SnapTranslate.app"
```

4. 点击顶部菜单栏的双气泡图标 -> **设置** -> **模型**，填入你的 API 地址与 Key；首次按下 `⌘⇧R` 时按提示在「系统设置 -> 隐私与安全性 -> 屏幕录制」中勾选 `SnapTranslate`。

### 从源码编译

环境要求：macOS 14.0+（Apple Silicon `arm64`），已安装 Xcode 或 Command Line Tools。

```bash
git clone https://github.com/ARRIIIIIS/SnapTranslate.git
cd SnapTranslate
./build.sh      # 编译 arm64 Release、固定标识签名、安装到 /Applications 并启动
./package.sh    # 打包生成 dist/SnapTranslate-1.0.0.dmg、-arm64.zip 与 SHA256SUMS.txt
```

---

## 快捷键与手势速查

| 功能 | 默认快捷键 / 操作手势 |
| :--- | :--- |
| **冻结屏幕 · 窗口 / 框选翻译** | `⌘⇧R`（可在设置中录制修改） |
| **呼出 / 收起双栏翻译主窗口** | `⌘⇧T`（可在设置中录制修改） |
| **直接翻译整个窗口** | 按 `⌘⇧R` 后悬停目标窗口，**左键单击** |
| **关闭悬浮译图** | **双击**译图任意位置（或点外置栏 `×`） |
| **译后继续扩大 / 调整截图范围** | 直接**拖拽译图四边或四角** |
| **移动悬浮译图位置** | 按住**译图内部**任意拖动 |
| **缩放大小 / 调节透明度** | **滚轮或双指捏合**缩放 · **`⌘ + 滚轮`**调透明度 |
| **复制单段译文 / 查看原文** | **单击**图中某段复制译文 · **悬停**显示该段原文 Tooltip |
| **菜单栏控制中心 / 极简菜单** | **左键**打开控制面板 · **右键**（或 `⌥ + 左键`）打开极简菜单 |

---

## 常见问题（FAQ）

### macOS 上有什么轻快好用的百度翻译替代软件？
**SnapTranslate** 专为替代臃肿的百度翻译 Mac 客户端设计：纯原生 Swift 编写，安装包仅约 2 MB，平时安静驻留菜单栏不占 Dock 栏，支持接入任意高智商 LLM API 实现整窗单击即译与原位无痕覆盖。

### 首次打开提示「已损坏，无法打开」或「无法验证开发者」怎么办？
这是因为未附加 Apple 付费公证签名，浏览器下载的文件会被 macOS 标记隔离属性。在终端运行一次 `xattr -cr "/Applications/SnapTranslate.app"` 即可正常打开。

### 截图翻译会把我的屏幕图片上传到云端吗？
默认不会。在「原位覆盖」「左右对照」及「本地 OCR + LLM 卡片」模式下，截图完全留在本地内存中，由 macOS 原生 Vision 引擎离线识别出文本后，仅将纯文本发送给你自己配置的 API 地址（且纯数字、URL 等会在本地直接跳过）。

---

## 开源协议

基于 [MIT License](LICENSE) 开源发布。
