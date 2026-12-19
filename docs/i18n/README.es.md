<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>Explorador de imágenes nativo para macOS Apple Silicon, lienzo infinito de referencias para Trackpad y estudio de revisión</strong>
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
  <strong>Español</strong> ·
  <a href="README.fr.md">Français</a> ·
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** es una aplicación nativa para macOS (Apple Silicon) desarrollada en Swift, AppKit y SwiftUI para ilustradores, artistas conceptuales, fotógrafos y diseñadores. Combina un explorador de imágenes ultrarrápido con herramientas de selección, un tablero infinito de referencias (`.looop`) optimizado para Apple Magic Trackpad y una vista de comparación precisa al píxel—100 % local, sin telemetría y sin dependencias externas.

## Recorrido visual de funciones

### 1. Modo Explorador, 3 diseños sin solapamiento y Bandeja de lienzo

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="Modo Explorador de LoopView con selección múltiple y bandeja de lienzo" width="100%">
</p>

- **3 diseños adaptativos sin solapamiento**: Alterna entre **Justificado** (filas adaptativas de igual altura), **Cuadrícula uniforme** (tarjetas centradas sin recorte) y **Mosaico** (columnas tipo cascada), impulsados por lectura rápida de cabeceras (`CGImageSource`) y caché LRU de miniaturas en disco.
- **Selección múltiple real y revisión por lotes**: Clic instantáneo sin retraso, selección por marco arrastrando (Marquee), rango con `Shift`, alternancia con `Cmd` y `Cmd+A` para seleccionar todo; barra flotante de acciones por lotes (`Enviar al lienzo`, `Comparar`, `Aprobar / Pendiente / Rechazar`, `Papelera`) y carpetas favoritas con Deshacer.
- **Bandeja de lienzo plegable y ZIP/CBZ sin descomprimir**: Arrastra miniaturas directamente a la bandeja inferior (o a la pestaña superior **Lienzo**) sin salir del explorador; abre archivos `.zip` y `.cbz` directamente desde memoria junto al histograma RGB y el inspector EXIF.

---

### 2. Lienzo infinito de referencias pensado para Magic Trackpad

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="Lienzo infinito de LoopView con sincronización del Inspector" width="100%">
</p>

- **Motor nativo AppKit para Magic Trackpad**: Desplazamiento fluido con inercia a dos dedos, zoom por pellizco anclado al cursor, **rotación al pasar el cursor** con ajuste magnético `±3°` en `0° / 90° / 180° / 270°` (mantén `Option` para omitir) y doble clic de 180 ms para ajustar y restaurar la vista.
- **Fluidez a 120 fps sin bloqueos**: El doble toque con dos dedos sobre una imagen la retira del tablero (desambiguación inteligente de 220 ms, nunca borra archivos del disco, Deshacer en un clic) con animación de salida; pasa el cursor para acceder a la cápsula `1:1` / `×` o pulsa `Espacio` para **Vista rápida** en resolución completa.
- **Tableros `.looop`, pantalla completa pura (`⌘⇧F`) y sincronización del Inspector**: Organiza en cuadrícula, empaquetado óptimo, normaliza tamaños, activa el **lienzo en pantalla completa pura** (`⌘⇧F` con HUD flotante superior al pasar el cursor), fija **Siempre visible** (`T`), captura colores con el **Cuentagotas** (`E`) y consulta el histograma RGB y EXIF sincronizados al instante.

---

### 3. Guía de Magic Trackpad y 29 atajos personalizables

<p align="center">
  <img src="../assets/screenshot-help.png" alt="Guía de ayuda y gestos de Magic Trackpad de LoopView" width="100%">
</p>

- **Ayuda instantánea con `?`**: Abre la **Guía de ayuda y trackpad** desde la barra de herramientas, la barra de menús o `?` para consultar gestos, flujos de estudio y una tabla dinámica sincronizada con tus atajos actuales.
- **29 acciones configurables**: Personaliza cada atajo de Navegación, Revisión, Lienzo (incluida pantalla completa pura `⌘⇧F`), Vista y Ventana desde Ajustes con el grabador nativo de teclas, detección de conflictos y restablecimiento individual o total.

---

### 4. Sonidos de estudio, animaciones a 120 fps y 10 idiomas en vivo

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="Ajustes de LoopView: efectos de sonido, animaciones e idioma en vivo" width="100%">
</p>

