<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>原生 macOS Apple Silicon 極速看圖、軌跡板無限參考圖畫布與審片比較工作室</strong>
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
  <a href="README.zh-Hans.md">简体中文</a> ·
  <strong>繁體中文</strong> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.ko.md">한국어</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.fr.md">Français</a> ·
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** 是一款以純原生 Swift、AppKit 與 SwiftUI 打造的 macOS（Apple Silicon）影像工作台，專為插畫師、概念美術、攝影師與設計師設計。它結合高速看圖審片、專為 Apple 觸控式軌跡板調校的無限參考圖畫布（`.looop`）與像素級影像比較——零第三方相依套件、100% 本機執行、零遙測追蹤。

## 介面與功能展示

### 1. 瀏覽模式、三版面零重疊網格與畫布暫存塢

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="LoopView 瀏覽模式、多選批次列與畫布暫存塢" width="100%">
</p>

- **三種零重疊自適應版面**：即時切換 **等高自適應（Justified）**、**等寬格狀（Uniform Grid）** 與 **瀑布流（Masonry）**；透過零解碼影像標頭探測（`CGImageSource`）與磁碟 LRU 縮圖快取，混排超寬與直式圖片同樣清晰零重疊。
- **高速多選與批次審片**：點擊零延遲回應，支援空白處框選（Marquee）、`Shift` 區間選取、`Cmd` 切換選取與 `Cmd+A` 全選；底部懸浮多選批次工具列支援一鍵傳送至畫布、比較、通過／待定／淘汰、丟到垃圾桶，以及常用資料夾快速移檔與還原。
- **可收合畫布暫存塢 & 免解壓直讀 ZIP/CBZ**：直接將縮圖拖曳至底部畫布暫存塢（或頂部「畫布」分頁）即可邊瀏覽邊蒐集參考圖；支援免解壓純記憶體讀取 `.zip` / `.cbz` 漫畫壓縮檔，右側即時顯示 RGB 色階分佈與 EXIF 資訊。

---

### 2. 專為觸控式軌跡板打造的無限參考圖畫布

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="LoopView 無限參考圖畫布與檢閱器即時連動" width="100%">
</p>

- **原生 AppKit 軌跡板手勢體驗**：雙指慣性流暢平移、游標定點開合縮放、**游標懸停雙指旋轉**（無須先點擊選取，於 `0° / 90° / 180° / 270°` 自動 `±3°` 磁吸對齊，按住 `Option` 可暫時關閉吸附），以及 180ms 緩動單指連點兩下縮放符合 ↔ 還原視角。
- **流暢 120fps 非阻塞動態回饋**：在畫布圖片上雙指點兩下即可快速移出畫布（220ms 智慧分流，絕不刪除磁碟原檔，頂部支援一鍵還原）並帶有縮放淡出動畫；滑鼠懸停即現 `1:1` / `×` 迷你控制膠囊，按空白鍵開啟全解析度 **Quick Peek**。
- **可攜式 `.looop` 畫布、純淨全螢幕（`⌘⇧F`）與檢閱器連動**：支援格狀排列、智慧緊湊排列、統一寬／高／視覺面積、無邊框 **純淨畫布全螢幕**（`⌘⇧F`，滑鼠移至頂部邊緣喚出極簡 HUD）、視窗置頂（`T`）與滴管取色（`E`）；在畫布點選圖片時，右側檢閱器即時同步色階分佈圖、EXIF 與審片標籤。

---

### 3. 內建軌跡板指南與 29 項自訂快速鍵

<p align="center">
  <img src="../assets/screenshot-help.png" alt="LoopView 說明與軌跡板手勢指南" width="100%">
</p>

- **一鍵 `?` 隨時查閱**：透過工具列、選單列或 `?` 快速鍵開啟內建說明指南，完整瀏覽軌跡板手勢、工作室實戰流程，以及即時反映目前自訂設定的動態快速鍵總覽。
- **29 項動作自由錄製**：於設定面板中自訂導覽、瀏覽審片、畫布（含純淨全螢幕 `⌘⇧F`）、顯示工具與視窗快速鍵，內建即時衝突偵測、單項重設與全部恢復預設。

---

### 4. 工作室聲學音效、120fps 動畫與 10 國語言即時切換

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="LoopView 設定面板：音效、動畫與多語言切換" width="100%">
</p>

