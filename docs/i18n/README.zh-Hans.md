<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>原生 macOS Apple Silicon 极速看图、妙控板无限参考图画布与审片对比工作室</strong>
</p>

<p align="center">
  <a href="https://github.com/cafeteaorme/LoopView/releases/latest"><img src="https://img.shields.io/badge/Version-v1.6.0-0A84FF?style=flat-square" alt="Version v1.6.0"></a>
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B%20(Apple%20Silicon)-1C1C1E?style=flat-square" alt="macOS 14+ Apple Silicon">
  <a href="../../LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-30D158?style=flat-square" alt="License GPLv3"></a>
  <img src="https://img.shields.io/badge/Languages-10%20Live-BF5AF2?style=flat-square" alt="10 Languages">
  <a href="https://github.com/cafeteaorme/LoopView/actions/workflows/ci.yml"><img src="https://github.com/cafeteaorme/LoopView/actions/workflows/ci.yml/badge.svg" alt="CI Status"></a>
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <strong>简体中文</strong> ·
  <a href="README.zh-Hant.md">繁體中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.ko.md">한국어</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.fr.md">Français</a> ·
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** 是一款使用纯原生 Swift、AppKit 与 SwiftUI 打造的 macOS（Apple Silicon）图像处理工作台，面向插画师、原画师、摄影师与视觉设计师。它将极速看图审片、为 Apple 妙控板深度定制的无限参考图画布（`.looop`）与像素级图像对比合而为一——零第三方依赖、纯本地运行、零遥测上报。

## 核心界面与功能展示

### 1. 浏览模式、三布局零重叠网格与画布暂存坞

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="LoopView 浏览模式、多选批量栏与画布暂存坞" width="100%">
</p>

- **三种零重叠自适应布局**：支持 **等高自适应（Justified）**、**等宽网格（Uniform Grid）** 与 **瀑布流（Masonry）** 一键切换；内置零解码图像头探测（`CGImageSource`）与磁盘 LRU 缩略图缓存，混排超宽图与竖图也绝不重叠裁切。
- **真正的高效多选与极速审片**：点击零延迟响应，支持空白处框选（Marquee）、`Shift` 连续区间选、`Cmd` 增减选与 `Cmd+A` 全选；底部自动浮现多选批量操作栏（发送到画布、对比、通过/待定/淘汰、移到废纸篓），并支持常用归档目录一键移动与撤回。
- **可折叠画布暂存坞 & 免解压直读 ZIP/CBZ**：直接把缩略图拖进底部画布暂存坞（或顶部「画布」标签）即可边看图边收集参考；支持免解压纯内存直读 `.zip` / `.cbz` 漫画压缩包，右侧实时呈现 RGB 直方图与 EXIF 信息。

---

### 2. 为 Apple 妙控板打造的无限参考图画布

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="LoopView 无限参考图画布与检查器实时联动" width="100%">
</p>

- **原生 AppKit 妙控板手势引擎**：双指惯性丝滑平移、光标定点捏合缩放、**悬停即双指旋转**（无需先点选，在 `0° / 90° / 180° / 270°` 自动 `±3°` 磁吸对齐，按住 `Option` 临时关闭吸附），以及 180ms 丝滑缓动的单指双击自适应缩放 ↔ 还原视角。
- **轻盈的 120fps 非阻塞交互**：双指轻点两下图片即可快速移出画布（220ms 智能分流，绝不删除磁盘原文件，顶部可一键撤销）并伴随轻快缩放退场动效；悬停图片右上角浮现 `1:1` / `×` 迷你胶囊，按空格键可随时全屏无损 **Quick Peek**。
- **便携 `.looop` 画布、纯净全屏（`⌘⇧F`）与检查器实时联动**：支持网格排列、智能紧凑排布、统一宽/高/视觉面积、保存/打开 `.looop` 画布、无边框 **纯净画布全屏**（`⌘⇧F`，顶部边缘悬停呼出极简 HUD）、窗口置顶（`T`）与屏幕取色器（`E`）；在画布中点选任意参考图，右侧检查器立即联动显示直方图、EXIF 与审片状态。

---

### 3. 内置妙控板指南与 29 项自定义快捷键

<p align="center">
  <img src="../assets/screenshot-help.png" alt="LoopView 帮助与妙控板手势指南" width="100%">
</p>

- **随时按 `?` 唤出使用指南**：从工具栏、菜单栏或 `?` 快捷键打开内置指南，一览全部妙控板手势、工作室流派技巧，以及与当前绑定实时同步的动态快捷键速查表。
- **29 项全流程快捷键自定义**：在设置中自由录制导航、浏览审片、画布（含纯净全屏 `⌘⇧F`）、视图工具与窗口快捷键，内置实时冲突检测、单项还原与一键恢复默认。

