<p align="center">
  <img src="../assets/hero-banner.png" alt="LoopView" width="100%">
</p>

<h1 align="center">LoopView</h1>

<p align="center">
  <strong>Navegador de imagens nativo para macOS Apple Silicon, tela infinita de referências para Trackpad e estúdio de revisão</strong>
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
  <a href="README.de.md">Deutsch</a> ·
  <strong>Português</strong> ·
  <a href="README.ru.md">Русский</a>
</p>

---

**LoopView** é um aplicativo nativo para macOS (Apple Silicon) escrito em Swift, AppKit e SwiftUI para ilustradores, artistas conceituais, fotógrafos e designers. Ele combina um navegador de imagens veloz com ferramentas de curadoria, um quadro infinito de referências (`.looop`) otimizado para o Apple Magic Trackpad e um modo de comparação com precisão de pixel—100% local, sem telemetria e sem dependências externas.

## Tour visual de recursos

### 1. Modo Navegador, 3 layouts sem sobreposição e Dock da tela

<p align="center">
  <img src="../assets/screenshot-browser.png" alt="Modo Navegador do LoopView com seleção múltipla e dock da tela" width="100%">
</p>

- **3 layouts adaptativos sem sobreposição**: Alterne entre **Justificado** (linhas adaptativas de mesma altura), **Grade uniforme** (cartões centralizados sem corte) e **Mosaico** (colunas em cascata), com leitura instantânea de cabeçalhos (`CGImageSource`) e cache LRU de miniaturas em disco.
- **Seleção múltipla completa e revisão em lote**: Clique sem atraso, seleção por caixa (Marquee), intervalo com `Shift`, alternância com `Cmd` e `Cmd+A` para selecionar tudo; barra flutuante de ações em lote (`Enviar para a tela`, `Comparar`, `Aprovar / Talvez / Rejeitar`, `Lixo`) e pastas favoritas com Desfazer.
- **Dock retrátil da tela e ZIP/CBZ sem extrair**: Arraste miniaturas direto para o Dock inferior (ou para a aba superior **Tela**) sem sair da navegação; abra arquivos `.zip` e `.cbz` diretamente da memória junto ao histograma RGB e inspetor EXIF.

---

### 2. Tela infinita de referências feita para Magic Trackpad

<p align="center">
  <img src="../assets/screenshot-canvas.png" alt="Tela infinita do LoopView com sincronização do Inspetor" width="100%">
</p>

- **Projetado para o Apple Magic Trackpad**: Viewport nativo AppKit com pan inercial suave de dois dedos, zoom por pinça ancorado no cursor, **rotação ao passar o cursor** com encaixe magnético de `±3°` em `0° / 90° / 180° / 270°` (segure `Option` para ignorar) e clique duplo de 180 ms para ajustar e restaurar a vista.
- **Movimento fluido a 120 fps sem bloqueios**: Toque duplo com dois dedos em qualquer imagem remove-a do quadro (desambiguação inteligente de 220 ms, nunca apaga arquivos do disco, Desfazer em um clique) com animação de saída; passe o cursor para usar a pílula `1:1` / `×`, ou pressione `Espaço` para **Espiada rápida** em resolução total.
- **Quadros `.looop`, Tela cheia pura (`⌘⇧F`) e Inspetor sincronizado**: Grade automática, organização otimizada, normalização de tamanho, **Tela cheia pura sem bordas** (`⌘⇧F` com HUD superior ao passar o cursor), **Sempre no topo** (`T`), **Conta-gotas** HEX/RGB (`E`) e atualização imediata do histograma e EXIF ao selecionar qualquer item na tela.

---

### 3. Guia do Magic Trackpad e 29 atalhos personalizáveis

<p align="center">
  <img src="../assets/screenshot-help.png" alt="Guia de ajuda e gestos do Magic Trackpad no LoopView" width="100%">
</p>

- **Sempre a uma tecla (`?`)**: Abra o **Guia de ajuda e Trackpad** pela barra de ferramentas, menus ou tecla `?` para consultar gestos, fluxos de estúdio e uma cola dinâmica refletindo seus atalhos atuais.
- **29 ações reconfiguráveis**: Personalize cada atalho (incluindo Tela cheia pura `⌘⇧F`) nos Ajustes com o gravador nativo de teclas, detecção de conflitos em tempo real e restauração individual ou geral.

---

### 4. Efeitos sonoros de estúdio, animações 120 fps e 10 idiomas ao vivo

