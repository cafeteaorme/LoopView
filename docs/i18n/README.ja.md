<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>ネイティブ macOS Apple Silicon 画像ブラウザー・トラックパッド最適化リファレンスキャンバス＆選別スタジオ</strong>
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
  <a href="README.zh-Hant.md">繁體中文</a> ·
  <strong>日本語</strong> ·
  <a href="README.ko.md">한국어</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.fr.md">Français</a> ·
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** は、イラストレーター・コンセプトアーティスト・フォトグラファー・デザイナーのために純粋な Swift / AppKit / SwiftUI で開発されたネイティブ macOS（Apple Silicon）アプリです。高速な画像閲覧・選別、Magic Trackpad に最適化された無限リファレンスボード（`.looop`）、そしてピクセル単位の画像比較をひとつに統合。外部ライブラリ依存ゼロ、テレメトリゼロ、100% ローカルで軽快に動作します。

## ビジュアル機能紹介

### 1. ブラウザーモード、3種レイアウト＆キャンバスドック

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="LoopView ブラウザーモード・複数選択バー・キャンバスドック" width="100%">
</p>

- **重なりゼロの3種レイアウト**：**均等高さ（Justified）**・**均一グリッド（Uniform Grid）**・**メイソンリー（Masonry）**を瞬時に切替。デコード不要のヘッダー寸法取得（`CGImageSource`）とディスク LRU サムネイルキャッシュにより、横長・縦長画像が混在しても一切重なりません。
- **本格的な複数選択＆高速選別**：遅延ゼロのクリック応答に加え、範囲マーキー選択、`Shift` 連続選択、`Cmd` 個別切替、`Cmd+A` 全選択に対応。フローティング一括操作バー（キャンバスへ送る、比較、採用／保留／不採用、ゴミ箱移動）やお気に入りフォルダへのワンクリック移動（取り消し対応）を備えています。
- **折りたたみ式キャンバスドック＆解凍不要 ZIP/CBZ**：ブラウザーを離れずにサムネイルを下部のキャンバスドック（または上部「キャンバス」タブ）へドロップ可能。`.zip` / `.cbz` アーカイブもディスク展開せずメモリから直接閲覧でき、RGB ヒストグラムや EXIF インスペクタと連動します。

---

### 2. Magic Trackpad 最適化・無限リファレンスキャンバス

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="LoopView 無限リファレンスキャンバスとインスペクタ連動" width="100%">
</p>

- **ネイティブ AppKit トラックパッド操作**：2本指の慣性付きスムーズパン、カーソル基準ピンチズーム、**ホバー2本指回転**（事前クリック不要、`0° / 90° / 180° / 270°` への `±3°` マグネットスナップ対応、`Option` で一時解除）、180ms イージング付きシングルダブルクリックによるフィット拡大↔復元を搭載。
- **軽快な 120fps ノンブロッキング演出**：画像上での2本指ダブルタップでボードから素早く除外（220ms スマート判別、元ファイルは削除せずワンクリックで復元可能）。ホバー時のミニピル（`1:1` / `×`）や、`Space` キーによるフル解像度 **Quick Peek** にも対応します。
- **`.looop` ボード保存・ピュア全画面（`⌘⇧F`）＆インスペクタ自動同期**：グリッド整列・最適パッキング・サイズ統一、ボーダーレスの**ピュアキャンバス全画面**（`⌘⇧F`・上端ホバー HUD）、常に最前面表示（`T`）、スポイト（`E`）を完備。キャンバス上の画像を選ぶと右側インスペクタへヒストグラム・EXIF・レビュー状態が即座に同期されます。

---

### 3. トラックパッドガイド＆29種のカスタムショートカット

<p align="center">
  <img src="../assets/screenshot-help.png" alt="LoopView ヘルプ＆トラックパッドガイド" width="100%">
</p>

- **いつでも `?` で開けるガイド**：ツールバー・メニューバー・`?` キーから操作ガイドを表示。トラックパッドジェスチャー、ワークフロー解説、現在のキー設定をリアルタイム反映したショートカット一覧を確認できます。
- **29アクションを自由に再割り当て**：ナビゲーション・選別・キャンバス（ピュア全画面 `⌘⇧F` 含む）・表示ツール・ウィンドウ操作のキーをネイティブレコーダーで設定可能。競合検知や個別／一括リセットにも対応しています。

---

