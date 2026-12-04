
#ifndef PPU_H
#define PPU_H

#include <stdint.h>
#include <stdbool.h>

typedef struct Ppu Ppu;

#include "snes.h"
#include "statehandler.h"

#define PPU_WIDE_MAX 96
#define PPU_WIDE_W (256 + 2 * PPU_WIDE_MAX)

typedef struct BgLayer {
  uint16_t hScroll;
  uint16_t vScroll;
  bool tilemapWider;
  bool tilemapHigher;
  uint16_t tilemapAdr;
  uint16_t tileAdr;
  bool bigTiles;
  bool mosaicEnabled;
} BgLayer;

typedef struct Layer {
  bool mainScreenEnabled;
  bool subScreenEnabled;
  bool mainScreenWindowed;
  bool subScreenWindowed;
} Layer;

typedef struct WindowLayer {
  bool window1enabled;
  bool window2enabled;
  bool window1inversed;
  bool window2inversed;
  uint8_t maskLogic;
} WindowLayer;

typedef struct PpuLineState {
  BgLayer bgLayer[4];
  Layer layer[5];
  WindowLayer windowLayer[6];
  uint8_t window1left, window1right, window2left, window2right;
  uint8_t clipMode, preventMathMode;
  bool addSubscreen, subtractColor, halfColor;
  bool mathEnabled[6];
  uint8_t fixedColorR, fixedColorG, fixedColorB;
  bool bg3priority;
} PpuLineState;

