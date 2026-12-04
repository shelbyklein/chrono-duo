# Chrono Duo (iOS / iPhone Duo)

[![Latest IPA](https://img.shields.io/github/v/release/shelbyklein/chrono-duo?include_prereleases&label=download%20IPA)](https://github.com/shelbyklein/chrono-duo/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A dual-screen way to play **Chrono Trigger (USA)** for the SNES on the **iPhone Duo** (and any iPhone or iPad): true widescreen gameplay with hardware Metal CRT filters on one screen, and a live 6-tab Chrono Trigger companion rendered in the game's own pixel font on the other.

Forked from [kalenjohnson/chrono-duo](https://github.com/kalenjohnson/chrono-duo) and adapted for iOS. Upstream ChronoDuo loads Square Enix's Android port in-process, which iOS forbids—so the iOS edition runs **your own SNES ROM** on the [LakeSnes](third_party/lakesnes) core and reads Chrono Trigger's live WRAM and ROM tables directly to drive the companion screen, widescreen tile streaming, touch-to-walk navigation, and battle HUD removal.

> **No game ROMs or Square Enix assets are included.** Bring your own legally dumped, unmodified **Chrono Trigger (USA)** SNES ROM (4 MB `.sfc` / `.smc`, CRC32 `2d206bf7` headerless; a 512-byte copier header is also accepted).

<p align="center">
  <img src="docs/screenshots/ios/duo-overworld-crt.jpg" width="380" alt="Chrono Duo on iPhone Duo with widescreen CRT overworld, native 6-tab companion, and containerless touch controls">
</p>

## Highlights

### True SNES Widescreen (Overworld, Interiors & Battles)
- Streams real decompressed Chrono Trigger map tiles directly from live WRAM into the extra left and right columns of LakeSnes's PPU—automatically filling the unfolded Duo top screen (`322×224`) and wider landscape displays (up to `448×224`) with zero scroll tearing or shimmer.
- **Seamless widescreen in battles:** Snapshots the active field map before combat begins (Chrono Trigger reuses map WRAM during fights) so battles remain full widescreen across cliffs, dungeons, and banners.
- **Location-keyed narrow-room extensions (`WideArt/`):** Automatically composites pixel-art side strips into narrow single-screen rooms (such as *Telepod Exhibit*) before the CRT shader, synced to live SNES brightness and fades.
- **Closed Portrait 4:3 option:** Defaults to full-width authentic CRT `4:3` on the closed cover screen so the game dominates vertically with a sleek, compact companion below—automatically switching back to full widescreen when unfolded or rotated to landscape.

### Unobstructed Battles
- Automatically hides the redundant on-screen `[ Enemy List | Party HP/MP/ATB ]` box whenever the companion screen is visible, revealing the full battlefield underneath.
- Keeps the compact **`[ Att. / Tech / Item ]`** command window (`56 px` wide), **Tech / Item** submenus, and bottom target/victory banners visible over full widescreen.
- Automatically restores the full on-screen battle HUD in **closed landscape** mode (where the companion is hidden), and can be toggled live via **Hide Battle HUD** in Settings (`…`) or `BTL HUD` in Companion **CONFIG**.

<p align="center">
  <img src="docs/screenshots/ios/battle-widescreen.png" width="360" alt="Unobstructed widescreen battle in Truce Canyon with the redundant battle HUD hidden">
  <img src="docs/screenshots/ios/battle-menu.png" width="360" alt="Compact floating Att./Tech/Item menu over widescreen Truce Canyon battle">
</p>

### 6-Tab Native Chrono Trigger Companion
Rendered on an integer pixel grid using the game's own 8×8 menu font, silver-framed dark stone windows, and item/magic icons read live from your ROM:
- **Party:** Active party HP/MP, equipment with ROM icons, full stats, EXP/NEXT, TP to next tech, and reserve members. In battle, automatically switches to live **ATB turn gauges**, KO status, and enemy roster with **real ROM enemy names** (enemy HP hidden unless **Enemy HP** is enabled).
- **Items:** Full inventory sorted across 6 tabs (`Item`, `Key`, `Wpn`, `Armr`, `Helm`, `Acc`) in the game's `Tonic :14` format.
- **Tech (`1-TEC`, `2-TEC`, `3-TEC`):** Learned Single, Double, and Triple Techs with magic star glyphs, MP costs, and TP to next tech.
- **Order:** Active lineup (`1 LEAD`, `2`, `3`) and reserve roster with a one-tap shortcut to the in-game menu.
- **Config:** Live toggles for Controls (`Hybrid` / `Touch` / `Pad`), Fast-Forward speed (`2X` / `3X` / `4X` / `6X`), Widescreen, Closed Portrait `4:3`, Battle HUD, CRT preset, Auto-Run, Enemy HP, and Screen Swap.
- **Save:** One-tap **Quick Save / Load** slots 1–3 plus your live Journey summary (era, location, play time, gold, items, companions).

### Hardware Metal CRT Shaders
Zero-overhead Metal fragment shader with 4 live presets (`Off`, `PVM`, `Trinitron`, `Curved TV`) plus individual toggles in **Settings (`…`)** for:
- **Scanlines** (luminance-modulated Gaussian beam scanlines)
- **Phosphor Mask** (physical-pixel-aligned aperture grille / slot mask with zero moiré on Retina OLED)
- **Glow / Bloom** (soft phosphor halation)
- **Curvature** (subtle barrel curvature with anti-aliased glass corners)

### Real-Time Fast-Forward Music
Fast-forwarding (`2×`, `3×`, `4×`, or `6×`) inversely scales the independent SNES sound chip clock (`1 / speed`) while automatically locking `$2140–$217F` port handshakes to stock `1.0×` timing. Chrono Trigger's soundtrack keeps playing smoothly at **authentic `1.0×` tempo and pitch** with zero stuttering, zero chipmunk pitch, and zero broken song uploads.

### Touch & Controller Controls
- **Direct game-screen touch:** Tap anywhere on the field or world map to walk there (with a world-tracked golden target ring), tap near Crono to Talk/Check (`A`), touch & drag to follow your finger, swipe in menus/battles to step cursors, and two-finger tap for Cancel (`B`) / Menu (`X`).
- **Ergonomic bottom deck:** Top utility bar (`Menu`, `Run`, `Pause`, `FF`, `⇅` Swap, `…`), containerless floating-origin analog thumbstick centered in the open left space, and full-height `Back` / `Talk / OK` pads on the right.
- **Smart Permanent Run (`Run` / Auto-Run):** Automatically holds Dash while moving on the field/overworld and releases cleanly in menus, dialogue, and battles so `Back` stays reliable.
- **Game Controllers:** Full support for MFi, DualSense, Xbox, Switch Pro, and PlayCase controllers (`R2` holds fast-forward, `L2` cycles companion tabs, right stick scrolls companion lists).
- **Saves:** Automatic suspend/resume on app switch, 3 quick-save slots, and standard SNES `.srm` battery save import/export via the iOS Files app (`Documents/Saves`).

## Install (IPA Sideloading)

1. Download **`ChronoDuo-v1.0.ipa`** from the [Releases page](https://github.com/shelbyklein/chrono-duo/releases).
2. Sideload the unsigned IPA onto your iPhone or iPad using **AltStore**, **SideStore**, **Sideloadly**, **LiveContainer**, or **TrollStore**.
3. Launch **Chrono Duo** and select your legally dumped **Chrono Trigger (USA)** SNES ROM (`.sfc` or `.smc`) from the iOS Files picker.

## Build from Source

Requires macOS, Xcode 16+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
# Build an unsigned arm64 Release IPA (outputs ios/build/ChronoDuo-v1.0.ipa)
ios/tools/build-ipa.sh

# Build and run in the iOS Simulator (optionally auto-loading a local ROM)
ios/tools/sim.sh /path/to/chrono-trigger.sfc

# Build Release, install, and launch on a connected iOS device
DUO_DEVICE_ID=<udid> ios/tools/device.sh
```

See [ios/README.md](ios/README.md) for architecture notes, RAM map references, and the headless C++ test runner (`tools/headless/build.sh`).

*(The upstream Android host for dual-screen Android handhelds remains untouched in `app/` on `main`.)*

## License & Credits

- Released under the [MIT License](LICENSE). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party code notices (including [LakeSnes](third_party/lakesnes) and [stb](third_party/stb)).
- Forked from [kalenjohnson/chrono-duo](https://github.com/kalenjohnson/chrono-duo).
- **Chrono Trigger** is the property of Square Enix. No ROMs, game code, fonts, or copyrighted assets are distributed with this project—everything is read at runtime on your device from your own ROM.