- **零檔案程序化聲學音效**：於記憶體中即時合成 44.1kHz 細膩柔和音效，涵蓋審片標記、畫布增刪、90° 角度吸附與還原動作，提供總開關、音量滑桿與即時試聽。
- **動畫總控、預設看圖軟體 & 10 國語言免重啟切換**：隨時開關 120fps 流體動畫與滑動膠囊（自動遵循 macOS「減少動態效果」），支援 **10 種語言**即時套用、一鍵設為 **macOS 預設看圖軟體**（可隨時回復 Apple 預覽程式），並內建 GitHub Releases SHA-256 自動更新。

---

## 比較模式與工作室功能

- **並排同步縮放 & 拉簾比較（`K`）**：支援雙圖同步縮放平移或拖曳垂直拉簾逐像素比對細節，附帶左右互換、灰階明度檢視（`G`）與底部底片列指派槽位。
- **非破壞性快速編輯與批次匯出**：鎖定比例視覺裁切另存新檔（`自由` / `1:1` / `4:3` / `16:9`，絕不覆蓋原圖）、90° 旋轉／翻轉副本，以及支援 `JPEG` / `PNG` / `HEIC` / `TIFF` 與長邊縮放的批次匯出。
- **極簡燈箱預覽模式 & 預設看圖軟體**：在 Finder 連按圖片即以貼合長寬比的純淨燈箱視窗開啟，瀏覽格狀中連按任意縮圖亦可直入全視窗燈箱預覽——配備自動隱藏懸浮 HUD、按需底片列、右上角懸浮 EXIF／色階分佈卡（`I`）、完整軌跡板縮放平移旋轉與傳送至畫布（`C`），按 `Tab` 一鍵展開完整工作台。
- **解耦零卡頓引擎 & 遞迴子目錄防護**：高頻 HUD／檢閱器狀態解耦、隱藏視圖真休眠、4 路有界縮圖解碼池、遞迴子目錄串流載入與大型資料夾防護視窗、支援「無標籤」篩選，全面支援主流與 RAW 影像。
- **多視窗獨立工作區（`Cmd+N`）與工作階段還原**：同時開啟多個獨立視窗並行作業，啟動時自動還原上次資料夾、工作模式、分割比例與自動儲存的畫布草稿。

## 安裝與首次啟動（macOS Gatekeeper）

1. 從 [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest) 下載最新的 `LoopView-<version>-arm64.dmg`（及選用 `.sha256` 校驗檔）。
2. 開啟 DMG，將 **LoopView.app** 拖曳至 **Applications（應用程式）** 資料夾。
3. 本專案以開源免費 ad-hoc 簽章發佈（未經 Apple 公證），在其他 Mac 首次開啟時 macOS Gatekeeper 可能會跳出提示。請於終端機執行一次：

```bash
xattr -cr /Applications/LoopView.app
```

或前往 **系統設定 -> 隱私權與安全性** 點選 **強制打開**。詳細步驟與 SHA-256 驗證方式請參閱 [INSTALL.md](../../INSTALL.md)。

## 從原始碼建置

**系統需求**：macOS 14.0+（Apple Silicon `arm64`）與 Xcode 15.4+（Swift 5.10+）。

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# 驗證 10 種語言完整性與零 UI Emoji
python3 scripts/check_i18n.py

# 執行全部 21 項 XCTest 測試
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# 建置 Release .app、.dmg、.sha256 並安裝至 /Applications/LoopView.app
bash scripts/package_app.sh
```

## 本機優先隱私原則

LoopView 100% 於本機 Mac 離線運作，零帳號、零分析追蹤、零遙測資料、零第三方 SDK。唯一可選網路連線僅為向公開 GitHub Releases 檢查更新，可於 **設定 -> 更新** 中關閉。詳見 [SECURITY.md](../../SECURITY.md) 與 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)。

## 參與貢獻與授權條款

歡迎回報問題、提交 PR 或協助潤飾多語言翻譯，詳情請見 [CONTRIBUTING.md](../../CONTRIBUTING.md) 與 [CHANGELOG.md](../../CHANGELOG.md)。

LoopView 依據 **GNU General Public License v3.0（GPLv3）** 授權發佈，完整內容請參閱 [LICENSE](../../LICENSE)。
