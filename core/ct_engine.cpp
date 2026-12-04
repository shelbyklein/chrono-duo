#include "ct_engine.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sys/stat.h>

#include "ct_ram.h"

extern "C" {
#include "ppu.h"
#include "snes.h"
}

namespace ctd {

#include "ct_locations.inc"

namespace {

constexpr uint32_t kCtCrc = 0x2d206bf7u;      // Chrono Trigger (USA), headerless
constexpr size_t kCtSize = 0x400000;          // 4 MB
constexpr size_t kSramSize = 0x2000;

uint32_t crc32(const uint8_t* d, size_t n) {
  static uint32_t table[256];
  if (!table[1])
    for (uint32_t i = 0; i < 256; i++) {
      uint32_t c = i;
      for (int k = 0; k < 8; k++) c = c & 1 ? 0xedb88320u ^ (c >> 1) : c >> 1;
      table[i] = c;
    }
  uint32_t c = 0xffffffffu;
  for (size_t i = 0; i < n; i++) c = table[(c ^ d[i]) & 0xff] ^ (c >> 8);
  return c ^ 0xffffffffu;
}

std::vector<uint8_t> readFile(const std::string& path) {
  std::ifstream f(path, std::ios::binary);
  if (!f) return {};
  return std::vector<uint8_t>((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
}

// Write to a temp file and rename over the target, so an interrupted write never
// leaves a half-written save behind.
bool writeFileAtomic(const std::string& path, const uint8_t* data, size_t n) {
  std::string tmp = path + ".tmp";
  {
    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
    if (!f) return false;
    f.write(reinterpret_cast<const char*>(data), (std::streamsize)n);
    if (!f) return false;
  }
  return std::rename(tmp.c_str(), path.c_str()) == 0;
}

bool fileExists(const std::string& p) {
  struct stat st;
  return stat(p.c_str(), &st) == 0;
}

// 16-bit add-with-carry over the slot's words from the last down to the first,
// final carry dropped (verified against 53 fixture slots upstream).
uint16_t slotChecksum(const uint8_t* slot) {
  uint32_t acc = 0, carry = 0;
  for (int i = 0xA00 - 2; i >= 0; i -= 2) {
    uint32_t w = slot[i] | (slot[i + 1] << 8);
    uint32_t t = acc + w + carry;
    acc = t & 0xffff;
    carry = t > 0xffff;
  }
  return (uint16_t)acc;
}

}  // namespace

Engine::Engine() : top_(256 * 224, 0) {}

Engine::~Engine() {
  if (snes_) {
    flush();
    snes_free(snes_);
  }
}

RomCheck Engine::checkRom(const uint8_t* data, size_t size) {
  if (size == kCtSize + 512) { data += 512; size -= 512; }
  if (size != kCtSize) return RomCheck::WrongSize;
  return crc32(data, size) == kCtCrc ? RomCheck::Ok : RomCheck::WrongGame;
}

bool Engine::loadRom(const uint8_t* data, size_t size, const std::string& saveDir) {
  if (checkRom(data, size) != RomCheck::Ok) return false;
  if (size == kCtSize + 512) { data += 512; size -= 512; }
  rom_.assign(data, data + size);
  if (snes_) snes_free(snes_);
  snes_ = snes_init();
  if (!snes_loadRom(snes_, rom_.data(), (int)rom_.size())) {
    snes_free(snes_);
    snes_ = nullptr;
    return false;
  }
  snes_setPixelFormat(snes_, pixelFormatXRGB);
  snes_->ppu->wideExtra = wideExtra_;
  snes_->ppu->frameStartHook = &Engine::frameStartCallback;
  snes_->ppu->frameStartUser = this;
  snes_->ppu->wideTileHook = &Engine::wideTileCallback;
  snes_->ppu->wideTileUser = this;
  snes_->ppu->battleBandHook = &Engine::battleBandCallback;
  snes_->ppu->battleBandUser = this;
  snes_->ppu->noStdOutput = true;
  wideFrame_ = WideFrame();
  fieldCache_ = FieldMapCache();
  snes_->overclock = false;   // never on: CT's sound driver uploads break and the music goes silent
  saveDir_ = saveDir;
  srmPath_ = saveDir + "/chrono.srm";
  // States from builds that ran the CPU overclocked carry a sound chip that never got its
  // driver (silent music); they are dropped once. Battery saves are unaffected.
  if (!fileExists(saveDir + "/states-v2")) {
    std::remove(statePath(-1).c_str());
    for (int i = 0; i < 3; i++) std::remove(statePath(i).c_str());
    const uint8_t mark = '2';
    writeFileAtomic(saveDir + "/states-v2", &mark, 1);
  }
  lastSram_ = readFile(srmPath_);
  if (!lastSram_.empty() && !snes_loadBattery(snes_, lastSram_.data(), (int)lastSram_.size())) {
    writeFileAtomic(srmPath_ + ".unused", lastSram_.data(), lastSram_.size());
    lastSram_.clear();
  }
  frame_ = 0;
  snap_ = Snapshot();
  return true;
}

void Engine::setButton(int button, bool pressed) {
  if (!snes_ || button < 0 || button >= kButtonCount) return;
  held_[button] = pressed;
  snes_setButtonState(snes_, 1, button, pressed);
}

void Engine::releaseAll() {
  for (int i = 0; i < kButtonCount; i++)
    if (held_[i]) setButton(i, false);
}

void Engine::setWidescreen(int extra) {
  wideExtra_ = std::clamp(extra, 0, (int)PPU_WIDE_MAX);
  topW_ = 256 + 2 * wideExtra_;
  top_.assign((size_t)topW_ * 224, 0);
  if (snes_) snes_->ppu->wideExtra = wideExtra_;
}

void Engine::setLocationSideArt(int locationId, int stripW,
                                const uint32_t* leftRgb, const uint32_t* rightRgb) {
  if (locationId < 0 || stripW <= 0 || !leftRgb || !rightRgb) return;
  SideArt art;
  art.stripW = stripW;
  const size_t n = (size_t)stripW * 224u;
  art.left.assign(leftRgb, leftRgb + n);
  art.right.assign(rightRgb, rightRgb + n);
  sideArt_[locationId] = std::move(art);
}

static inline int floorDiv8(int v) {
  return v >= 0 ? (v >> 3) : -(((-v) + 7) >> 3);
}

static inline uint16_t vramTileAt(const Ppu* ppu, int layer, int screenX, int screenY) {
  const BgLayer& bl = ppu->bgLayer[layer];
  const int x = (screenX + bl.hScroll) & 0x3ff;
  const int y = (screenY + bl.vScroll) & 0x3ff;
  uint16_t adr = bl.tilemapAdr + (((y >> 3) & 0x1f) << 5 | ((x >> 3) & 0x1f));
  if ((x & 0x100) && bl.tilemapWider) adr += 0x400;
  if ((y & 0x100) && bl.tilemapHigher) adr += bl.tilemapWider ? 0x800 : 0x400;
  return ppu->vram[adr & 0x7fff];
}

static inline uint16_t interiorMapTileBuf(const uint8_t* map3000, const uint8_t* metaB000,
                                          int layer, int maskX, int maskY, int tx, int ty) {
  const int mx = (tx >> 1) & maskX;
  const int my = (ty >> 1) & maskY;
  const uint32_t idx = ((uint32_t)my << 8) | (uint32_t)mx;
  int mid = 0;
  uint32_t metaBase = 0u;
  if (layer == 0) {
    mid = map3000[idx] | ((map3000[0x00C0 + idx] & 1) << 8);
  } else if (layer == 1) {
    mid = map3000[0x0040 + idx] | (((map3000[0x00C0 + idx] >> 1) & 1) << 8);
  } else {
    mid = map3000[0x0080 + idx];
    metaBase = 0x1000u;
  }
  const uint32_t off = metaBase + (uint32_t)mid * 8u + (uint32_t)((ty & 1) * 4) + (uint32_t)((tx & 1) * 2);
  return metaB000[off] | (metaB000[off + 1] << 8);
}

static int scoreInteriorOrigin(const Ppu* ppu, const uint8_t* map3000, const uint8_t* metaB000, int layer,
                               int maskX, int maskY, int baseTx, int baseTy) {
  const BgLayer& bl = ppu->bgLayer[layer];
  const int fineX = bl.hScroll & 7;
  const int fineY = bl.vScroll & 7;
  const int maxTx = (maskX + 1) * 2;
  const int maxTy = (maskY + 1) * 2;
  int mism = 0;
  for (int sy = 24; sy <= 184; sy += 32) {
    const int ty = baseTy + ((sy + fineY) >> 3);
    for (int sx = 16; sx <= 240; sx += 32) {
      const int tx = baseTx + ((sx + fineX) >> 3);
      if (tx < 0 || tx >= maxTx || ty < 0 || ty >= maxTy) {
        mism++;
        continue;
      }
      if (interiorMapTileBuf(map3000, metaB000, layer, maskX, maskY, tx, ty) != vramTileAt(ppu, layer, sx, sy)) {
        mism++;
      }
    }
  }
  return mism;
}

static bool interiorColHasTiles(const uint8_t* r, int maskY, int mx) {
  for (int my = 0; my <= maskY; my++) {
    const uint32_t idx = ((uint32_t)my << 8) | (uint32_t)mx;
    for (int l = 0; l < 2; l++) {
      const int mid = (l == 0)
          ? (r[0x3000 + idx] | ((r[0x30C0 + idx] & 1) << 8))
          : (r[0x3040 + idx] | (((r[0x30C0 + idx] >> 1) & 1) << 8));
      if (mid == 0) continue;
      for (int k = 0; k < 8; k += 2) {
        const uint16_t tw = r[0xB000 + (uint32_t)mid * 8u + (uint32_t)k] |
                            (r[0xB000 + (uint32_t)mid * 8u + (uint32_t)k + 1] << 8);
        if ((tw & 0x3ff) != 0) return true;
      }
    }
  }
  return false;
}

static int findInteriorRightEdgeMx(const uint8_t* r, int maskX, int maskY) {
  if (!interiorColHasTiles(r, maskY, 0)) return maskX;
  if (interiorColHasTiles(r, maskY, maskX)) return maskX;
  for (int mx = maskX - 1; mx >= 15; mx--) {
    if (interiorColHasTiles(r, maskY, mx)) return mx;
  }
  return maskX;
}

void Engine::frameStartCallback(void* user) {
  static_cast<Engine*>(user)->onFrameStart();
}

void Engine::onFrameStart() {
  if (!snes_ || !snes_->ppu) {
    wideFrame_.active = false;
    wideFrame_.prevLocation = -1;
    return;
  }
  const Ppu* ppu = snes_->ppu;
  const uint8_t* r = snes_->ram;
  const bool inGame = r[ram::kParty] < 7;
  const BgLayer& bg0 = ppu->bgLayer[0];
  // Menus, title, load screen, and fixed overlays use a 32-wide tilemap (e.g. 0x5800).
  if (!inGame || ppu->mode != 1 || !bg0.tilemapWider || bg0.tilemapAdr != 0x6000) {
    wideFrame_.active = false;
    wideFrame_.prevLocation = -1;
    return;
  }

  const int loc = (r[ram::kLocation] | (r[ram::kLocation + 1] << 8)) & 0x1ff;
  const bool sameLoc = wideFrame_.active && (loc == wideFrame_.prevLocation);
  const bool isOverworld = loc >= 0x1F0 && loc <= 0x1F7;
  WideFrame next{};
  next.active = true;
  next.prevLocation = loc;

  if (isOverworld) {
    const int rawX = r[ram::kWorldCamX] | (r[ram::kWorldCamX + 1] << 8);
    const int rawY = r[ram::kWorldCamY] | (r[ram::kWorldCamY + 1] << 8);
    for (int l = 0; l < 2; l++) {
      const int hs = ppu->bgLayer[l].hScroll;
      const int vs = ppu->bgLayer[l].vScroll;
      // 1536 = 3 * 512 and 1024 = 4 * 256, so hScroll mod 512 / vScroll mod 256
      // stay congruent with rawX/rawY even across the 1535->0 world wrap.
      const int dx = ((hs - rawX + 256) & 511) - 256;
      const int dy = ((vs - rawY + 128) & 255) - 128;
      int wx = (rawX + dx) % 1536;
      if (wx < 0) wx += 1536;
      int wy = (rawY + dy) % 1024;
      if (wy < 0) wy += 1024;
      next.layer[l].mode = WideLayer::Overworld;
      next.layer[l].worldX = wx;
      next.layer[l].worldY = wy;
      next.layer[l].latchedH = hs;
      next.layer[l].latchedV = vs;
    }
    // BG3 weather/clouds tile natively across wide margins.
    next.layer[2].mode = WideLayer::NativeWrap;
    wideFrame_ = next;
    return;
  }

  // Interior / Field map (including in-field battles).
  // Chrono Trigger reuses WRAM $1D00..$1DFF, $3000..$6FFF, and $B000..$CFFF during battles,
  // so during battles we read from the field map snapshot captured right before combat started.
  const bool inBattle = (r[ram::kBattleFlag] & 1) != 0;
  const bool useCache = inBattle && fieldCache_.location == loc &&
                        fieldCache_.map3000.size() == 0x4000u &&
                        fieldCache_.metaB000.size() == 0x2000u;
  const uint8_t* map3000 = useCache ? fieldCache_.map3000.data() : (r + 0x3000);
  const uint8_t* metaB000 = useCache ? fieldCache_.metaB000.data() : (r + 0xB000);
  next.useCache = useCache;

  // Latch each layer's exact world-tile origin against already-uploaded VRAM at scanline 1
  // so mid-frame CPU writes to DP $1D0A/$1D0E/$1D9D/$1D9E can never cause 8px tears or twitches.
  int bg0BestMism = 999;
  for (int l = 0; l < 3; l++) {
    const BgLayer& bl = ppu->bgLayer[l];
    if (!bl.tilemapWider) continue;
    if (l == 2 && (bl.tilemapAdr != 0x7000 || bl.tileAdr != 0x5000)) continue;
    if (!ppu->layer[l].mainScreenEnabled && !ppu->layer[l].subScreenEnabled) continue;

    const int maskX = useCache ? fieldCache_.maskX[l] : r[0x1D1E + l * 2];
    const int maskY = useCache ? fieldCache_.maskY[l] : r[0x1D1F + l * 2];
    if (maskX == 0 || maskY == 0) continue;

    // A 256x256 repeating BG3 overlay (mist/water) fits completely in VRAM and wraps natively.
    if (l == 2 && maskX <= 0x0F && maskY <= 0x0F) {
      next.layer[l].mode = WideLayer::NativeWrap;
      continue;
    }

    const bool lockedToBg0 =
        (l > 0) && (next.layer[0].mode == WideLayer::Interior) &&
        (bl.hScroll == bg0.hScroll && bl.vScroll == bg0.vScroll) &&
        (maskX == next.layer[0].maskX && maskY == next.layer[0].maskY);
    const bool independentBg2 =
        (l == 1) && (bl.hScroll != bg0.hScroll || bl.vScroll != bg0.vScroll);

    int hintTx = independentBg2 ? r[0x1D12] : r[0x1D0A];
    int hintTy = independentBg2 ? r[0x1D16] : r[0x1D0E];
    if (lockedToBg0) {
      hintTx = floorDiv8(next.layer[0].worldX);
      hintTy = floorDiv8(next.layer[0].worldY);
    }

    // Continuous prediction from previous frame's locked world origin + PPU scroll delta.
    bool hasPred = false;
    int predTx = hintTx, predTy = hintTy;
    const WideLayer& prev = wideFrame_.layer[l];
    if (sameLoc && prev.mode == WideLayer::Interior &&
        prev.maskX == maskX && prev.maskY == maskY) {
      const int dh = ((bl.hScroll - prev.latchedH + 512) & 1023) - 512;
      const int dv = ((bl.vScroll - prev.latchedV + 512) & 1023) - 512;
      const int maxDelta = useCache ? 256 : 32;
      if (dh >= -maxDelta && dh <= maxDelta && dv >= -maxDelta && dv <= maxDelta) {
        predTx = floorDiv8(prev.worldX + dh);
        predTy = floorDiv8(prev.worldY + dv);
        hasPred = true;
      }
    }
    if (useCache && !lockedToBg0 && hasPred) {
      // During battles $1D0A/$1D0E are overwritten with battle data; trust scroll prediction.
      hintTx = predTx;
      hintTy = predTy;
    }

    int bestTx = hintTx, bestTy = hintTy, bestMism = 999;

    // Fast path 1: locked BG2/BG3 inherits BG0's exact already-verified origin when VRAM agrees.
    if (lockedToBg0) {
      int m = scoreInteriorOrigin(ppu, map3000, metaB000, l, maskX, maskY, hintTx, hintTy);
      if (m <= 2) {
        bestTx = hintTx;
        bestTy = hintTy;
        bestMism = m;
      }
    }

    // Fast path 2: continuous scroll prediction matches VRAM with <= 2 mismatches.
    if (bestMism > 2 && hasPred &&
        std::abs(predTx - hintTx) <= 3 && std::abs(predTy - hintTy) <= 3) {
      int m = scoreInteriorOrigin(ppu, map3000, metaB000, l, maskX, maskY, predTx, predTy);
      if (m <= 2) {
        bestTx = predTx;
        bestTy = predTy;
        bestMism = m;
      }
    }

    // Search path: room entry, camera snap, teleport, or first frame after loadState.
    if (bestMism > 2) {
      int bestDist = 9999;
      const int refTx = hasPred ? predTx : hintTx;
      const int refTy = hasPred ? predTy : hintTy;
      for (int dy = -3; dy <= 3; dy++) {
        for (int dx = -3; dx <= 3; dx++) {
          const int tx = hintTx + dx;
          const int ty = hintTy + dy;
          const int m = scoreInteriorOrigin(ppu, map3000, metaB000, l, maskX, maskY, tx, ty);
          const int dist = std::abs(tx - refTx) + std::abs(ty - refTy);
          if (m < bestMism || (m == bestMism && dist < bestDist)) {
            bestMism = m;
            bestDist = dist;
            bestTx = tx;
            bestTy = ty;
          }
        }
      }
      // Battle fallback: if camera jumped far at battle entry, scan the cached map once.
      if (useCache && bestMism > 8) {
        const int maxBaseTx = std::max(0, (maskX + 1) * 2 - 32);
        const int maxBaseTy = std::max(0, (maskY + 1) * 2 - 28);
        for (int ty = 0; ty <= maxBaseTy; ty++) {
          for (int tx = 0; tx <= maxBaseTx; tx++) {
            const int m = scoreInteriorOrigin(ppu, map3000, metaB000, l, maskX, maskY, tx, ty);
            if (m < bestMism) {
              bestMism = m;
              bestTx = tx;
              bestTy = ty;
              if (bestMism == 0) break;
            }
          }
          if (bestMism == 0) break;
        }
      }
    }

    // Sanity check: if BG0 doesn't match the WRAM map at all (e.g. fullscreen cutscene/effect),
    // clip the margins cleanly to black instead of drawing stale map tiles.
    if (l == 0) bg0BestMism = bestMism;
    if (l == 0 && bestMism > 24) {
      wideFrame_.active = false;
      wideFrame_.prevLocation = -1;
      return;
    }

    next.layer[l].mode = WideLayer::Interior;
    next.layer[l].worldX = (bestTx << 3) | (bl.hScroll & 7);
    next.layer[l].worldY = (bestTy << 3) | (bl.vScroll & 7);
    next.layer[l].latchedH = bl.hScroll;
    next.layer[l].latchedV = bl.vScroll;
    next.layer[l].maskX = maskX;
    next.layer[l].maskY = maskY;
    if (l == 0) {
      if (useCache) {
        next.layer[0].rightEdgeMx = fieldCache_.rightEdgeMx[0];
      } else if (sameLoc && prev.mode == WideLayer::Interior && prev.maskX == maskX && prev.maskY == maskY) {
        next.layer[0].rightEdgeMx = prev.rightEdgeMx;
      } else {
        next.layer[0].rightEdgeMx = findInteriorRightEdgeMx(r, maskX, maskY);
      }
    } else if (lockedToBg0) {
      next.layer[l].rightEdgeMx = next.layer[0].rightEdgeMx;
    } else {
      next.layer[l].rightEdgeMx = maskX;
    }
  }

  // Snapshot the live field map into fieldCache_ once BG0 is visibly verified against VRAM
  // (skipping blank/fade transition frames before $B000 finishes decompressing).
  if (!inBattle && !ppu->forcedBlank && ppu->brightness > 0 && bg0BestMism <= 2 &&
      next.layer[0].mode == WideLayer::Interior &&
      (fieldCache_.location != loc ||
       fieldCache_.maskX[0] != next.layer[0].maskX ||
       fieldCache_.maskY[0] != next.layer[0].maskY)) {
    fieldCache_.location = loc;
    for (int l = 0; l < 3; l++) {
      fieldCache_.maskX[l] = next.layer[l].maskX;
      fieldCache_.maskY[l] = next.layer[l].maskY;
      fieldCache_.rightEdgeMx[l] = next.layer[l].rightEdgeMx;
    }
    fieldCache_.map3000.assign(r + 0x3000, r + 0x7000);
    fieldCache_.metaB000.assign(r + 0xB000, r + 0xD000);
  }

  wideFrame_ = next;
}

int Engine::wideTileCallback(void* user, int layer, int screenX, int screenY) {
  return static_cast<const Engine*>(user)->wideTile(layer, screenX, screenY);
}

int Engine::wideTile(int layer, int screenX, int screenY) const {
  if (!snes_ || !snes_->ppu || !wideFrame_.active || layer < 0 || layer > 2) return -2;
  const WideLayer& wl = wideFrame_.layer[layer];
  if (wl.mode == WideLayer::Clip) return -2;
  if (wl.mode == WideLayer::NativeWrap) return -1;

  const Ppu* ppu = snes_->ppu;
  const BgLayer& bl = ppu->bgLayer[layer];
  const uint8_t* r = snes_->ram;
  const int dh = ((bl.hScroll - wl.latchedH + 512) & 1023) - 512;
  const int dv = ((bl.vScroll - wl.latchedV + 512) & 1023) - 512;

  if (wl.mode == WideLayer::Overworld) {
    int wx = (wl.worldX + dh + screenX) % 1536;
    if (wx < 0) wx += 1536;
    int wy = (wl.worldY + dv + screenY) % 1024;
    if (wy < 0) wy += 1024;
    const int tx = wx >> 3, ty = wy >> 3;
    const int mx = tx >> 1, my = ty >> 1;
    const uint32_t gridBase = (layer == 0) ? 0x4000u : 0x5800u;
    const uint32_t metaBase = (layer == 0) ? 0x3000u : 0x3800u;
    const int mid = r[gridBase + (uint32_t)my * 96u + (uint32_t)mx];
    const uint32_t off = metaBase + (uint32_t)mid * 8u + (uint32_t)((ty & 1) * 4) + (uint32_t)((tx & 1) * 2);
    return r[off] | (r[off + 1] << 8);
  }

  const int maxPxX = (wl.maskX + 1) * 16;
  const int maxPxY = (wl.maskY + 1) * 16;
  const int wx = wl.worldX + dh + screenX;
  const int wy = wl.worldY + dv + screenY;
  if (wx < 0 || wx >= maxPxX || wy < 0 || wy >= maxPxY) return -2;
  const uint8_t* map3000 = wideFrame_.useCache ? fieldCache_.map3000.data() : (r + 0x3000);
  const uint8_t* metaB000 = wideFrame_.useCache ? fieldCache_.metaB000.data() : (r + 0xB000);
  return interiorMapTileBuf(map3000, metaB000, layer, wl.maskX, wl.maskY, wx >> 3, wy >> 3);
}

bool Engine::battleBandCallback(void* user, int line, int* keepLeft, int* keepRight) {
  return static_cast<const Engine*>(user)->battleBand(line, keepLeft, keepRight);
}

bool Engine::battleBand(int line, int* keepLeft, int* keepRight) const {
  if (!snes_ || !snes_->ppu) return false;
  const uint8_t* r = snes_->ram;
  if ((r[ram::kBattleFlag] & 1) == 0) return false;
  const Ppu* ppu = snes_->ppu;
  // Detect Chrono Trigger's V-IRQ battle window band (BG1+BG3 switched to tilemap $7800, BG2+OBJ off).
  if (ppu->bgLayer[0].tilemapAdr != 0x7800 || ppu->bgLayer[2].tilemapAdr != 0x7800 ||
      ppu->layer[1].mainScreenEnabled || ppu->layer[4].mainScreenEnabled) {
    return false;
  }

  // Row inside the $7800 window tilemap: rows 0..6 are the main status/command window (whether
  // positioned at Top or Bottom in CT's Config); rows 20..27 are the message/target banner.
  const int row = ((line + ppu->bgLayer[2].vScroll) >> 3) & 0x1f;
  const uint16_t* vram = ppu->vram;
  const bool hasPartyHud =
      ((vram[0x7820 + 19] & 0x3ff) == 0x164) && ((vram[0x7820 + 20] & 0x3ff) == 0x166) &&
      ((vram[0x7820 + 23] & 0x3ff) == 0x165) && ((vram[0x7820 + 24] & 0x3ff) == 0x166);
  const bool hasCmdMenu =
      (((vram[0x7840 + 2] & 0x3ff) == 0x1A0) && ((vram[0x7840 + 3] & 0x3ff) == 0x1CD) &&
       ((vram[0x7840 + 4] & 0x3ff) == 0x1CD) && ((vram[0x7840 + 5] & 0x3ff) == 0x1E8)) ||
      (((vram[0x7880 + 2] & 0x3ff) == 0x1B3) && ((vram[0x7880 + 3] & 0x3ff) == 0x1BE) &&
       ((vram[0x7880 + 4] & 0x3ff) == 0x1BC) && ((vram[0x7880 + 5] & 0x3ff) == 0x1C1));

  if (hideBattleHud_ && row <= 10 && hasPartyHud) {
    if (hasCmdMenu) {
      // Keep only the compact [ Att. / Tech / Item ] box (cols 0..6, 56 px wide); hide enemy/party HUD.
      *keepLeft = 0;
      *keepRight = 56;
    } else {
      // Hide the entire redundant [ Enemy List | Party HP/MP/ATB ] HUD box.
      *keepLeft = 0;
      *keepRight = 0;
    }
    return true;
  }

  // For Tech/Item submenus and bottom banners, keep the full 0..255 window while rendering
  // seamless widescreen battlefield pixels in the left/right margins.
  if (wideExtra_ > 0 && wideFrame_.active) {
    *keepLeft = 0;
    *keepRight = 256;
    return true;
  }
  return false;
}

void Engine::setOverclock(bool on) {
  if (snes_) snes_->overclock = on;
}

void Engine::setApuClockScale(double scale) {
  if (!snes_) return;
  if (scale <= 0.0) scale = 1.0;
  snes_->apuClockScale = scale;
}

void Engine::runFrame(bool shown) {
  if (!snes_) return;
  snes_->ppu->skipRender = !shown;
  snes_runFrame(snes_);
  snes_->ppu->skipRender = false;
  frame_++;
  if (shown) {
    const Ppu* ppu = snes_->ppu;
    const int off = PPU_WIDE_MAX - wideExtra_;
    for (int y = 0; y < 224; y++)
      std::memcpy(&top_[(size_t)y * topW_], &ppu->widePixels[y * PPU_WIDE_W + off],
                  (size_t)topW_ * sizeof(uint32_t));

    // Composite optional location-keyed SNES side-art strips into clipped narrow-room margins,
    // scaled by live SNES PPU brightness so fades and flashes match the room seamlessly.
    if (wideExtra_ > 0 && wideFrame_.active && !ppu->forcedBlank && ppu->brightness > 0 &&
        wideFrame_.layer[0].mode == WideLayer::Interior) {
      auto it = sideArt_.find(wideFrame_.prevLocation);
      if (it != sideArt_.end()) {
        const SideArt& art = it->second;
        const WideLayer& wl0 = wideFrame_.layer[0];
        const int baseX = wl0.worldX;
        const int maxPxX = (wl0.rightEdgeMx + 1) * 16;
        const int bri = ppu->brightness;
        auto scaleBri = [bri](uint32_t rgb) -> uint32_t {
          if (bri >= 15) return rgb;
          uint32_t r = (((rgb >> 16) & 0xff) * (uint32_t)bri) / 15u;
          uint32_t g = (((rgb >> 8) & 0xff) * (uint32_t)bri) / 15u;
          uint32_t b = ((rgb & 0xff) * (uint32_t)bri) / 15u;
          return (r << 16) | (g << 8) | b;
        };
        for (int y = 0; y < 224; y++) {
          uint32_t* row = &top_[(size_t)y * topW_];
          const uint32_t* lSrc = &art.left[(size_t)y * art.stripW];
          const uint32_t* rSrc = &art.right[(size_t)y * art.stripW];
          for (int x = 0; x < wideExtra_; x++) {
            const int wx = baseX + (x - wideExtra_);
            if (wx < 0) {
              const int dist = -1 - wx;
              if (dist < art.stripW) row[x] = scaleBri(lSrc[art.stripW - 1 - dist]);
            }
          }
          for (int x = wideExtra_ + 256; x < topW_; x++) {
            const int wx = baseX + (x - wideExtra_);
            if (wx >= maxPxX) {
              const int dist = wx - maxPxX;
              if (dist < art.stripW) row[x] = scaleBri(rSrc[dist]);
            }
          }
        }
      }
    }
  }
  readState();
  // The game writes SRAM only when the player saves; check twice a second.
  if (++flushTimer_ >= 30) { flushTimer_ = 0; flush(); }
}

void Engine::audio(int16_t* out, int frames) {
  if (!snes_) { std::memset(out, 0, (size_t)frames * 4); return; }
  snes_setSamples(snes_, out, frames);
}

// ---------------------------------------------------------------------------
// Game state

const uint8_t* Engine::wram() const { return snes_ ? snes_->ram : nullptr; }

uint8_t Engine::ram8(uint32_t adr) const {
  if (!snes_) return 0;
  return snes_->ram[(adr - (adr >= 0x7E0000 ? 0x7E0000 : 0)) & 0x1ffff];
}

uint16_t Engine::ram16(uint32_t adr) const { return ram8(adr) | (ram8(adr + 1) << 8); }

std::string Engine::decodeText(const uint8_t* p, int len) const {
  std::string s;
  for (int i = 0; i < len; i++) {
    uint8_t c = p[i];
    if (c == 0x00) break;
    if (c >= 0xA0 && c <= 0xB9) s += char('A' + c - 0xA0);
    else if (c >= 0xBA && c <= 0xD3) s += char('a' + c - 0xBA);
    else if (c >= 0xD4 && c <= 0xDD) s += char('0' + c - 0xD4);
    else if (c == 0xFF) s += ' ';
    else if (c == 0xDE) s += '!';
    else if (c == 0xDF) s += '?';
    else if (c == 0xE0) s += '/';
    else if (c == 0xE1 || c == 0xE2) s += '"';
    else if (c == 0xE3) s += ':';
    else if (c == 0xE4) s += '&';
    else if (c == 0xE5) s += '(';
    else if (c == 0xE6) s += ')';
    else if (c == 0xE7) s += '\'';
    else if (c == 0xE8) s += '.';
    else if (c == 0xE9) s += ',';
    else if (c == 0xEA) s += '=';
    else if (c == 0xEB) s += '-';
    else if (c == 0xEC) s += '+';
    else if (c == 0xED) s += '%';
    else if (c == 0xEE) s += '#';
    else if (c == 0xEF) s += ' ';   // padding
    // icons (0x20-0x3F) and control codes are dropped
  }
  while (!s.empty() && s.back() == ' ') s.pop_back();
  return s;
}

std::string Engine::itemName(int id) const {
  if (rom_.empty() || id <= 0 || id > 0xF1) return {};
  return decodeText(&rom_[ram::kRomItemNames + (size_t)id * 11 + 1], 10);
}

int Engine::itemIcon(int id) const {
  if (rom_.empty() || id <= 0 || id > 0xF1) return 0;
  int c = rom_[ram::kRomItemNames + (size_t)id * 11];
  return c >= 0x20 && c < 0x30 ? c : 0;
}

std::vector<uint8_t> Engine::menuFont() const {
  if (rom_.size() < ram::kRomFont8 + 4096) return {};
  return std::vector<uint8_t>(rom_.begin() + ram::kRomFont8, rom_.begin() + ram::kRomFont8 + 4096);
}

std::string Engine::techName(int id) const {
  if (rom_.empty() || id < 1 || id > 116) return {};
  const uint8_t* p = &rom_[ram::kRomTechNames + (size_t)(id - 1) * 11];
  int off = (p[0] == 0x2F) ? 1 : 0;
  return decodeText(p + off, 11 - off);
}

int Engine::techIcon(int id) const {
  if (rom_.empty() || id < 1 || id > 116) return 0;
  uint8_t c = rom_[ram::kRomTechNames + (size_t)(id - 1) * 11];
  return c == 0x2F ? 0x2F : 0;
}

int Engine::techMp(int id) const {
  if (rom_.empty() || id < 1 || id > 56) return 0;
  return rom_[ram::kRomTechMp + (size_t)(id - 1)];
}

std::string Engine::enemyName(int id) const {
  if (rom_.empty() || id < 0 || id > 255) return {};
  return decodeText(&rom_[ram::kRomEnemyNames + (size_t)id * 11], 11);
}

bool Engine::canAutoRunNow() const {
  if (!snap_.fieldIdle || !snes_ || !snes_->ppu) return false;
  const bool isOverworld = snap_.location >= 0x1F0 && snap_.location <= 0x1F7;
  if (isOverworld) return true;
  const Ppu* ppu = snes_->ppu;
  const BgLayer& bg2 = ppu->bgLayer[2];
  // Field dialogue / choice windows enable BG3 with HUD tilemap/tiles instead of map tiles.
  const bool bg3Hud = ppu->layer[2].mainScreenEnabled &&
                      (bg2.tilemapAdr != 0x7000 || bg2.tileAdr != 0x5000);
  return !bg3Hud;
}

void Engine::playerPos(int& worldX, int& worldY, int& screenX, int& screenY) const {
  if (!snes_) {
    worldX = worldY = 0;
    screenX = topW_ / 2;
    screenY = 112;
    return;
  }
  const bool overworld = snap_.location >= 0x1F0 && snap_.location <= 0x1F7;
  if (overworld) {
    worldX = ram16(ram::kWorldLeadX);
    worldY = ram16(ram::kWorldLeadY);
    int cx = ram16(ram::kWorldCamX);
    int cy = ram16(ram::kWorldCamY);
    screenX = std::clamp(worldX - cx + wideExtra_, 0, topW_ - 1);
    screenY = std::clamp(worldY - cy, 0, 223);
  } else {
    worldX = ram16(ram::kFieldLeadX);
    worldY = ram16(ram::kFieldLeadY);
    int hs = snes_->ppu ? (int)snes_->ppu->bgLayer[0].hScroll : 0;
    int vs = snes_->ppu ? (int)snes_->ppu->bgLayer[0].vScroll : 0;
    int sx = (worldX - hs) & 0xFF;
    int sy = (worldY - vs) & 0xFF;
    if (sy >= 240) sy -= 256;
    screenX = std::clamp(sx + wideExtra_, 0, topW_ - 1);
    screenY = std::clamp(sy, 0, 223);
  }
}

const char* Engine::locationName(int id) {
  for (const auto& l : kLocations)
    if (l.id == id) return l.name;
  return "";
}

void Engine::readState() {
  Snapshot& s = snap_;
  s.frame = frame_;
  const uint8_t* r = snes_->ram;
  auto u16 = [&](uint32_t a) { return r[a] | (r[a + 1] << 8); };
  auto u24 = [&](uint32_t a) { return r[a] | (r[a + 1] << 8) | (r[a + 2] << 16); };

  for (int i = 0; i < 3; i++) {
    int v = r[ram::kParty + i];
    s.party[i] = v < 7 ? v : -1;
  }
  for (int i = 0; i < 6; i++) {
    int v = r[ram::kReserve + i];
    s.reserve[i] = v < 7 ? v : -1;
  }
  for (int i = 0; i < 7; i++) {
    const uint32_t b = ram::kChars + (uint32_t)i * ram::kCharStride;
    Member& m = s.chars[i];
    m.id = i;
    m.name = decodeText(&r[ram::kNames + i * 6], 6);
    m.hp = u16(b + 0x03);
    m.maxHp = u16(b + 0x05);
    m.mp = u16(b + 0x07);
    m.maxMp = u16(b + 0x09);
    m.level = r[b + 0x12];
    m.exp = u24(b + 0x13);
    m.weapon = r[b + 0x29];
    m.armor = r[b + 0x28];
    m.helmet = r[b + 0x27];
    m.accessory = r[b + 0x2A];
    m.expNext = u16(b + 0x2B);
    m.tpNext = u16(b + 0x2D);
    m.power = r[b + 0x36];
    m.stamina = r[b + 0x37];
    m.speed = r[b + 0x38];
    m.magic = r[b + 0x39];
    m.hit = r[b + 0x3A];
    m.evade = r[b + 0x3B];
    m.mdef = r[b + 0x3C];
    m.attack = r[b + 0x3D];
    m.defense = r[b + 0x3E];
    m.techsLearned = r[ram::kTechCounts + i];
    m.singleTechMask = r[ram::kTechSingleMask + i];
  }
  std::memcpy(s.dualTechMasks, &r[ram::kTechDualMask], 15);
  std::memcpy(s.tripleTechMasks, &r[ram::kTechTripleMask], 15);
  s.gold = u24(ram::kGold);
  s.location = u16(ram::kLocation) & 0x1ff;
  s.locationName = locationName(s.location);
  {
    const uint8_t* t = &r[ram::kPlayTime];
    auto digit = [](int v) { return v > 9 ? 0 : v; };
    s.playSeconds = (digit(t[5]) * 10 + digit(t[4])) * 3600 + (digit(t[3]) * 10 + digit(t[2])) * 60 +
                    std::min<int>(t[1], 59);
  }
  const bool battle = (r[ram::kBattleFlag] & 1) != 0;
  s.enemies.clear();
  for (int i = 0; i < 7; i++) s.chars[i].atb = -1;
  if (battle) {
    for (int i = 0; i < 3; i++) {
      int who = s.party[i];
      if (who < 0) continue;
      const uint32_t b = ram::kBattleStats + (uint32_t)i * ram::kBattleStride;
      int hp = u16(b), maxHp = u16(b + 2);
      if (maxHp > 0 && maxHp < 10000 && hp <= maxHp) {
        s.chars[who].hp = hp;
        s.chars[who].maxHp = maxHp;
      }
      int atb = r[ram::kAtb + i];
      s.chars[who].atb = atb < 100 ? atb : -1;
    }
    for (int i = 3; i < 11; i++) {
      const uint32_t b = ram::kBattleStats + (uint32_t)i * ram::kBattleStride;
      int hp = u16(b), maxHp = u16(b + 2);
      if (maxHp == 0 || maxHp == 0xffff || hp > maxHp || r[ram::kAtb + i] >= 100) continue;
      int eid = r[ram::kBattleEnemyIds + (i - 3)];
      s.enemies.push_back({i - 3, hp, maxHp, eid < 0xff ? enemyName(eid) : std::string()});
    }
  }
  s.items.clear();
  for (int i = 0; i < 256; i++) {
    int id = r[ram::kItemIds + i];
    int n = r[ram::kItemCounts + i];
    if (id != 0 && n != 0) s.items.push_back({id, n});
  }
  s.inGame = s.party[0] >= 0 && s.chars[s.party[0]].maxHp > 0 && s.chars[s.party[0]].maxHp < 10000 &&
             s.chars[s.party[0]].level > 0;
  const bool mapActive = snes_ && snes_->ppu && snes_->ppu->mode == 1 &&
                         snes_->ppu->bgLayer[0].tilemapWider &&
                         snes_->ppu->bgLayer[0].tilemapAdr == 0x6000;
  const bool inMenu = s.inGame && !battle && !mapActive && snes_ && snes_->ppu &&
                      snes_->ppu->bgLayer[0].tilemapAdr == 0x5800;
  if (!s.inGame) s.scene = Scene::Title;
  else if (battle) s.scene = Scene::Battle;
  else if (inMenu) s.scene = Scene::Menu;
  else if (s.location >= 0x1F0 && s.location <= 0x1F7) s.scene = Scene::WorldMap;
  else s.scene = Scene::Field;
  s.fieldIdle = s.inGame && !battle && mapActive;
}

// ---------------------------------------------------------------------------
// Saves

void Engine::flush() {
  if (!snes_ || saveDir_.empty()) return;
  std::vector<uint8_t> buf(0x20000);
  int n = snes_saveBattery(snes_, buf.data());
  if (n <= 0) return;
  buf.resize((size_t)n);
  if (buf == lastSram_) return;
  if (writeFileAtomic(srmPath_, buf.data(), buf.size())) lastSram_.swap(buf);
}

std::string Engine::statePath(int slot) const {
  return slot < 0 ? saveDir_ + "/resume.st" : saveDir_ + "/state" + std::to_string(slot) + ".st";
}

void Engine::suspend() {
  if (!snes_) return;
  flush();
  if (!snap_.inGame) return;
  saveState(-1);
}

bool Engine::resumeAvailable() const { return fileExists(statePath(-1)); }

bool Engine::resume() {
  bool ok = loadState(-1);
  std::remove(statePath(-1).c_str());
  return ok;
}

bool Engine::hasState(int slot) const { return fileExists(statePath(slot)); }

bool Engine::saveState(int slot) {
  if (!snes_) return false;
  std::vector<uint8_t> st(4 << 20);
  int n = snes_saveState(snes_, st.data());
  return n > 0 && writeFileAtomic(statePath(slot), st.data(), (size_t)n);
}

bool Engine::loadState(int slot) {
  if (!snes_) return false;
  auto st = readFile(statePath(slot));
  if (st.empty()) return false;
  // Keep the battery save as it is now: loading a state never rolls back a real save.
  std::vector<uint8_t> battery(0x20000);
  int nb = snes_saveBattery(snes_, battery.data());
  bool ok = snes_loadState(snes_, st.data(), (int)st.size());
  if (ok && nb > 0) snes_loadBattery(snes_, battery.data(), nb);
  if (ok && snes_->apu && snes_->apu->dsp) {
    std::memset(snes_->apu->dsp->sampleBuffer, 0, sizeof(snes_->apu->dsp->sampleBuffer));
    snes_->apu->dsp->sampleRead = (double)snes_->apu->dsp->sampleOffset;
    snes_->apuSyncCycles = 0;
  }
  wideFrame_ = WideFrame();
  releaseAll();
  return ok;
}

int Engine::importSave(const uint8_t* d, size_t n) {
  if (!d || n < kSramSize) return 1;
  // Some emulators pad the file; the game's data is the first 8 KB.
  bool anyValid = false;
  for (int s = 0; s < 3; s++) {
    const uint8_t* slot = d + s * 0xA00;
    uint16_t want = d[0x1FF0 + s * 2] | (d[0x1FF1 + s * 2] << 8);
    if (slotChecksum(slot) == want && slot[0x580] < 7) anyValid = true;
  }
  if (!anyValid) return 1;
  if (!lastSram_.empty()) writeFileAtomic(srmPath_ + ".before-import", lastSram_.data(), lastSram_.size());
  if (!writeFileAtomic(srmPath_, d, kSramSize)) return 2;
  lastSram_.assign(d, d + kSramSize);
  snes_loadBattery(snes_, lastSram_.data(), (int)lastSram_.size());
  std::remove(statePath(-1).c_str());
  reset();
  return 0;
}

void Engine::reset() {
  if (!snes_) return;
  releaseAll();
  snes_reset(snes_, true);
  wideFrame_ = WideFrame();
  fieldCache_ = FieldMapCache();
  snap_ = Snapshot();
}

}  // namespace ctd
