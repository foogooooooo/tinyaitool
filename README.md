# TinyAITool

住在 macOS 菜单栏里的 AI 助手。点一下顶栏图标，浮窗像一滴水一样掉下来；问完就收回去。

适合随手一问的场景：翻译、解释、看图、查最新动态。不用切到别的 App，也不用来回复制粘贴。

## 怎么用

| 想做什么 | 怎么做 |
|---|---|
| 打开浮窗 | 点顶栏图标。再点一次、按 Esc 或点别处收起 |
| 问选中的文字 | 选中后右键 →「问 AI」；或按住 ⌃ 点右键，直接选「问 AI」或某个快捷指令；或用划词快捷键 |
| 截图提问 | `⌃⌘S`，拖动框选，或单击截整个窗口。截图会飞进输入框 |
| 加图片 | 粘贴、拖进浮窗，或点图片按钮，最多 6 张 |
| 用快捷指令 | 点胶囊、`⌘1`–`⌘5`，或在输入框打 `/` |

- 带入的文字直接在输入框里，可以改了再发。浮窗开着时再选一段，会接在后面。
- 拖浮窗顶部可以移动，拖开后自动固定。左右两边可以拖宽。
- 收起浮窗后回答会继续写，写完顶栏图标跳一下并留个小圆点。

浮窗里的快捷键：

| 键 | 作用 |
|---|---|
| Enter / ⇧Enter | 发送 / 换行（可在设置里改成 ⌘Enter 发送） |
| Esc | 依次：关弹出层、停止回答、收起 |
| ⌘N | 新对话 |
| ⌘R / ⌘⇧C | 重新生成 / 复制最后一条回答 |
| ⌘Y / ⌘P / ⌘, | 历史 / 固定 / 设置 |
| ↑（输入框为空时） | 取回上一条提问 |

## 模型

自带 API Key，直接连服务商，没有中转。支持 Gemini、Vertex AI（可用本机 gcloud 登录，免填 Key）、DeepSeek、OpenAI、智谱、通义千问、Kimi、硅基流动、OpenRouter、本地 Ollama，以及任何兼容 OpenAI 接口的服务。

所有数据都在本机：`~/Library/Application Support/TinyAITool/`（只有你自己能读）。

## 安装

需要 macOS 26 或更新、Xcode 26 或更新。没有第三方依赖。

```bash
./build.sh --install
```

```bash
open /Applications/TinyAITool.app
```

读取选中的文字需要「辅助功能」权限，截图需要「屏幕录制」权限。缺权限时会弹出一个小窗，带你打开对应的开关。

`build.sh` 优先用钥匙串里的 Apple Development 证书签名，重新构建后授权不会失效。只能用 ad-hoc 签名时（`SIGN_IDENTITY=- ./build.sh`），每次重建后要在系统设置里把权限删掉重新加。

## 开发

```bash
swift test
```

设计和动效规格见 [docs/design.md](docs/design.md)。界面改动用演示模式验收：不联网、不读你的配置、不抢焦点。

```bash
scripts/scene.sh panel-drop 3 /tmp/out light
```

上面这条录下场景的每一帧并拼成总览图；屏幕锁着时用 `scripts/snapshot.sh` 只看布局。App 图标由 `scripts/make-icon.swift` 渲染。
