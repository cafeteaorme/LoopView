<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>Visionneuse d’images native macOS Apple Silicon, canevas de références infini pour Trackpad et studio de tri</strong>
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
  <strong>Français</strong> ·
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** est une application macOS (Apple Silicon) rapide et sans dépendance externe, conçue en Swift, AppKit et SwiftUI pour les illustrateurs, concept artists, photographes et designers. Elle réunit une visionneuse de tri ultrarapide, un tableau de références infini (`.looop`) pensé pour l’Apple Magic Trackpad et un outil de comparaison au pixel près—100 % local et sans aucune télémétrie.

## Présentation visuelle des fonctionnalités

### 1. Mode Navigateur, 3 dispositions sans chevauchement et Dock du canevas

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="Mode Navigateur de LoopView avec sélection multiple et dock du canevas" width="100%">
</p>

- **3 dispositions sans chevauchement** : Basculez entre **Justifiée** (rangées adaptatives de hauteur égale), **Grille uniforme** (cartes centrées non recadrées) et **Mosaïque** (colonnes en cascade), grâce à la lecture instantanée des en-têtes (`CGImageSource`) et au cache disque LRU de vignettes.
- **Sélection multiple complète et tri par lot** : Clic sans délai, sélection au lasso (Marquee), plage `Maj`, bascule `Cmd` et `Cmd+A` Tout sélectionner ; barre flottante d’actions groupées (`Envoyer au canevas`, `Comparer`, `Approuver / À revoir / Rejeter`, `Corbeille`) et dossiers favoris en un clic avec Annuler.
- **Dock du canevas repliable et archives ZIP/CBZ en mémoire** : Glissez des vignettes vers le dock inférieur (ou l’onglet supérieur **Canevas**) sans quitter le navigateur ; ouvrez vos archives `.zip` et `.cbz` directement en mémoire avec histogramme RVB et inspecteur EXIF en direct.

---

### 2. Canevas de références infini optimisé pour Magic Trackpad

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="Canevas infini de LoopView synchronisé avec l’Inspecteur" width="100%">
</p>

- **Conçu pour l’Apple Magic Trackpad** : Vue AppKit native offrant un déplacement fluide à deux doigts avec inertie, un zoom par pincement centré sur le curseur, la **rotation au survol** avec magnétisme `±3°` à `0° / 90° / 180° / 270°` (maintenez `Option` pour ignorer) et le double-clic fluide (180 ms) pour ajuster/restaurer la vue.
- **Animations fluides à 120 ips** : Le double toucher à deux doigts retire instantanément une image du tableau (désambiguïsation de 220 ms, ne supprime jamais le fichier sur disque, Annuler en un clic) avec une animation de sortie ; survolez une image pour afficher la capsule `1:1` / `×`, ou appuyez sur `Espace` pour un **Aperçu rapide** pleine résolution.
- **Tableaux `.looop`, plein écran pur (`⌘⇧F`) et Inspecteur synchronisé** : Disposition en grille, agencement optimal, normalisation de taille, **canevas plein écran pur** (`⌘⇧F` sans bordure avec HUD discret au survol du bord supérieur), **Toujours au premier plan** (`T`), **Pipette** HEX/RVB (`E`) et synchronisation instantanée avec l’Inspecteur.

---

### 3. Guide Magic Trackpad et 29 raccourcis personnalisables

<p align="center">
  <img src="../assets/screenshot-help.png" alt="Guide d’aide et gestes Trackpad intégré à LoopView" width="100%">
</p>

- **Toujours accessible via `?`** : Ouvrez le **Guide d’aide et du Trackpad** à tout moment depuis la barre d’outils, les menus ou la touche `?` pour consulter les gestes, les flux studio et un mémo dynamique reflétant vos raccourcis actifs.
- **29 actions reconfigurables** : Personnalisez chaque raccourci (y compris le plein écran pur `⌘⇧F`) dans les Réglages via l’enregistreur de touches natif, avec détection de conflits en temps réel et réinitialisation unitaire ou globale.

---

### 4. Effets sonores de studio, animations 120 ips et 10 langues en direct

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="Réglages LoopView : effets sonores, animations et changement de langue en direct" width="100%">
</p>

