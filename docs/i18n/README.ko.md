<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>네이티브 macOS Apple Silicon 이미지 브라우저, 트랙패드 중심 무한 레퍼런스 캔버스 및 리뷰 스튜디오</strong>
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
  <a href="README.ja.md">日本語</a> ·
  <strong>한국어</strong> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.fr.md">Français</a> ·
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView**는 일러스트레이터, 콘셉트 아티스트, 포토그래퍼, 디자이너를 위해 순수 Swift, AppKit, SwiftUI로 제작된 네이티브 macOS(Apple Silicon) 앱입니다. 초고속 이미지 브라우징과 선별, Apple Magic Trackpad에 최적화된 무한 레퍼런스 보드(`.looop`), 그리고 픽셀 단위 비교 스튜디오를 외부 패키지 의존성 없이 100% 로컬 환경에서 제공합니다.

## 주요 화면 및 기능 소개

### 1. 브라우저 모드, 3종 겹침 제로 레이아웃 및 캔버스 독

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="LoopView 브라우저 모드, 다중 선택 바 및 캔버스 독" width="100%">
</p>

- **겹침 제로 3종 레이아웃**: **균등 높이(Justified)**, **균일 격자(Uniform Grid)**, **메이슨리(Masonry)**를 즉시 전환할 수 있으며, 디코딩 없는 헤더 비율 감지(`CGImageSource`)와 디스크 LRU 썸네일 캐시로 가로·세로 비율이 섞여도 깔끔하게 정렬됩니다.
- **정밀 다중 선택 및 일괄 선별**: 지연 없는 즉시 클릭과 드래그 범위 선택(Marquee), `Shift` 연속 선택, `Cmd` 개별 토글, `Cmd+A` 전체 선택을 지원합니다. 플로팅 일괄 작업 바(캔버스로 보내기, 비교, 승인/보류/제외, 휴지통 이동)와 즐겨찾기 폴더 원클릭 이동(실행 취소 지원)을 제공합니다.
- **접이식 캔버스 독 & 압축 해제 없는 ZIP/CBZ**: 브라우저 흐름을 끊지 않고 썸네일을 하단 캔버스 독이나 상단 **캔버스** 탭으로 드래그해 추가할 수 있으며, `.zip`/`.cbz` 파일을 메모리에서 바로 열어 RGB 히스토그램과 EXIF를 함께 확인합니다.

---

### 2. Magic Trackpad 중심 무한 레퍼런스 캔버스

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="LoopView 무한 레퍼런스 캔버스 및 실시간 인스펙터 연동" width="100%">
</p>

- **네이티브 AppKit 트랙패드 엔진**: 관성이 살아있는 두 손가락 이동, 커서 기준 핀치 줌, **호버 두 손가락 회전**(미리 클릭할 필요 없이 `0° / 90° / 180° / 270°`에서 `±3°` 자석 스냅, `Option` 키로 해제), 180ms 이징 기반 단일 더블클릭 줌 맞춤↔복원을 지원합니다.
- **부드러운 120fps 논블로킹 모션**: 캔버스 이미지 위에서 두 손가락으로 두 번 탭하면 보드에서 즉시 제거되며(220ms 스마트 판별, 디스크 원본 보존, 원클릭 실행 취소), 호버 시 나타나는 미니 필(`1:1` / `×`)과 `Space` 키 기반 고해상도 **Quick Peek**를 제공합니다.
- **`.looop` 보드, 순수 전체 화면(`⌘⇧F`) 및 실시간 인스펙터 동기화**: 격자 정렬, 최적 패킹, 크기 균일화, 보더리스 **순수 캔버스 전체 화면**(`⌘⇧F`, 상단 호버 HUD), 항상 위에 표시(`T`), 스포이드(`E`)를 지원하며, 캔버스에서 이미지를 선택하면 우측 인스펙터에 히스토그램과 EXIF가 실시간 반영됩니다.

---

### 3. Magic Trackpad 가이드 및 29종 사용자 지정 단축키

<p align="center">
  <img src="../assets/screenshot-help.png" alt="LoopView 내장 도움말 및 트랙패드 가이드" width="100%">
</p>

- **언제든 `?` 키로 여는 내장 가이드**: 툴바, 메뉴 막대 또는 `?` 단축키로 트랙패드 제스처, 스튜디오 워크플로, 그리고 현재 사용자 바인딩이 실시간 반영되는 단축키 치트시트를 확인할 수 있습니다.
- **29개 단축키 자유 설정**: 탐색, 브라우저/리뷰, 캔버스(순수 전체 화면 `⌘⇧F` 포함), 보기/도구, 파일/창 영역의 단축키를 네이티브 레코더로 변경하고 실시간 충돌 감지 및 개별/전체 초기화를 지원합니다.

---

### 4. 스튜디오 효과음, 120fps 애니메이션 및 10개 언어 즉시 전환

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="LoopView 설정 화면: 스튜디오 효과음, 애니메이션 및 언어 전환" width="100%">
</p>

