# AI Usage Bar

[English](README.md) | 中文文档

一款轻量级原生 macOS 桌面悬浮条 + 顶部菜单栏工具，一眼查看 **ChatGPT**、**Claude**、**Gemini** 的 **5 小时剩余额度**、**周额度剩余** 以及 **具体重置时间与倒计时**。

## 一行命令安装并运行（macOS 14+）

```bash
curl -fsSL https://raw.githubusercontent.com/XxFChen/ai-usage-bar/main/scripts/install.sh | bash
```

也可以直接前往 [Releases](https://github.com/XxFChen/ai-usage-bar/releases/latest) 下载 `UsageBar-macOS-arm64.zip`，解压后拖进「应用程序」双击即可。

## 主要特性

- **桌面常驻 + 顶部菜单栏**：无边框毛玻璃悬浮条，支持任意拖拽、锁定位置、透明度调节；一键切换 **横向紧凑 Bar / 纵向详细卡片** 与 **置顶悬浮 / 贴附桌面**。
- **双窗口实时监控**：清晰展示 **5 小时额度**、**周额度（7 天）**、剩余百分比、颜色预警及精确重置时刻与倒计时。
- **中英文一键切换**：桌面条右上角、菜单栏弹窗、设置页均可即时切换 **中文 / English**。
- **纯原生零依赖**：Swift 6 + SwiftUI 编译产物约 1.5 MB，无任何遥测，所有登录态和 Token 仅保存在本机钥匙串与 WebKit 沙盒中。

## 平台接入方式

| 平台 | 推荐接入方式 | 其他支持 |
| --- | --- | --- |
| **ChatGPT** | 自动读取 `~/.codex/auth.json`（Codex CLI）或 **应用内直接登录** | 手动粘贴 Token |
| **Claude** | **应用内直接登录**（`claude.ai`） | Claude Code CLI / 钥匙串 / 手动 Token |
| **Gemini** | **Antigravity CLI（`agy`）** 自动读取 | 付费 GCP Code Assist / 手动 Token |

## 本地源码构建

```bash
git clone https://github.com/XxFChen/ai-usage-bar.git && cd ai-usage-bar
./scripts/build-app.sh && open dist/UsageBar.app
```

运行核心自检测试（仅需 Command Line Tools，无需完整 Xcode）：

```bash
swift run UsageBarSelfTest
```

## 开源协议

[MIT](LICENSE)
