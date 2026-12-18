# TinyAITool

一款极轻量的 macOS 状态栏 AI 助手。

面向「随手一问、看完即走」的高频轻场景（翻译、解释术语、看图问物、查询最新动态等）——无需切到重型 AI 应用再反复复制粘贴，选中文字或框选截图后直接下达指令即可获得流式回复。

## 核心特性

- **双窗口轻量化架构**：
  - **状态栏轻浮窗**：`NSStatusItem` + 非抢焦 `NSPanel` 结合 `WKWebView` 液态玻璃界面，随问随走、失焦即收，零 Node/Electron 依赖。
  - **独立主界面（按需打开）**：平时保持隐藏不打扰，需要时通过状态栏右键「打开主界面 / 设置…」或再次点击应用图标打开，用于管理 API 配置、录制快捷键、管理快捷指令、查看最近记录与切换艾宾浩斯同款底图。
- **零打扰触发方式**：
  - **全局快捷键**（可在设置中录入与清除，录制由原生层捕获，⌘/⌃ 组合也能录）：
    - 划词 / 唤起提问（默认不绑定）：读取当前选中文本并唤起浮窗（优先 Accessibility API，兜底无损还原剪贴板；无选区时直接提问）
    - 框选截图提问（默认 `⌃⌘S`）：触发原生区域截图并附带图片唤起浮窗
    - 纯开关浮窗（默认不绑定）：直接开关浮窗
  - **右键「问 AI」（`NSServices`）**：选中文本或图片后右键 →「问 AI」。系统启用的服务少时出现在一级菜单，多时收进「服务」子菜单。
  - **⌃ + 右键**：按住 Control 点右键，直接在光标处弹出 TinyAITool 菜单（问 AI / 各快捷指令 / 截图提问），普通右键不受影响。需要辅助功能权限。
  - 带入的选中文字直接填进输入框（可编辑、回车即发）；截图作为附件缩略图。
  - **状态栏图标**：左键开关浮窗，右键快捷菜单。
- **指令驱动提问**：内置「翻译一下」「解释一下」「这是什么」「总结要点」「查最新动态」快捷指令胶囊（支持 `⌘1`–`⌘5` 秒发与自定义），支持自由输入提问与多轮追问。
- **自备 API & Vertex AI 直连**：纯端侧直连，配置存于本机 `~/Library/Application Support/TinyAITool/config.json`（`0600` 权限）。
  - **Vertex AI 直连**：原生支持本机 Google Cloud ADC（免填 Key，自动刷新 OAuth2 Token）与 Vertex Express API Key 模式，支持看图与 Google Search 联网。
  - **服务商一键模板 & 在线拉取模型**：内置 Gemini、DeepSeek、OpenAI、智谱 GLM、通义千问、Kimi、硅基流动、OpenRouter、本地 Ollama 等预设，自动填好协议、Base URL 与推荐模型列表，并支持点击「获取可用模型」一键点选。

## 构建与安装

要求：macOS 13+，Swift 5.9+（Xcode / Command Line Tools）。

```bash
# 仅构建当前目录下的 TinyAITool.app
./build.sh

# 构建并安装到 /Applications，同时刷新系统右键「服务」注册
./build.sh --install
```

## 首次使用

1. 运行 `open /Applications/TinyAITool.app`（或 `open TinyAITool.app`），状态栏右上角会出现 `✨` 图标。
2. 点击图标或按 `⌥Space` 打开浮窗，点击右上角「设置」填写你的 Gemini 或 OpenAI 兼容 API Key，可点击「测试连接」验证。
3. 如需使用全局划词读取、⌃+右键菜单或框选截图，在 **系统设置 → 隐私与安全性** 中授予 **辅助功能** 与 **屏幕录制** 权限即可。

> 签名说明：`build.sh` 会优先使用钥匙串里的 Apple Development 证书签名，这样重新构建后系统授权不会失效。若只能 ad-hoc 签名（`SIGN_IDENTITY=- ./build.sh`），每次重建后都要在系统设置里把 TinyAITool 的权限删掉重新加一次。
