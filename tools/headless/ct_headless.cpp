// Headless ChronoDuo runner for development: boots the ROM, plays a scripted input
// sequence, and writes screenshots, RAM dumps and the engine's state readout.
//
//   ct-headless <rom> <saveDir> "<script>"
//
// Script commands, separated by ';':
//   wait N            run N frames
//   tap BTN [N]       press BTN for N frames (default 4), then release and run 8 frames
//   hold BTN N        hold BTN for N frames
//   shot NAME         write saveDir/NAME.png
//   ram NAME          write saveDir/NAME.wram (128 KB)
//   state             print the engine snapshot
//   save N / load N   save state slot N / load it
//   wide N            widescreen extra columns
//   find HEX...       search WRAM for a byte pattern
// BTN: a b x y l r start select up down left right
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "../../core/ct_engine.h"
extern "C" {
#include "snes.h"
#include "ppu.h"
}

#define STB_IMAGE_WRITE_IMPLEMENTATION
#include "stb_image_write.h"

using namespace ctd;

static int btn(const std::string& s) {
  const char* n[] = {"b", "y", "select", "start", "up", "down", "left", "right", "a", "x", "l", "r"};
  for (int i = 0; i < 12; i++)
    if (s == n[i]) return i;
  fprintf(stderr, "unknown button %s\n", s.c_str());
  exit(2);
}

static void shot(Engine& e, const std::string& path) {
  int w = e.topW(), h = e.topH();
  std::vector<uint8_t> rgb((size_t)w * h * 3);
  const uint32_t* p = e.topPixels();
  for (int i = 0; i < w * h; i++) {
    rgb[i * 3] = (p[i] >> 16) & 0xff;
    rgb[i * 3 + 1] = (p[i] >> 8) & 0xff;
    rgb[i * 3 + 2] = p[i] & 0xff;
  }
  stbi_write_png(path.c_str(), w, h, 3, rgb.data(), w * 3);
}

static void printState(Engine& e) {
  const Snapshot& s = e.snapshot();
  printf("frame %llu inGame %d scene %d gold %d loc %03X '%s' items %zu\n", (unsigned long long)s.frame, s.inGame,
         (int)s.scene, s.gold, s.location, s.locationName.c_str(), s.items.size());
  printf("party %d %d %d  reserve %d %d %d %d %d %d\n", s.party[0], s.party[1], s.party[2], s.reserve[0], s.reserve[1],
         s.reserve[2], s.reserve[3], s.reserve[4], s.reserve[5]);
  for (const auto& m : s.chars)
    printf("  %d %-6s Lv%2d HP %4d/%4d MP %3d/%3d exp %d next %d  W %s / A %s / H %s / Acc %s atb %d\n", m.id,
           m.name.c_str(), m.level, m.hp, m.maxHp, m.mp, m.maxMp, m.exp, m.expNext, e.itemName(m.weapon).c_str(),
           e.itemName(m.armor).c_str(), e.itemName(m.helmet).c_str(), e.itemName(m.accessory).c_str(), m.atb);
  int n = 0;
  for (const auto& it : s.items) {
    if (n++ >= 12) break;
    printf("    item %02X x%d %s\n", it.id, it.count, e.itemName(it.id).c_str());
  }
  for (const auto& en : s.enemies) printf("    enemy %d %s %d/%d\n", en.slot, en.name.c_str(), en.hp, en.maxHp);
}

int main(int argc, char** argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: ct-headless <rom> <saveDir> \"<script>\"\n");
    return 2;
  }
  std::ifstream f(argv[1], std::ios::binary);
  std::vector<uint8_t> rom((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
  std::string dir = argv[2];
  Engine e;
  if (!e.loadRom(rom.data(), rom.size(), dir)) {
    fprintf(stderr, "ROM rejected (%d)\n", (int)Engine::checkRom(rom.data(), rom.size()));
    return 1;
  }
  std::vector<int16_t> audio(800 * 2);
  std::vector<int16_t> rec;
  bool recording = false;
  auto run = [&](int n) {
    for (int i = 0; i < n; i++) {
      e.runFrame(true);
      e.audio(audio.data(), 800);
      if (recording) rec.insert(rec.end(), audio.begin(), audio.end());
    }
  };
  auto writeWav = [&](const std::string& path) {
    std::ofstream o(path, std::ios::binary);
    uint32_t dataBytes = (uint32_t)(rec.size() * 2), rate = 48000, byteRate = rate * 4;
    uint16_t ch = 2, bits = 16, align = 4, fmt = 1;
    uint32_t riff = 36 + dataBytes, fmtLen = 16;
    o.write("RIFF", 4); o.write((char*)&riff, 4); o.write("WAVEfmt ", 8); o.write((char*)&fmtLen, 4);
    o.write((char*)&fmt, 2); o.write((char*)&ch, 2); o.write((char*)&rate, 4); o.write((char*)&byteRate, 4);
    o.write((char*)&align, 2); o.write((char*)&bits, 2); o.write("data", 4); o.write((char*)&dataBytes, 4);
    o.write((char*)rec.data(), dataBytes);
  };
  std::stringstream ss(argv[3]);
  std::string cmd;
  while (std::getline(ss, cmd, ';')) {
    std::stringstream cs(cmd);
    std::string op;
    cs >> op;
    if (op.empty()) continue;
    if (op == "wait") { int n; cs >> n; run(n); }
    else if (op == "tap") {
      std::string b; int n = 4; cs >> b; cs >> n;
      e.setButton(btn(b), true); run(n); e.setButton(btn(b), false); run(8);
    } else if (op == "hold") {
      std::string b; int n; cs >> b >> n;
      e.setButton(btn(b), true); run(n); e.setButton(btn(b), false);
    } else if (op == "shot") { std::string n; cs >> n; shot(e, dir + "/" + n + ".png"); }
    else if (op == "ram") {
      std::string n; cs >> n;
      std::ofstream o(dir + "/" + n + ".wram", std::ios::binary);
      o.write((const char*)e.wram(), 0x20000);
    } else if (op == "state") printState(e);
    else if (op == "save") { int n; cs >> n; e.saveState(n); }
    else if (op == "load") { int n; cs >> n; if (!e.loadState(n)) printf("load %d failed\n", n); }
    else if (op == "wide") { int n; cs >> n; e.setWidescreen(n); }
    else if (op == "vram") {
      std::string n; cs >> n;
      std::ofstream o(dir + "/" + n + ".vram", std::ios::binary);
      o.write((const char*)e.snes()->ppu->vram, 0x10000);
      std::ofstream c(dir + "/" + n + ".cgram", std::ios::binary);
      c.write((const char*)e.snes()->ppu->cgram, 512);
    }
    else if (op == "oc") { int n; cs >> n; e.setOverclock(n != 0); }
    else if (op == "rec") { rec.clear(); recording = true; }
    else if (op == "wav") { std::string n; cs >> n; recording = false; writeWav(dir + "/" + n + ".wav"); }
    else if (op == "find") {
      std::vector<uint8_t> pat; std::string h;
      while (cs >> h) pat.push_back((uint8_t)strtol(h.c_str(), nullptr, 16));
      const uint8_t* r = e.wram();
      for (int i = 0; i + (int)pat.size() <= 0x20000; i++)
        if (memcmp(r + i, pat.data(), pat.size()) == 0) printf("found at $%06X\n", 0x7E0000 + i);
    } else { fprintf(stderr, "unknown command %s\n", op.c_str()); return 2; }
  }
  e.flush();
  return 0;
}