- **Audio de estudio procedimental sin archivos externos**: Sutiles tonos acústicos de 44,1 kHz sintetizados en memoria para aprobaciones, acciones en el lienzo, encaje de 90° y deshacer—con interruptor general, control de volumen y botón de prueba.
- **Control global de animaciones, visor predeterminado y 10 idiomas en vivo**: Controla las animaciones fluidas de 120 fps (respeta *Reducir movimiento* de macOS), cambia entre los **10 idiomas** sin reiniciar, establece LoopView como **visor predeterminado de macOS** en un clic (con restauración a Vista Previa) y actualiza con verificación SHA-256 desde GitHub Releases.

---

## Modo Comparar y capacidades clave

- **Comparación lado a lado y cortina dividida (`K`)**: Inspecciona diferencias con zoom/desplazamiento sincronizado o una cortina vertical arrastrable, intercambio instantáneo I/D, escala de grises (`G`) y tira inferior para asignar imágenes.
- **Edición rápida no destructiva y exportación por lotes**: Recorte visual con proporción bloqueada (`Libre`, `1:1`, `4:3`, `16:9`—nunca sobrescribe el original), copias rotadas/volteadas y exportación masiva (`JPEG`, `PNG`, `HEIC`, `TIFF`) con calidad y redimensionado.
- **Vista previa instantánea Lightbox y visor predeterminado**: Al hacer doble clic en una imagen del Finder se abre una ventana ajustada a su proporción sin barras laterales, y el doble clic en cualquier miniatura del Explorador abre vista previa Lightbox a pantalla completa del visor—con HUD autoocultable, tira inferior, tarjeta flotante EXIF/histograma (`I`), gestos completos de trackpad, revisión y envío al lienzo (`C`), y expansión al espacio completo con `Tab`.
- **Motor desacoplado sin retrasos y escaneo recursivo**: Estado de alta frecuencia separado (HUD/Inspector), suspensión real de vistas ocultas, decodificación de miniaturas acotada a 4 hilos, escaneo recursivo de subcarpetas con alerta de carpetas grandes y filtro **Sin etiqueta**.
- **Múltiples ventanas (`Cmd+N`) y restauración de sesión**: Abre ventanas independientes en paralelo y recupera automáticamente tu última carpeta, modo de trabajo, división y borrador del lienzo.

## Instalación y primer inicio (macOS Gatekeeper)

1. Descarga el último `LoopView-<version>-arm64.dmg` (y `.sha256` opcional) en [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest).
2. Abre el DMG y arrastra **LoopView.app** a **Aplicaciones**.
3. Al distribuirse como software libre con firma ad-hoc gratuita (sin notarización de Apple), macOS Gatekeeper puede mostrar un aviso la primera vez en otro Mac. Ejecuta una sola vez en Terminal:

```bash
xattr -cr /Applications/LoopView.app
```

O ve a **Ajustes del Sistema -> Privacidad y seguridad** y pulsa **Abrir de todos modos**. Consulta [INSTALL.md](../../INSTALL.md) para verificación SHA-256 e instrucciones detalladas.

## Compilar desde el código fuente

**Requisitos**: macOS 14.0+ (Apple Silicon `arm64`) y Xcode 15.4+ (Swift 5.10+).

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# Verificar paridad de los 10 idiomas y cero emojis de interfaz
python3 scripts/check_i18n.py

# Ejecutar los 21 tests unitarios XCTest
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Compilar .app, .dmg, .sha256 e instalar en /Applications/LoopView.app
bash scripts/package_app.sh
```

## Privacidad local por defecto

LoopView se ejecuta 100 % en tu Mac sin analíticas, sin telemetría, sin cuentas y sin SDKs de terceros. La única solicitud de red opcional es comprobar GitHub Releases, desactivable en **Ajustes -> Actualizaciones**. Más información en [SECURITY.md](../../SECURITY.md) y [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).

## Contribuciones y licencia

Se agradecen contribuciones, reportes de errores y mejoras de traducción—consulta [CONTRIBUTING.md](../../CONTRIBUTING.md) y [CHANGELOG.md](../../CHANGELOG.md).

LoopView se distribuye bajo la licencia **GNU General Public License v3.0 (GPLv3)**. Consulta [LICENSE](../../LICENSE).