### 4. スタジオ効果音・120fps アニメーション＆10言語リアルタイム切替

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="LoopView 設定画面：効果音・アニメーション・10言語切替" width="100%">
</p>

- **音声ファイル不要のプロシージャル音響**：採用・キャンバス操作・90° スナップ・取り消し時にメモリ上で合成した 44.1kHz の心地よいスタジオ効果音を再生。ON/OFF、音量スライダー、試聴ボタンを備えています。
- **アニメーション制御・デフォルトビューア設定＆10言語即時切替**：120fps フルイドアニメーションを自由に制御（macOS「視差効果を減らす」対応）、**10言語**を再起動なしで切替可能。ワンクリックで **macOS デフォルト画像ビューア**に設定（Apple プレビューへの復元もワンクリック）でき、GitHub Releases の SHA-256 検証付き更新にも対応しています。

---

## 比較モード＆主要機能

- **並べて比較＆分割カーテン（`K`）**：ズーム・パン同期またはドラッグ可能な垂直分割カーテンで微細な差分を確認。左右入れ替え、グレースケール表示（`G`）、下部フィルムストリップからの左右割り当てに対応。
- **非破壊クイック編集＆一括書き出し**：比率固定トリミング別名保存（`自由` / `1:1` / `4:3` / `16:9`、元ファイル非破壊）、90° 回転・反転コピー、`JPEG` / `PNG` / `HEIC` / `TIFF` 一括書き出し（画質・長辺リサイズ対応）。
- **インスタントライトボックスプレビュー＆デフォルトビューア**：Finder で画像をダブルクリックすると縦横比フィットの純粋なライトボックスで即座に開き、ブラウザーのサムネイルをダブルクリックしても全画面ライトボックスへ移行。自動フェード HUD、ミニフィルムストリップ、浮遊 EXIF／ヒストグラムカード（`I`）、トラックパッド操作・レビュー・キャンバス送信（`C`）、`Tab` でのワンクリック展開に対応。
- **疎結合ゼロラグエンジン＆再帰サブフォルダ対応**：高頻度 HUD／インスペクタ状態の分離、非表示ビューの完全休止、4並列サムネイルデコード制限、再帰スキャン＋大規模フォルダ保護ダイアログ、「タグなし」カラーフィルターを実現。
- **マルチウィンドウ（`Cmd+N`）＆セッション自動復元**：独立した複数ウィンドウを同時に開け、前回フォルダ・表示モード・分割比・自動保存キャンバス下書きを次回起動時に復元できます。

## インストールと初回起動（macOS Gatekeeper）

1. [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest) から最新の `LoopView-<version>-arm64.dmg`（および任意の `.sha256`）をダウンロードします。
2. DMG を開き、**LoopView.app** を **Applications** フォルダへドラッグします。
3. オープンソース版は無料の ad-hoc 署名で配布しているため（Apple 公証なし）、別の Mac で初回起動時に Gatekeeper の警告が表示される場合があります。ターミナルで一度実行してください：

```bash
xattr -cr /Applications/LoopView.app
```

または **システム設定 -> プライバシーとセキュリティ** から **このまま開く** を選択してください。SHA-256 検証手順の詳細は [INSTALL.md](../../INSTALL.md) をご覧ください。

## ソースからのビルド

**動作環境**：macOS 14.0+（Apple Silicon `arm64`）、Xcode 15.4+（Swift 5.10+）。

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# 10言語の整合性とゼロ UI Emoji を検証
python3 scripts/check_i18n.py

# 全21件の XCTest を実行
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# リリース版 .app / .dmg / .sha256 をビルドし /Applications/LoopView.app へインストール
bash scripts/package_app.sh
```

## ローカルファーストのプライバシー

LoopView はアカウント不要・解析ゼロ・テレメトリゼロ・外部 SDK ゼロで 100% ローカル動作します。任意の通信は公開 GitHub Releases の更新確認のみで、**設定 -> アップデート**から無効化できます。詳細は [SECURITY.md](../../SECURITY.md) および [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) を参照してください。

## コントリビュート＆ライセンス

バグ報告・PR・翻訳改善を歓迎します。[CONTRIBUTING.md](../../CONTRIBUTING.md) と [CHANGELOG.md](../../CHANGELOG.md) をご確認ください。

LoopView は **GNU General Public License v3.0 (GPLv3)** の下で公開されています。全文は [LICENSE](../../LICENSE) にあります。