<p align="center">
  <img src="../assets/screenshot-settings.png" alt="Ajustes do LoopView: efeitos sonoros, animações e troca de idioma" width="100%">
</p>

- **Áudio de estúdio procedural sem arquivos externos**: Sinais acústicos sutis de 44,1 kHz sintetizados em memória para aprovações, ações na tela, encaixe de 90° e desfazer—com botão liga/desliga, volume e prévia instantânea.
- **Animações fluidas, visualizador padrão e 10 idiomas ao vivo**: Controle animações de 120 fps (respeita *Reduzir Movimento* do macOS), alterne entre **10 idiomas** sem reiniciar, defina o LoopView como **visualizador padrão do macOS** em um clique (com restauração da Pré-Visualização) e atualize via GitHub Releases com verificação SHA-256.

---

## Modo Comparar e recursos principais

- **Lado a lado e cortina dividida (`K`)**: Compare duas imagens com zoom/pan sincronizado ou cortina vertical arrastável, troca E/D, tons de cinza (`G`) e faixa inferior para atribuir imagens.
- **Edição rápida não destrutiva e exportação em lote**: Recorte visual com proporção travada (`Livre`, `1:1`, `4:3`, `16:9`—nunca sobrescreve o original), cópias giradas/espelhadas e exportação em lote (`JPEG`, `PNG`, `HEIC`, `TIFF`) com qualidade e redimensionamento.
- **Pré-visualização Lightbox instantânea e visualizador padrão**: Clicar duas vezes no Finder abre uma janela limpa ajustada à proporção sem barras laterais, e clicar duas vezes em qualquer miniatura do Navegador entra em Lightbox de tela inteira na janela—com HUD auto-ocultável, mini-faixa, cartão flutuante EXIF/histograma (`I`), gestos completos do Trackpad, revisão/envio à tela (`C`) e expansão imediata para o espaço completo (`Tab`).
- **Motor desacoplado sem atrasos e varredura recursiva**: Estado de HUD/Inspetor separado, suspensão real de viewports ocultos, pool de 4 decodificações simultâneas, leitura recursiva de subpastas com proteção para pastas grandes e filtro **Sem etiqueta**.
- **Múltiplas janelas (`Cmd+N`) e restauração de sessão**: Abra janelas independentes lado a lado e restaure automaticamente a última pasta, modo, proporção dividida e rascunho da tela.

## Instalação e primeira execução (macOS Gatekeeper)

1. Baixe o `LoopView-<version>-arm64.dmg` mais recente (e `.sha256` opcional) em [GitHub Releases](https://github.com/cafeteaorme/LoopView/releases/latest).
2. Abra o DMG e arraste **LoopView.app** para **Aplicativos (Applications)**.
3. Como o LoopView é open-source e distribuído com assinatura ad-hoc gratuita (sem notarização Apple), o Gatekeeper do macOS pode exibir um aviso na primeira abertura em outro Mac. Execute uma vez no Terminal:

```bash
xattr -cr /Applications/LoopView.app
```

Ou acesse **Ajustes do Sistema -> Privacidade e Segurança** e clique em **Abrir Mesmo Assim**. Veja [INSTALL.md](../../INSTALL.md) para verificação SHA-256 e instruções completas.

## Compilar a partir do código-fonte

**Requisitos**: macOS 14.0+ (Apple Silicon `arm64`) e Xcode 15.4+ (Swift 5.10+).

```bash
git clone https://github.com/cafeteaorme/LoopView.git
cd LoopView

# Verificar paridade dos 10 idiomas e zero emojis de UI
python3 scripts/check_i18n.py

# Executar todos os 21 testes XCTest
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Gerar .app, .dmg, .sha256 e instalar em /Applications/LoopView.app
bash scripts/package_app.sh
```

## Privacidade local em primeiro lugar

O LoopView roda 100% localmente no seu Mac, sem contas, sem analytics, sem telemetria e sem SDKs de terceiros. A única requisição de rede opcional verifica atualizações públicas no GitHub Releases (desativável em **Ajustes -> Atualizações**). Saiba mais em [SECURITY.md](../../SECURITY.md) e [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md).

## Contribuição e licença

Contribuições, relatos de bugs e melhorias de tradução são bem-vindos—leia [CONTRIBUTING.md](../../CONTRIBUTING.md) e [CHANGELOG.md](../../CHANGELOG.md).

O LoopView é licenciado sob a **GNU General Public License v3.0 (GPLv3)**. Veja [LICENSE](../../LICENSE).
