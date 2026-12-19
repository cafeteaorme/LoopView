<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>Nativer macOS Apple-Silicon-Bildbrowser, Trackpad-first endlose Referenz-Leinwand &amp; Studio-Prüfwerkzeug</strong>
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
  <a href="README.ko.md">한국어</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.fr.md">Français</a> ·
  <strong>Deutsch</strong> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** ist eine schnelle, abhängigkeitsfreie native macOS-App (Apple Silicon) in Swift, AppKit und SwiftUI für Illustratoren, Concept Artists, Fotografen und Designer. Sie vereint einen blitzschnellen Bildbrowser mit Sichtungswerkzeugen, ein für das Apple Magic Trackpad maßgeschneidertes endloses Referenz-Board (`.looop`) und einen pixelgenauen Bildvergleich—100 % lokal, ohne Telemetrie und ohne externe Pakete.

## Visuelle Funktionsübersicht

### 1. Browser-Modus, 3 überlappungsfreie Layouts & Leinwand-Dock

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="LoopView Browser-Modus mit Mehrfachauswahl und Leinwand-Dock" width="100%">
</p>

- **3 überlappungsfreie Layouts**: Wechsle nahtlos zwischen **Ausgeglichen** (adaptive Zeilen gleicher Höhe), **Gleichmäßiges Raster** (zentrierte, unbeschnittene Karten) und **Masonry** (Wasserfall-Spalten)—gestützt durch dekodierungsfreie Header-Abfrage (`CGImageSource`) und LRU-Festplatten-Vorschaucache.
- **Echte Mehrfachauswahl & Stapel-Sichtung**: Verzögerungsfreier Klick, Rahmenauswahl (Marquee), `Umschalt`-Bereich, `Cmd`-Umschalten und `Cmd+A` Alle auswählen; schwebende Stapelleiste (`An Leinwand senden`, `Vergleichen`, `Freigeben / Vielleicht / Ablehnen`, `Papierkorb`) sowie Favoritenordner mit Widerrufen.
- **Klappbares Leinwand-Dock & ZIP/CBZ ohne Entpacken**: Ziehe Vorschaubilder direkt in das untere Leinwand-Dock (oder auf den oberen **Leinwand**-Tab), ohne den Browser zu verlassen; öffne `.zip`- und `.cbz`-Archive direkt im Arbeitsspeicher samt RGB-Histogramm und EXIF-Inspektor.

---

### 2. Trackpad-first endlose Referenz-Leinwand

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="LoopView endlose Referenz-Leinwand mit Live-Inspektor" width="100%">
</p>

- **Gebaut für das Apple Magic Trackpad**: Reines AppKit-`NSView` mit trägheitsgeführtem Zwei-Finger-Schwenken, zeigerzentriertem Pinch-Zoom, **Hover-Rotation** mit magnetischem `±3°`-Einrasten bei `0° / 90° / 180° / 270°` (`Option` zum Umgehen) und sanftem 180-ms-Doppelklick zum Einpassen und Wiederherstellen.
- **Flüssige 120fps-Bewegung ohne Blockieren**: Zwei-Finger-Doppeltipp auf ein Bild entfernt es vom Board (220 ms intelligente Unterscheidung, löscht niemals Dateien auf der Festplatte, Ein-Klick-Widerrufen) mit eleganter Ausblendanimation; beim Überfahren erscheint die `1:1` / `×`-Kapsel, und `Leertaste` öffnet die **Schnellvorschau** in voller Auflösung.
- **Portable `.looop`-Boards, Reiner Vollbildmodus (`⌘⇧F`) & Live-Inspektor**: Raster-Anordnung, optimales Packen, Größenangleichung, rahmenloser **Reiner Leinwand-Vollbildmodus** (`⌘⇧F` mit oberem Hover-HUD), **Immer im Vordergrund** (`T`), **Pipette** (`E`) sowie sofortige Synchronisation des rechten Inspektors mit der Leinwand-Auswahl.

---

### 3. Magic-Trackpad-Leitfaden & 29 anpassbare Kurzbefehle

<p align="center">
  <img src="../assets/screenshot-help.png" alt="LoopView integrierter Hilfe- und Trackpad-Leitfaden" width="100%">
</p>

- **Jederzeit per `?` abrufbar**: Öffne den **Hilfe- & Trackpad-Leitfaden** über Symbolleiste, Menüleiste oder `?` für eine Übersicht aller Gesten, Studio-Workflows und einer dynamischen Kurzbefehl-Referenz.
- **29 frei belegbare Aktionen**: Passe jeden Kurzbefehl (inkl. Reiner Vollbildmodus `⌘⇧F`) in den Einstellungen mit dem nativen Tasten-Rekorder an—inklusive Live-Konflikterkennung, Einzel- und Gesamt-Reset.

---

### 4. Studio-Soundeffekte, 120fps-Animationen & 10 Live-Sprachen

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="LoopView Einstellungen: Studio-Soundeffekte, Animationen und Sprachauswahl" width="100%">
</p>