- **외부 파일 없는 프로시저럴 스튜디오 오디오**: 승인, 캔버스 작업, 90° 각도 스냅, 실행 취소 시 메모리에서 직접 합성한 44.1kHz 부드러운 어쿠스틱 피드백을 재생하며, ON/OFF, 음량 슬라이더, 미리듣기 버튼을 제공합니다.
- **애니메이션 마스터 스위치, 기본 뷰어 설정 & 10개 언어 즉시 전환**: 120fps 플루이드 애니메이션을 자유롭게 제어하고(macOS 동작 줄이기 자동 반영), **10개 언어**를 재시작 없이 전환하며, 원클릭으로 **macOS 기본 이미지 뷰어** 지정(Apple 미리보기 복원 지원)과 GitHub Releases SHA-256 자동 업데이트를 제공합니다.

---

## 비교 모드 및 핵심 기능

- **나란히 비교 & 분할 커튼(`K`)**: 동기화된 줌/이동 또는 드래그 가능한 수직 분할 커튼으로 두 이미지의 미세한 차이를 확인하고, 좌우 교체, 흑백 보기(`G`), 하단 필름스트립 지정을 지원합니다.
- **비파괴 빠른 편집 & 일괄 내보내기**: 비율 고정 시각 자르기 및 다른 이름으로 저장(`자유`, `1:1`, `4:3`, `16:9` — 원본 보존), 90° 회전/반전 사본 저장, `JPEG`/`PNG`/`HEIC`/`TIFF` 일괄 내보내기(품질 및 긴 변 리사이즈).
- **인스턴트 라이트박스 미리보기 & 기본 뷰어**: Finder에서 이미지를 이중 클릭하면 비율에 맞춘 순수 라이트박스 창으로 즉시 열리며, 브라우저 그리드 썸네일 이중 클릭도 전체 뷰포트 라이트박스로 전환됩니다. 자동 숨김 HUD, 미니 필름스트립, 플로팅 EXIF/히스토그램 카드(`I`), 트랙패드 줌·이동·회전, 리뷰/캔버스 연동(`C`) 및 `Tab` 원클릭 작업 공간 전환을 지원합니다.
- **분리형 제로-랙 엔진 & 재귀 하위 폴더 가드**: 고빈도 HUD/인스펙터 상태 분리, 숨겨진 뷰포트 완전 절전, 4-way 썸네일 디코딩 제한, 스트리밍 재귀 하위 폴더 스캔 및 대용량 폴더 알림, '태그 없음' 색상 필터를 제공합니다.
- **다중 창(`Cmd+N`) & 세션 자동 복원**: 독립된 여러 창을 동시에 열고, 앱 재실행 시 마지막 폴더, 작업 모드, 분할 비율 및 자동 저장 캔버스 초안을 복원합니다.

## 설치 및 첫 실행 안내 (macOS Gatekeeper)

1. [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest)에서 최신 `LoopView-<version>-arm64.dmg`(및 선택적 `.sha256` 파일)를 다운로드합니다.
2. DMG를 열고 **LoopView.app**을 **Applications(응용 프로그램)** 폴더로 드래그합니다.
3. 오픈소스 무료 ad-hoc 서명으로 배포되므로(Apple 공증 미포함), 다른 Mac에서 최초 실행 시 Gatekeeper 경고가 표시될 수 있습니다. 터미널에서 한 번 실행해 주세요:

```bash
xattr -cr /Applications/LoopView.app
```

또는 **시스템 설정 -> 개인정보 보호 및 보안**에서 **확인 없이 열기**를 클릭하세요. SHA-256 검증 및 상세 안내는 [INSTALL.md](../../INSTALL.md)를 참고하세요.

## 소스에서 빌드하기

**요구 사양**: macOS 14.0+(Apple Silicon `arm64`) 및 Xcode 15.4+(Swift 5.10+).

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# 10개 언어 정합성 및 제로 UI Emoji 검증
python3 scripts/check_i18n.py

# 전체 21개 XCTest 실행
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Release .app, .dmg, .sha256 빌드 및 /Applications/LoopView.app 설치
bash scripts/package_app.sh
```

## 로컬 우선 개인정보 보호

LoopView는 계정, 분석 도구, 원격 측정, 외부 SDK 없이 100% 로컬 Mac에서 동작합니다. 선택적 네트워크 요청은 공개 GitHub Releases 버전 확인뿐이며 **설정 -> 업데이트**에서 끌 수 있습니다. 자세한 내용은 [SECURITY.md](../../SECURITY.md)와 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)를 참조하세요.

## 기여 및 라이선스

버그 제보, PR, 번역 개선은 언제나 환영합니다. [CONTRIBUTING.md](../../CONTRIBUTING.md) 및 [CHANGELOG.md](../../CHANGELOG.md)를 확인해 주세요.

LoopView는 **GNU General Public License v3.0 (GPLv3)** 라이선스를 따릅니다. 전문은 [LICENSE](../../LICENSE)에서 확인할 수 있습니다.
