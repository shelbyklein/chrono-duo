# Chrono Duo (iOS / iPhone Duo)

A dual-screen way to play **Chrono Trigger (USA)** for the SNES on the iPhone Duo (and any iPhone or iPad):
the game on one screen, a live companion on the other.

The Android app in this repo loads Square Enix's Android port in-process. iOS doesn't allow an app to load
another app's code, so the iOS version takes a different route: it runs **your own SNES ROM** on the
LakeSnes core (`third_party/lakesnes`, the build from EarthboundDS) and reads the game's memory for the
companion screen.

**No game content is included.** Bring your own legally dumped, unmodified Chrono Trigger (USA) ROM
(4 MB `.sfc`/`.smc`, CRC32 `2d206bf7` without header; a 512-byte copier header is fine).

## Companion screen
- **Party**: names, level, HP/MP bars, equipment and EXP to next level; reserve members.
  In battle: ATB gauges, KO state and the enemies (HP hidden unless *Show enemy HP* is on).
- **Items**: the inventory by kind (usable, key, weapons, armor, helms, accessories), names read from the ROM.
- **Journey**: era, location, play time, gold and everyone's stats.
- Location names: `core/ct_locations.inc`, generated from `tools/ds_maps/snes_locations.txt`.

## Play
- Touch: drag on the game for a floating stick (pull further to run), tap for A, two-finger tap for B;
  the deck below has Menu (X), Pause, fast-forward and screen swap.
- Controllers (MFi, DualSense, Xbox, Switch Pro, PlayCase): positional A/B/X/Y, R2 holds fast-forward,
  L2 cycles companion tabs.
- Quick save/load (3 slots), SNES `.srm` save import, adjustable fast-forward, slowdown removal.
- Saves live in the app's Documents/Saves folder (visible in Files). Leaving the app suspends to a
  resume state that's picked up on the next launch.

## Build
```
cd ios
xcodegen generate
xcodebuild -project ChronoDuo.xcodeproj -scheme ChronoDuo -destination "generic/platform=iOS Simulator" \
  -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
```
`tools/sim.sh` (simulator, `-ChronoDuoRom /path/to/rom.sfc`) and `tools/device.sh` (Release to a device).

## Headless runner
`tools/headless/build.sh` builds `ct-headless`, which plays scripted input against the ROM and prints the
companion's readout, writes screenshots and RAM dumps. The SNES fixtures in `tools/saves/snes` load real
game states for checking RAM addresses (see `core/ct_ram.h` for what is verified).