- **Prozedurales Studio-Audio ohne Audiodateien**: Dezente, im Speicher erzeugte 44,1-kHz-Klänge für Bewertungen, Leinwand-Aktionen, 90°-Einrasten und Widerrufen—mit Schalter, Lautstärkeregler und Vorschau.
- **Animations-Hauptschalter, Standard-Bildbetrachter & 10 Live-Sprachen**: Steuere 120fps-Animationen jederzeit (respektiert macOS *Bewegung reduzieren*), wechsle ohne Neustart zwischen **10 Sprachen**, lege LoopView per Klick als **macOS-Standard-Bildbetrachter** fest (inkl. Apple-Vorschau-Wiederherstellung) und prüfe auf SHA-256-verifizierte GitHub-Releases.

---

## Vergleichsmodus & weitere Stärken

- **Nebeneinander & Geteilter Vorhang (`K`)**: Vergleiche zwei Bilder mit synchronisiertem Zoom/Schwenken oder verschiebbarem Trennvorhang, L/R-Tausch, Graustufen (`G`) und Filmstreifen-Zuweisung.
- **Nicht-destruktive Schnellbearbeitung & Stapelexport**: Visuelles Zuschneiden mit festem Seitenverhältnis (`Frei`, `1:1`, `4:3`, `16:9`—überschreibt niemals Originale), 90°-Dreh-/Spiegelkopien sowie Stapelexport (`JPEG`, `PNG`, `HEIC`, `TIFF`) mit Qualitäts- und Kantengrößenwahl.
- **Sofort-Lightbox-Vorschau & Standard-Betrachter**: Doppelklick im Finder öffnet ein puristisches, an das Bildseitenverhältnis angepasstes Fenster ohne Seitenleisten; Doppelklick auf eine Browser-Vorschau wechselt direkt in die randlose Lightbox—mit ausblendbarem HUD, Mini-Filmstreifen, schwebender EXIF-/Histogramm-Karte (`I`), vollen Trackpad-Gesten, Bewertung/Leinwand-Integration (`C`) und Wechsel in den Arbeitsbereich per `Tab`.
- **Entkoppelte Zero-Lag-Engine & rekursive Ordnerprüfung**: Getrennter HUD-/Inspektor-Status, Ruhezustand für ausgeblendete Ansichten, 4-fach begrenzter Vorschau-Pool, rekursiver Unterordner-Scan mit Großordner-Schutz und Filter **Ohne Farb-Tag**.
- **Mehrere Fenster (`Cmd+N`) & Sitzungswiederherstellung**: Öffne unabhängige Fenster nebeneinander und stelle beim Start automatisch Ordner, Modus, Trennverhältnis und Leinwand-Entwurf wieder her.

## Installation & Erststart (macOS Gatekeeper)

1. Lade die neueste `LoopView-<version>-arm64.dmg` (und optional `.sha256`) von [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest) herunter.
2. Öffne das DMG und ziehe **LoopView.app** in **Programme (Applications)**.
3. Da LoopView als Open-Source-Projekt kostenlos ad-hoc signiert wird (ohne Apple-Notarisierung), zeigt macOS Gatekeeper auf anderen Macs beim ersten Start ggf. eine Warnung. Führe einmalig im Terminal aus:

```bash
xattr -cr /Applications/LoopView.app
```

Oder öffne **Systemeinstellungen -> Datenschutz & Sicherheit** und klicke auf **Dennoch öffnen**. Details und SHA-256-Prüfung findest du in [INSTALL.md](../../INSTALL.md).

## Aus dem Quellcode bauen

**Voraussetzungen**: macOS 14.0+ (Apple Silicon `arm64`) und Xcode 15.4+ (Swift 5.10+).

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# 10-Sprachen-Vollständigkeit & 0 UI-Emojis prüfen
python3 scripts/check_i18n.py

# Alle 21 XCTest-Tests ausführen
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Release .app, .dmg, .sha256 bauen und nach /Applications/LoopView.app installieren
bash scripts/package_app.sh
```

## Lokale Privatsphäre

LoopView arbeitet zu 100 % lokal ohne Konto, ohne Analysen, ohne Telemetrie und ohne Drittanbieter-SDKs. Die einzige optionale Netzwerkabfrage prüft öffentliche GitHub Releases und lässt sich unter **Einstellungen -> Updates** deaktivieren. Mehr in [SECURITY.md](../../SECURITY.md) und [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).

## Mitwirken & Lizenz

Beiträge, Fehlerberichte und Übersetzungsverbesserungen sind herzlich willkommen—siehe [CONTRIBUTING.md](../../CONTRIBUTING.md) und [CHANGELOG.md](../../CHANGELOG.md).

LoopView steht unter der **GNU General Public License v3.0 (GPLv3)**. Volltext in [LICENSE](../../LICENSE).
