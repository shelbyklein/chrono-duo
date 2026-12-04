# Chrono Duo — iOS Architecture & Developer Notes

iOS / iPhone Duo edition of Chrono Duo: runs **your own Chrono Trigger (USA) SNES ROM** on the [LakeSnes](../third_party/lakesnes) core with live WRAM/ROM inspection, true SNES widescreen, Metal CRT shaders, inverse-clock real-time fast-forward audio, unobstructed battles, and a native 6-tab companion screen.

**No game content is bundled.** Bring your own legally dumped, unmodified Chrono Trigger (USA) ROM (4 MB `.sfc`/`.smc`, CRC32 `2d206bf7` headerless; a 512-byte copier header is fine).

## Key Components
- **`core/ct_engine.{h,cpp}` & `core/ct_ram.h`** — C++ wrapper around LakeSnes:
  - Live WRAM/ROM state reader: party, stats, equipment, items (`0x0C0B5E`), 1/2/3-Techs (`0x0C15CF`, MP `0x0C253C`), ROM 8×8 menu font (`0x3F8C60`), battle ATB (`$7E:AFAB`), and live enemy IDs (`$7E:AF02`) + ROM enemy names (`0x0C6500`).
  - Scanline-1 VRAM-locked widescreen tile provider (`frameStartHook` / `wideTileHook`) covering overworld (`96×64` metatiles), interior maps (`64×64` metatiles), and battles (`FieldMapCache` preserving map WRAM overwritten during combat).
  - Battle HUD override hook (`battleBandHook`) hiding the redundant `[ Enemy List | Party HP/MP/ATB ]` V-IRQ window while preserving the 56 px `[ Att. / Tech / Item ]` box, Tech/Item submenus, and bottom banners inside widescreen.
  - Location-keyed narrow-room side-art compositor (`Resources/WideArt/loc_<HEX>.png`) synced to live SNES PPU brightness.
  - Inverse APU clock scaling (`setApuClockScale`) with `$2140–$217F` handshake lock (`apuSyncCycles = 4096`) and continuous 4096-sample linearly interpolated DSP ring (`dsp.c`) so music stays at `1.0×` tempo & pitch during `2×–6×` fast-forward.
- **`ios/ChronoDuo/Render/ScreenMetalView.swift`** — Metal renderer with `Off`, `PVM`, `Trinitron`, and `Curved TV` CRT presets plus individual live toggles for Scanlines, Phosphor Mask, Glow/Bloom, and Curvature.
- **`ios/ChronoDuo/Views/CompanionView.swift`** — 6-tab Chrono-styled pixel canvas (`Party`, `Items`, `Tech`, `Order`, `Config`, `Save`) rendered directly with the ROM's 8×8 font and icons.
- **`ios/ChronoDuo/Views/RootView.swift`** — Adaptive layouts for Unfolded Duo Portrait (clamshell), Unfolded Duo Landscape (book), Closed Portrait (dominant 4:3 option + compact companion), and Closed Landscape (widescreen + automatic on-screen battle HUD).
- **`ios/ChronoDuo/Input/`** — Direct touch-to-walk (`GameTouchSurface.swift`), containerless floating analog stick + full-height action pads (`TouchControlDeck.swift`), smart Auto-Run, haptics, and MFi/console gamepad support (`GamepadManager.swift`).

## Build Commands

```bash
# 1. Unsigned arm64 Release IPA for sideloading (AltStore / SideStore / Sideloadly / TrollStore)
ios/tools/build-ipa.sh

# 2. iOS Simulator build (optional ROM path auto-launches into the game)
ios/tools/sim.sh /path/to/ct.smc

# 3. Release install & launch on a connected physical device
DUO_DEVICE_ID=<udid> ios/tools/device.sh

# 4. Headless C++ runner for RAM, widescreen, and audio verification
tools/headless/build.sh
```

Saves live in `Documents/Saves` (accessible via the iOS Files app). Leaving the app suspends cleanly to an auto-resume snapshot; battery saves (`.srm`) are flushed automatically and can be imported/exported at any time.