---

### 4. 工作室质感音效、120fps 动效与 10 国语言实时切换

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="LoopView 设置面板：音效、动效与 10 国语言" width="100%">
</p>

- **零文件程序化合成音效**：纯内存实时合成 44.1kHz 柔和声学提示音，覆盖审片标记、画布增删、90° 角度吸附与撤销操作，支持总开关、音量滑动条与试听按钮。
- **动效总控、系统默认看图 & 10 国语言免重启切换**：随时开关 120fps 流体动效与滑动胶囊（自动遵循 macOS「减弱动态效果」），支持 **10 种语言**即时热切换、一键设为 **macOS 默认看图软件**（支持随时恢复苹果「预览」），并内置 GitHub Releases SHA-256 自动更新。

---

## 对比模式与更多工作室能力

- **并排同步缩放 & 卷帘对比（`K`）**：支持双图同步缩放平移与可拖拽垂直卷帘滑块逐像素比对，内置一键互换左右、灰度明度观察（`G`）与底部胶片条快速指派左右图。
- **无损裁剪另存与批量导出**：可视化比例锁定裁剪（`自由` / `1:1` / `4:3` / `16:9`，绝不覆盖原图）、快捷旋转翻转副本，以及支持 `JPEG` / `PNG` / `HEIC` / `TIFF`、质量调节与长边缩放的批量导出。
- **极简灯箱预览模式 & 默认看图软件**：访达双击图片瞬间以贴合纵横比的极简无边灯箱窗口打开，在浏览网格中双击任意缩略图亦可直接进入全视口灯箱预览——配备 2 秒自动隐藏悬浮 HUD、按需底部胶片条、右上角悬浮 EXIF/直方图卡片（`I`）、完整妙控板缩放平移旋转、审片闪标与发送到画布（`C`），按 `Tab` 一键平滑展开完整工作台。
- **解耦零卡顿引擎 & 递归子目录护盾**：高频 HUD/检查器状态完全解耦、后台视图真休眠、4 路有界缩略图并发池、递归扫描子目录（流式分批加载 + 大目录预警弹窗）、支持「无颜色标签」精准筛选，全面支持主流及 RAW 格式。
- **多窗口独立工作区（`Cmd+N`）与会话自动恢复**：同时打开多个互不干扰的独立窗口，启动时自动恢复上次浏览目录、工作模式、分栏比例及未保存画布草稿。

## 安装与首次启动说明（macOS 门禁）

1. 前往 [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest) 下载最新的 `LoopView-<version>-arm64.dmg`（及可选 `.sha256` 校验文件）。
2. 双击打开 DMG，将 **LoopView.app** 拖入 **Applications（应用程序）** 文件夹。
3. 由于 LoopView 为开源项目，采用免费本地签名分发（未经过 Apple 公证），在其他 Mac 首次打开时 macOS Gatekeeper 可能会弹出提示。只需在终端执行一次：

```bash
xattr -cr /Applications/LoopView.app
```

或前往 **系统设置 -> 隐私与安全性** 点击 **仍要打开**。完整安装说明与 SHA-256 校验步骤请参阅 [INSTALL.md](../../INSTALL.md)。

## 从源码构建

**环境要求**：macOS 14.0+（Apple Silicon `arm64`）与 Xcode 15.4+（Swift 5.10+）。

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# 校验 10 国语言完整度与零 UI Emoji
python3 scripts/check_i18n.py

# 运行全部 21 项 XCTest 单元测试
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# 构建 Release .app、.dmg、.sha256 并安装到 /Applications/LoopView.app
bash scripts/package_app.sh
```

## 纯本地隐私承诺

LoopView 100% 在本地 Mac 运行，无账号、无统计分析、无遥测上报、无任何第三方 SDK。唯一可选的网络请求是查询公开 GitHub Releases 检查新版本，可在 **设置 -> 更新** 中随时关闭。详情见 [SECURITY.md](../../SECURITY.md) 与 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)。

## 参与贡献与开源协议

欢迎提交 Issue、PR 与多语言润色建议，请参阅 [CONTRIBUTING.md](../../CONTRIBUTING.md) 与 [CHANGELOG.md](../../CHANGELOG.md)。

LoopView 采用 **GNU General Public License v3.0（GPLv3）** 开源协议，完整条款见 [LICENSE](../../LICENSE)。
