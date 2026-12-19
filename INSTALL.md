# Installation & First-Launch Guide / 安装与首次启动指南

> **Requirements / 系统要求**: macOS 14.0 (Sonoma) or later on **Apple Silicon (`arm64`)**.

---

## English

### 1. Download & Verify Checksum (Optional)

1. Download the latest `LoopView-<version>-arm64.dmg` (and optional `.sha256` file) from [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest).
2. Verify integrity in Terminal:
   ```bash
   shasum -a 256 -c LoopView-1.3.0-arm64.dmg.sha256
   ```
   Expected output: `LoopView-1.3.0-arm64.dmg: OK`.

### 2. Install

1. Open the downloaded `.dmg` file.
2. Drag **LoopView.app** into the **Applications** folder shortcut.

### 3. First Launch on Another Mac (macOS Gatekeeper)

LoopView is open-source software distributed with **free ad-hoc code signing** (not notarized with a paid Apple Developer account). When you launch LoopView for the first time on a Mac that downloaded the DMG from the internet, macOS Gatekeeper may display *"LoopView is damaged and can't be opened"* or *"Apple could not verify LoopView is free of malware"*.

Choose either of these standard macOS methods (only needed once):

- **Method A — Terminal (Fastest, Recommended)**:
  ```bash
  xattr -cr /Applications/LoopView.app
  open /Applications/LoopView.app
  ```
- **Method B — System Settings UI**:
  1. Double-click **LoopView.app** in `/Applications`, then dismiss the Gatekeeper dialog.
  2. Open **System Settings -> Privacy & Security**.
  3. Scroll to the **Security** section and click **Open Anyway** next to *"LoopView was blocked..."*.
  4. Confirm **Open** and authenticate if prompted.

### 4. Optional: Building with Your Own Developer ID & Notarization

Maintainers or forks with an Apple Developer ID certificate can pass environment variables directly to `scripts/package_app.sh`:

```bash
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-keychain-profile" \
bash scripts/package_app.sh
```

When `DEVELOPER_ID` is unset (the default), `scripts/package_app.sh` uses free ad-hoc signing (`--sign -`).

---

## 简体中文

### 1. 下载与校验（可选）

1. 前往 [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest) 下载最新的 `LoopView-<version>-arm64.dmg`（及可选的 `.sha256` 校验文件）。
2. 在「终端」中校验文件完整性：
   ```bash
   shasum -a 256 -c LoopView-1.3.0-arm64.dmg.sha256
   ```
   若输出 `LoopView-1.3.0-arm64.dmg: OK`，说明安装包完整无篡改。

### 2. 安装应用

1. 双击打开下载的 `.dmg` 镜像文件。
2. 将 **LoopView.app** 拖入右侧的 **Applications（应用程序）** 文件夹。

### 3. 首次启动提示（macOS Gatekeeper 说明）

LoopView 为完全免费的开源软件，默认采用 **ad-hoc 本地签名**（未使用付费 Apple 开发者账号公证）。从网络下载后在另一台 Mac 上首次打开时，macOS Gatekeeper 可能会提示「**无法验证开发者**」或「**应用已损坏，无法打开**」（此为 macOS 针对未公证开源应用的隔离属性机制，并非文件损坏）。

任选以下任一方式解除隔离即可（仅首次需要）：

- **方式 A — 终端一行命令（最快推荐）**：
  ```bash
  xattr -cr /Applications/LoopView.app
  open /Applications/LoopView.app
  ```
- **方式 B — 系统设置界面**：
  1. 在「应用程序」中双击 **LoopView.app**，关闭拦截弹窗。
  2. 打开 **系统设置 -> 隐私与安全性**。
  3. 向下滚动至「安全性」区域，点击「**仍要打开**」按钮。
  4. 再次确认「打开」并输入开机密码/触控 ID 即可正常使用。

### 4. 维护者可选：使用个人 Developer ID 签名与公证

如 Fork 维护者拥有个人 Apple 开发者签名证书，可通过环境变量直接启用正式签名与公证：

```bash
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-keychain-profile" \
bash scripts/package_app.sh
```

不设置 `DEVELOPER_ID` 时，脚本默认保持免费 ad-hoc 签名（`--sign -`）。