- **Audio de studio procédural sans fichier externe** : Sons acoustiques subtils synthétisés en mémoire (44,1 kHz) pour les évaluations, actions du canevas, alignements à 90° et annulations—avec interrupteur, curseur de volume et écoute directe.
- **Animations fluides, visionneuse par défaut et 10 langues instantanées** : Contrôlez les animations 120 ips (respecte *Réduire les animations* de macOS), basculez entre **10 langues** sans redémarrer, définissez LoopView comme **visionneuse par défaut macOS** en un clic (restauration d’Aperçu incluse) et vérifiez les mises à jour GitHub Releases par SHA-256.

---

## Mode Comparer et atouts majeurs

- **Côte à côte et rideau partagé (`K`)** : Comparez deux images avec zoom/déplacement synchronisé ou rideau vertical coulissant, inversion G/D, aperçu niveaux de gris (`G`) et pellicule inférieure.
- **Édition rapide non destructive et exportation par lot** : Recadrage visuel à ratio verrouillé (`Libre`, `1:1`, `4:3`, `16:9`—n’écrase jamais l’original), copies pivotées/symétrisées et exportation par lot (`JPEG`, `PNG`, `HEIC`, `TIFF`) avec réglage de qualité et redimensionnement.
- **Aperçu instantané Lightbox et visionneuse par défaut** : Double-cliquer dans le Finder ouvre une fenêtre ajustée au ratio de l’image sans barre latérale, et double-cliquer sur une vignette du Navigateur bascule en aperçu Lightbox plein cadre—avec HUD escamotable, mini-pellicule, carte flottante EXIF/histogramme (`I`), gestes Trackpad complets, évaluation, envoi au canevas (`C`) et passage à l’espace complet via `Tab`.
- **Moteur découplé sans latence et dossiers récursifs** : État HUD/Inspecteur découplé, mise en veille des vues cachées, pool de décodage limité à 4 tâches, analyse récursive des sous-dossiers avec garde-fou pour grands dossiers et filtre **Sans étiquette**.
- **Multi-fenêtres (`Cmd+N`) et restauration de session** : Ouvrez plusieurs fenêtres indépendantes et retrouvez automatiquement votre dernier dossier, mode, répartition et brouillon de canevas au lancement.

## Installation et premier lancement (macOS Gatekeeper)

1. Téléchargez le dernier `LoopView-<version>-arm64.dmg` (et le fichier `.sha256` optionnel) sur [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest).
2. Ouvrez le DMG et glissez **LoopView.app** dans **Applications**.
3. LoopView étant un projet open-source signé en ad-hoc gratuitement (sans notarisation Apple), macOS Gatekeeper peut afficher un avertissement au premier lancement sur un autre Mac. Exécutez une fois dans le Terminal :

```bash
xattr -cr /Applications/LoopView.app
```

Ou ouvrez **Réglages Système -> Confidentialité et sécurité** puis cliquez sur **Ouvrir quand même**. Consultez [INSTALL.md](../../INSTALL.md) pour la vérification SHA-256 et le guide complet.

## Compiler depuis les sources

**Prérequis** : macOS 14.0+ (Apple Silicon `arm64`) et Xcode 15.4+ (Swift 5.10+).

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# Vérifier la parité des 10 langues et l’absence d’emojis UI
python3 scripts/check_i18n.py

# Lancer les 21 tests unitaires XCTest
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Compiler .app, .dmg, .sha256 et installer dans /Applications/LoopView.app
bash scripts/package_app.sh
```

## Confidentialité 100 % locale

LoopView fonctionne entièrement en local sans compte, sans suivi, sans télémétrie et sans SDK tiers. La seule requête réseau optionnelle vérifie les versions publiques sur GitHub Releases (désactivable dans **Réglages -> Mises à jour**). Détails dans [SECURITY.md](../../SECURITY.md) et [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).

## Contribuer et licence

Les contributions, signalements de bugs et améliorations de traduction sont les bienvenus—consultez [CONTRIBUTING.md](../../CONTRIBUTING.md) et [CHANGELOG.md](../../CHANGELOG.md).

LoopView est distribué sous licence **GNU General Public License v3.0 (GPLv3)**. Voir [LICENSE](../../LICENSE).
