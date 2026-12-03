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
  snes_->ppu->wideTileHook = &Engine::wideTileCallback;
  snes_->ppu->wideTileUser = this;
  snes_->ppu->noStdOutput = true;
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

int Engine::wideTileCallback(void* user, int layer, int screenX, int screenY) {
  return static_cast<const Engine*>(user)->wideTile(layer, screenX, screenY);
}

int Engine::wideTile(int layer, int screenX, int screenY) const {
  if (!snes_ || !snes_->ppu || !snap_.inGame) return -2;
  const Ppu* ppu = snes_->ppu;
  if (ppu->mode != 1) return -2;
  const BgLayer& bg0 = ppu->bgLayer[0];
  // Menus, title, load screen, and fixed overlays use a 32-wide tilemap (e.g. 0x5800).
  if (!bg0.tilemapWider || bg0.tilemapAdr != 0x6000) return -2;
  const uint8_t* r = snes_->ram;

  // Overworld map: 96x64 metatiles (1536x1024 px, wraps seamlessly).
  const bool isOverworld = snap_.location >= 0x1F0 && snap_.location <= 0x1F7;
  if (isOverworld) {
    if (layer == 2) return -1;  // BG3 weather/clouds tile natively across wide margins
    if (layer > 1) return -2;
    const int rawX = r[ram::kWorldCamX] | (r[ram::kWorldCamX + 1] << 8);
    const int rawY = r[ram::kWorldCamY] | (r[ram::kWorldCamY + 1] << 8);
    const int hs = ppu->bgLayer[layer].hScroll;
    const int vs = ppu->bgLayer[layer].vScroll;
    const int dx = ((hs - rawX + 512) & 1023) - 512;
    const int dy = ((vs - rawY + 512) & 1023) - 512;
    int wx = (rawX + dx + screenX) % 1536;
    if (wx < 0) wx += 1536;
    int wy = (rawY + dy + screenY) % 1024;
    if (wy < 0) wy += 1024;
    const int tx = wx >> 3, ty = wy >> 3;
    const int mx = tx >> 1, my = ty >> 1;
    const uint32_t gridBase = (layer == 0) ? 0x4000u : 0x5800u;
    const uint32_t metaBase = (layer == 0) ? 0x3000u : 0x3800u;
    const int mid = r[gridBase + (uint32_t)my * 96u + (uint32_t)mx];
    const uint32_t off = metaBase + (uint32_t)mid * 8u + (uint32_t)((ty & 1) * 4) + (uint32_t)((tx & 1) * 2);
    return r[off] | (r[off + 1] << 8);
  }

  // Interior / Field map (including in-field battles).
  if (layer > 2) return -2;
  const BgLayer& bl = ppu->bgLayer[layer];
  if (!bl.tilemapWider) return -2;
  // BG3 on field is either a map layer (tilemap at 0x7000, tiles at 0x5000) or a dialogue/battle HUD.
  if (layer == 2 && (bl.tilemapAdr != 0x7000 || bl.tileAdr != 0x5000)) return -2;

  const bool independentBg2 = (layer == 1) && (bl.hScroll != bg0.hScroll || bl.vScroll != bg0.vScroll);
  int baseTx = independentBg2 ? r[0x1D12] : r[0x1D0A];
  int baseTy = independentBg2 ? r[0x1D16] : r[0x1D0E];
  const int fineX = bl.hScroll & 7;
  const int fineY = bl.vScroll & 7;
  // Sync against any 1-frame scroll delta between PPU hScroll and DP $1D9D (for BG1 / locked BG2).
  if (!independentBg2 && layer < 2) {
    const int vramCol = (bl.hScroll >> 3) & 63;
    const int dpCol = r[0x1D9D] & 63;
    const int dCol = ((vramCol - dpCol + 32) & 63) - 32;
    if (dCol >= -2 && dCol <= 2) baseTx += dCol;
  }

  const int maskX = r[0x1D1E + layer * 2];
  const int maskY = r[0x1D1F + layer * 2];
  if (maskX == 0 || maskY == 0) return -2;
  const int maxPxX = (maskX + 1) * 16;
  const int maxPxY = (maskY + 1) * 16;
  const int wx = (baseTx << 3) + fineX + screenX;
  const int wy = (baseTy << 3) + fineY + screenY;
  if (wx < 0 || wx >= maxPxX || wy < 0 || wy >= maxPxY) return -2;

  const int tx = wx >> 3, ty = wy >> 3;
  const int mx = (tx >> 1) & maskX;
  const int my = (ty >> 1) & maskY;
  const uint32_t idx = ((uint32_t)my << 8) | (uint32_t)mx;
  int mid = 0;
  uint32_t metaBase = 0xB000u;
  if (layer == 0) {
    mid = r[0x3000 + idx] | ((r[0x30C0 + idx] & 1) << 8);
  } else if (layer == 1) {
    mid = r[0x3040 + idx] | (((r[0x30C0 + idx] >> 1) & 1) << 8);
  } else {
    mid = r[0x3080 + idx];
    metaBase = 0xC000u;
  }
  const uint32_t off = metaBase + (uint32_t)mid * 8u + (uint32_t)((ty & 1) * 4) + (uint32_t)((tx & 1) * 2);
  return r[off] | (r[off + 1] << 8);
}

void Engine::setOverclock(bool on) {
  if (snes_) snes_->overclock = on;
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
      s.enemies.push_back({i - 3, hp, maxHp, {}});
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
  snap_ = Snapshot();
}

}  // namespace ctd
