![Mizar](brand/visual/banner.jpg)

# Mizar

[![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000?logo=apple)](https://github.com/trimbit/mizar)
[![Latest Release](https://img.shields.io/github/v/release/trimbit/mizar)](https://github.com/trimbit/mizar/releases)
[![CI](https://img.shields.io/github/actions/workflow/status/trimbit/mizar/ci.yml?label=CI)](https://github.com/trimbit/mizar/actions/workflows/ci.yml)
[![License: GPL-3.0-only](https://img.shields.io/badge/License-GPL--3.0--only-blue.svg)](LICENSE)

[English](README.md) | **简体中文**

## 项目简介

**Mizar** 是面向 Apple Silicon macOS 的开源自托管低延迟串流服务端产品。它整合了原生 SwiftUI/WKWebView 桌面壳（`Mizar.app`）、高性能 C++/ObjC++ 串流引擎（`mizar-core`）、独立虚拟显示器进程（`vd_helper`）、Vue 3 管理控制台以及免安装的网页 WebRTC 客户端（`/play`）。

可通过 [Moonlight](https://moonlight-stream.org/) 系列客户端（如 VoidLink、Moonlight V+）或任意现代浏览器，在局域网、VPN 或自建 TURN 网络下直接连接。

---

## 核心特性

- **原生 macOS 应用形态（`Mizar.app`）**：菜单栏托盘与控制台窗口、引导式系统权限检查、原生登录自启（`SMAppService`）、本地控制 IPC 与脱敏诊断包导出。
- **无头虚拟显示器与硬件编码**：通过独立 `vd_helper` 按需创建匹配客户端分辨率、刷新率与 HiDPI 倍率的 `CGVirtualDisplay`（支持分数倍 HiDPI 的 Metal MPS Lanczos 下采样与原生 HDR），零拷贝 IOSurface 直送 VideoToolbox（H.264 / HEVC）。
- **原生系统音频捕获**：默认使用 Core Audio System Tap，无需安装第三方虚拟声卡，支持时钟漂移补偿、主机静音与静音门控。
- **零安装网页串流（`/play`）**：浏览器直访 `https://<mac-ip>:47990/play`，支持 H.264 / HEVC（默认 macOS 构建不启用 AV1 编码）、画面适配、自定义虚拟按键、双向剪贴板同步与沙盒文件传输。

---

## 安装与使用

### 运行环境
- Apple Silicon Mac（`arm64`，M1 / M2 / M3 / M4）
- macOS 15（Sequoia）及以上
- **网络说明**：纯自托管无中转服务器；支持局域网直连、VPN（Tailscale / WireGuard / ZeroTier / EasyTier）或自建 STUN/TURN。

### 方式一　测试预编译安装包

1. 从可信的 [发布页](https://github.com/trimbit/mizar/releases) 下载同一版本的 DMG 与 `SHA256SUMS.txt`，对照清单核验 `shasum -a 256 Mizar-v…-macos-arm64.dmg` 的结果。来源不明或摘要不符时停止安装。
2. 打开 DMG，将 **Mizar.app** 拖入「应用程序」，执行 `codesign --verify --deep --strict /Applications/Mizar.app`。临时签名和自签名包均未经 Apple 公证，签名校验通过只能证明完整性，无法确认发布者身份。
3. 若 macOS 拦截已核验的测试包，可在「系统设置 → 隐私与安全性」选择「仍要打开」。隔离属性处理与干净系统验收详见[测试分发说明](docs/release-verification-record.md#test-distribution)。
4. 从「应用程序」启动 Mizar，按引导授予屏幕与系统音频录制、辅助功能权限。原生界面随 macOS 应用语言显示简体中文或英文，更改语言后需重新打开应用。

设置远程账号、允许远程连接且 HTTPS 服务已监听非回环地址后，控制台才会显示远程访问已启用。该状态只反映主机条件，网络可达性需从客户端确认。

剪贴板和网页文件传输开关保存后立即生效。若当前会话建立时未协商剪贴板支持，开启后需重新连接。只有管理员可以修改默认上传目录。修改监听地址或网络访问范围后需重启核心。

### 方式二：源码构建
先安装 Xcode Command Line Tools（`xcode-select --install`）与 Homebrew 依赖：
```bash
brew install cmake ninja ccache pkg-config node boost openssl@3 opus miniupnpc shellcheck
```

本地构建与打包（仅写入仓库内 `build/` 目录）：
```bash
git clone https://github.com/trimbit/mizar.git
cd mizar
make build
```

显式部署到 `/Applications/Mizar.app`（自动备份旧版本并校验代码签名）：
```bash
make deploy
```

> **本地固定签名（可选）**：如需本地反复重编译而不丢失 macOS 权限，可在「钥匙串访问」的 `登录` 钥匙串创建名为 `Mizar Local Development` 的自签名代码签名证书，`scripts/build-mizar-app.sh` 会自动识别使用。

---

### Web 串流的静态画面节能

在 `/play` 连接页或串流 HUD 的「快捷设置 → 画面 → 后台与诊断」中选择「静态画面节能」。默认跟随主机。选择「关闭」可停止当前会话的静态和微动态降帧。选择「自定义」并展开「详细设置」，可分别设置轻度、深度静止的延迟和帧率。两段延迟均从最后一次活动开始计算。深度静止的延迟不能更短，帧率不能更高。

设置在串流中即时生效，并保存在当前浏览器中，重连后继续使用。主机全局设置和其他客户端不变。「后台降帧」仍独立生效。

## 运行数据与配置目录

所有运行时文件均存放在 `~/Library/Application Support/Mizar/`：
- `mizar.conf`：主配置文件
- `mizar_state.json`：已配对 Moonlight 客户端与 TLS 状态
- `mizar.log`：运行日志，重启后保留最近 16 MB
- `mizar.lock`：单实例锁文件
- `local-auth.token`：原生控制台专用本机回环令牌（`0600` 权限）

网页 `/play` 默认直接上传到沙盒根目录 `~/Downloads/Mizar`。启用主目录访问后，默认上传到 `~/Downloads/Mizar/webplay`。

---

## 开发与工程规范

运行 `make toolbox` 打开[本机开发工具箱](docs/developer-toolbox.zh-CN.md)，访问 `http://127.0.0.1:5173/toolbox`。工具箱不随正式版分发。使用 `make test-toolbox` 单独验证。

```bash
make check-all   # 全栈质量门禁：shellcheck、VERSION 一致性、vue-tsc、Web/Swift/C++ 单测、Mizar.app 打包校验
```

完整工程规范、分支提交约定、跨模块契约与发版回归清单见 [docs/development-standards.md](docs/development-standards.md) 和 [CONTRIBUTING.md](CONTRIBUTING.md)。

[六阶段维护方案](docs/maintenance-plan.zh-CN.md)说明如何跟进 Sunshine、验证客户端兼容性，以及将 Web 串流模块独立交付给 Sunshine 基地版。

---

## 卸载

退出 **Mizar** 后删除 `/Applications/Mizar.app`，按需清理用户数据目录：
```bash
rm -rf "/Applications/Mizar.app"
# 可选：清除配置与配对状态
# rm -rf "$HOME/Library/Application Support/Mizar"
```
