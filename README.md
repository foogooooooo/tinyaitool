# TinyAITool

一款极轻量的 macOS 状态栏 AI 助手。

面向「随手一问、看完即走」的高频轻场景（翻译、解释术语、看图问物、查询最新动态等）——无需切到重型 AI 应用再反复复制粘贴，选中文字或框选截图后直接下达指令即可获得流式回复。

## 核心特性

- **原生轻量外壳 + 液态玻璃 UI**：macOS AppKit 状态栏常驻（`NSStatusItem` + 非抢焦浮窗 `NSPanel`）结合 `WKWebView` 液态玻璃界面，体积小、零 Node/Electron 依赖。
- **零打扰触发方式**：
  - **全局快捷键**（默认不绑定，可在设置中自由录入与清除）：
    - 划词 / 唤起提问：读取当前选中文本并唤起浮窗（优先 Accessibility API，兜底无损还原剪贴板；无选区时直接提问）
    - 框选截图提问：触发原生区域截图并附带图片唤起浮窗
    - 纯开关浮窗：直接开关浮窗
  - **鼠标右键服务菜单（`NSServices`）**：选中文本或图片后右键 →「服务」→「用 TinyAITool 提问」或「用 TinyAITool 翻译」。
  - **状态栏图标**：左键开关浮窗，右键快捷菜单。
- **指令驱动提问**：内置「翻译一下」「解释一下」「这是什么」「总结要点」「查最新动态」快捷指令胶囊（支持 `⌘1`–`⌘5` 秒发与自定义），支持自由输入提问与多轮追问。
- **自备 API & 联网搜索**：纯端侧直连，配置存于本机 `~/Library/Application Support/TinyAITool/config.json`（`0600` 权限）。支持 **Gemini 原生接口**（含多模态看图与 Google Search 联网）与 **OpenAI 兼容接口**（可自定义 Base URL 与模型）。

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
3. 如需使用全局划词读取或框选截图，在 **系统设置 → 隐私与安全性** 中授予 **辅助功能** 与 **屏幕录制** 权限即可。