struct Ppu {
  Snes* snes;
  // vram access
  uint16_t vram[0x8000];
  uint16_t vramPointer;
  bool vramIncrementOnHigh;
  uint16_t vramIncrement;
  uint8_t vramRemapMode;
  uint16_t vramReadBuffer;
  // cgram access
  uint16_t cgram[0x100];
  uint8_t cgramPointer;
  bool cgramSecondWrite;
  uint8_t cgramBuffer;
  // oam access
  uint16_t oam[0x100];
  uint8_t highOam[0x20];
  uint8_t oamAdr;
  uint8_t oamAdrWritten;
  bool oamInHigh;
  bool oamInHighWritten;
  bool oamSecondWrite;
  uint8_t oamBuffer;
  // object/sprites
  bool objPriority;
  uint16_t objTileAdr1;
  uint16_t objTileAdr2;
  uint8_t objSize;
  uint8_t objPixelBuffer[256]; // line buffers
  uint8_t objPriorityBuffer[256];
  bool timeOver;
  bool rangeOver;
  bool objInterlace;
  // background layers
  BgLayer bgLayer[4];
  uint8_t scrollPrev;
  uint8_t scrollPrev2;
  uint8_t mosaicSize;
  uint8_t mosaicStartLine;
  // layers
  Layer layer[5];
  // mode 7
  int16_t m7matrix[8]; // a, b, c, d, x, y, h, v
  uint8_t m7prev;
  bool m7largeField;
  bool m7charFill;
  bool m7xFlip;
  bool m7yFlip;
  bool m7extBg;
  // mode 7 internal
  int32_t m7startX;
  int32_t m7startY;
  // windows
  WindowLayer windowLayer[6];
  uint8_t window1left;
  uint8_t window1right;
  uint8_t window2left;
  uint8_t window2right;
  // color math
  uint8_t clipMode;
  uint8_t preventMathMode;
  bool addSubscreen;
  bool subtractColor;
  bool halfColor;
  bool mathEnabled[6];
  uint8_t fixedColorR;
  uint8_t fixedColorG;
  uint8_t fixedColorB;
  // settings
  bool forcedBlank;
  uint8_t brightness;
  uint8_t mode;
  bool bg3priority;
  bool evenFrame;
  bool pseudoHires;
  bool overscan;
  bool frameOverscan; // if we are overscanning this frame (determined at 0,225)
  bool interlace;
  bool frameInterlace; // if we are interlacing this frame (determined at start vblank)
  bool directColor;
  // latching
  uint16_t hCount;
  uint16_t vCount;
  bool hCountSecond;
  bool vCountSecond;
  bool countersLatched;
  uint8_t ppu1openBus;
  uint8_t ppu2openBus;
  // pixel buffer (xbgr)
  // times 2 for even and odd frame
  uint8_t pixelBuffer[512 * 4 * 239 * 2];
  uint8_t pixelOutputFormat;
  // --- eb-thor widescreen extension (not part of save states) ---
  // wideExtra > 0 renders that many extra columns on each side of every line
  // into widePixels (0x00RRGGBB, PPU_WIDE_W per row, main screen only).
  int wideExtra;
  // Hides BG3 (the game's text/window layer) inside [x0,x1) x [y0,y1) screen
  // pixels, so a window the frontend draws elsewhere can be removed from view.
  bool bg3Mask;
  int bg3MaskX0, bg3MaskX1, bg3MaskY0, bg3MaskY1;
  // Per-8x8-cell hide mask for BG3, in tilemap cells (32 x 32, scroll applied), when bg3CellMaskOn.
  bool bg3CellMaskOn;
  uint8_t bg3CellMask[32 * 32];
  // With bg3CellMaskOn, a tile drawn in place of the tilemap's at that cell (0 = none)
  uint16_t bg3CellSwap[32 * 32];
  uint8_t wideObjPixel[PPU_WIDE_W];
  uint8_t wideObjPriority[PPU_WIDE_W];
  uint32_t widePixels[PPU_WIDE_W * 239];
  // Per-pixel source of widePixels, for sub-pixel scrolling in the frontend:
  // 0 = scrolling layer or backdrop, 1 = BG3, 0x80 | n = sprite n (OAM entry).
  uint8_t wideSource[PPU_WIDE_W * 239];
  uint8_t wideObjIndex[PPU_WIDE_W];
  int lastMainLayer;
  // decoded 8-pixel tile row per BG layer (see ppu_getPixelForBgLayer)
  struct BgCache { uint32_t gen; int kx, ky, prio; uint16_t pix[8]; } bgCache[4];
  uint32_t bgCacheGen;
  // per-line buffers (see ppu_prepareLine)
  uint16_t bgLine[4][PPU_WIDE_W];
  bool bgLineOk[4];
  uint8_t winLine[6][PPU_WIDE_W];
  bool winAny[6];
  // each line's window edges ([window][left/right][line]), this picture and the last one,
  // to carry shapes cut off at the screen's sides on into the margins (ppu_windowEdge)
  uint8_t winEdges[2][3][240];       // [2] = the line had that window in use and not empty
  uint8_t winEdgesPrev[2][3][240];
  bool lineFast;
  // for lineFast lines: the layers main [0] and sub [1] screen can show, in priority order
  int fastN[2];
  uint8_t fastLayer[2][12], fastPrio[2][12], fastWin[2][12];
  bool fastDirect;
  bool skipRender;   // draw nothing (frames that are never shown)
  uint8_t briLut[32];
  int briLutFor;
  void (*frameStartHook)(void* user);   // called as each picture starts (line 1)
  void* frameStartUser;
  // Optional widescreen margin tile provider (screen x < 0 or x >= 256):
  // returns >= 0 for a SNES tilemap word, -1 to use native VRAM, -2 to blank/clip to black.
  int (*wideTileHook)(void* user, int layer, int screenX, int screenY);
  void* wideTileUser;
  // Optional battle HUD / window-band override hook (not part of save states).
  // Returns true to render [keepLeft, keepRight) with current scanline registers and
  // everything outside [keepLeft, keepRight) (including widescreen margins) with line-1 battlefield registers.
  bool (*battleBandHook)(void* user, int line, int* keepLeft, int* keepRight);
  void* battleBandUser;
  PpuLineState baseLineState;
  bool hasBaseLineState;
  uint8_t wideClipLine[PPU_WIDE_W];
  uint8_t wideWrap;     // BG layers (bit per layer) allowed to wrap into the margins (battle backgrounds)
  bool wideBackdrop;    // the frame is one colour (a fade/flash): margins show the backdrop too
  uint8_t textLayer;    // the layer the BG3 masks above hide (2 = BG3; 0 = BG1 in the game's mode-0 battles)
  uint8_t forceMain;    // BG layers (bit per layer) drawn on every line whatever the game sets (battle letterbox)
  bool noStdOutput;   // skip pixelBuffer (only widePixels is used by the eb-thor engine)
  // Screen centre of every sprite drawn this frame (sprCx = -1000 if not drawn).
  int16_t sprCx[128], sprCy[128];
  // RAM snapshot for the frame being drawn, with the BG1 scroll used to draw it,
  // so frontend code sees game state that matches the drawn frame.
  const uint8_t* snapSrc;
  uint32_t snapAdr[2];
  uint16_t snapLen[2];
  uint8_t snapBuf[2][512];
  uint8_t snapNext[2][512];   // taken at vblank, becomes snapBuf when the next frame starts
  uint16_t snapH, snapV;      // BG1 scroll the frame was drawn with (after scrollFix)
  // Game camera position in RAM (0 = unused), sampled at vblank, and the correction
  // applied to BG1/BG2 scroll for the frame being drawn.
  uint32_t camAdrX, camAdrY;
  int camNextX, camNextY;
  int scrollFixX, scrollFixY;
  int rawFixX, rawFixY;      // how far the drawn frame lags the camera, unclamped (diagnostics)
};

enum { ppu_pixelOutputFormatXBGR = 0, ppu_pixelOutputFormatBGRX = 1 };

Ppu* ppu_init(Snes* snes);
void ppu_free(Ppu* ppu);
void ppu_reset(Ppu* ppu);
void ppu_handleState(Ppu* ppu, StateHandler* sh);
bool ppu_checkOverscan(Ppu* ppu);
void ppu_handleVblank(Ppu* ppu);
void ppu_handleFrameStart(Ppu* ppu);
void ppu_runLine(Ppu* ppu, int line);
void ppu_renderMapLayers(Ppu* ppu, uint32_t* out, int x0, int y0, int step, int cols, int rows);
uint8_t ppu_read(Ppu* ppu, uint8_t adr);
void ppu_write(Ppu* ppu, uint8_t adr, uint8_t val);
void ppu_putPixels(Ppu* ppu, uint8_t* pixels);
void ppu_setPixelOutputFormat(Ppu* ppu, int pixelOutputFormat);

#endif
