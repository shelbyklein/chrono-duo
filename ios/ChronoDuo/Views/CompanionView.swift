import SwiftUI
import UIKit

/// The second screen, drawn like the game's own menus: its 8x8 font (read from the ROM),
/// silver-framed stone windows on the tan stone backdrop, the focused window lit.
/// Party status, items and the journey so far, read live from the game.
struct CompanionView: View {
    @Bindable var session: EmulatorSession

    @State private var scroll = 0
    @State private var dragStartScroll: Int? = nil
    @State private var selectedMember = 0      // character id shown in status / tech
    @State private var itemKind: ItemKind = .use
    @State private var techKind: TechKind = .single
    @State private var atb = AtbTracker()

    var body: some View {
        GeometryReader { geo in
            let px = pixelSize(for: geo.size)
            let w = max(120, Int(geo.size.width / px))
            let h = max(80, Int(geo.size.height / px))
            let frame = render(width: w, height: h)
            ZStack {
                if let cg = frame.image {
                    Image(decorative: cg, scale: 1, orientation: .up)
                        .interpolation(.none)
                        .antialiased(false)
                        .resizable()
                        .frame(width: CGFloat(w) * px, height: CGFloat(h) * px)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if dragStartScroll == nil { dragStartScroll = scroll }
                        if abs(v.translation.height) > 6, let start = dragStartScroll {
                            scroll = clampScroll(start - Int(v.translation.height / px), frame.maxScroll)
                        }
                    }
                    .onEnded { v in
                        dragStartScroll = nil
                        if abs(v.translation.height) <= 6 && abs(v.translation.width) <= 6 {
                            let p = (x: Int(v.location.x / px), y: Int(v.location.y / px))
                            if let hit = frame.hits.last(where: { $0.contains(p.x, p.y) }) {
                                handle(hit.action)
                            }
                        }
                        session.noteInputActivity()
                    }
            )
            .onChange(of: session.companionTab) { _, _ in scroll = 0 }
            .onChange(of: session.companionScrollRequest) { old, new in
                scroll = clampScroll(scroll + (new - old) * 24, frame.maxScroll)
            }
        }
    }

    /// Whole device pixels per game pixel: crisp ~10.7 pt glyphs on Duo (4 dev px @3x),
    /// stepping down to 1.0 pt only on tight panes so text stays compact and legible.
    private func pixelSize(for size: CGSize) -> CGFloat {
        let scale = UIScreen.main.scale
        let preferred = max(2, floor(scale * 1.35))
        let maxByWidth = floor(size.width * scale / 280)
        let maxByHeight = floor(size.height * scale / 140)
        let dev = max(scale, min(preferred, min(maxByWidth, maxByHeight)))
        return dev / scale
    }

    private func clampScroll(_ v: Int, _ maxScroll: Int) -> Int { max(0, min(maxScroll, v)) }

    private func handle(_ action: HitAction) {
        switch action {
        case .tab(let t):
            session.companionTab = t
            session.haptics.play(.tick)
        case .member(let id):
            selectedMember = id
            session.haptics.play(.tick)
        case .itemKind(let k):
            itemKind = k
            scroll = 0
            session.haptics.play(.tick)
        case .techKind(let k):
            techKind = k
            scroll = 0
            session.haptics.play(.tick)
        case .openGameMenu:
            session.gamepad.pulseButton(.X)
            session.haptics.play(.click)
        case .setControlMode(let mode):
            session.controlMode = mode
            session.haptics.play(.tick)
        case .setFastForwardSpeed(let speed):
            session.fastForwardSpeed = speed
            session.haptics.play(.tick)
        case .setRevealEnemyHP(let show):
            session.revealEnemyHP = show
            session.haptics.play(.tick)
        case .setWidescreen(let on):
            session.widescreen = on
            session.haptics.play(.tick)
        case .setCoverPortrait43(let on):
            session.coverPortrait43 = on
            session.haptics.play(.tick)
        case .setHideBattleHud(let hide):
            session.hideBattleHud = hide
            session.haptics.play(.tick)
        case .setCRTFilter(let filter):
            session.crtFilter = filter
            session.haptics.play(.tick)
        case .setAutoRun(let on):
            session.autoRun = on
            session.haptics.play(.tick)
        case .setSwapScreens(let swapped):
            session.swapScreens = swapped
            session.haptics.play(.tick)
        case .openQuickMenu:
            session.presentQuickMenu = true
            session.haptics.play(.tick)
        case .saveSlot(let slot):
            session.saveState(slot)
        case .loadSlot(let slot):
            session.loadState(slot)
            session.haptics.play(.click)
        }
    }

    private func render(width: Int, height: Int) -> RenderedFrame {
        let _ = CTPixelFont.shared.revision
        var r = CompanionRenderer(width: width, height: height, game: session.game,
                                  tab: session.companionTab, selectedMember: selectedMember,
                                  itemKind: itemKind, techKind: techKind,
                                  revealEnemyHP: session.revealEnemyHP,
                                  widescreen: session.widescreen,
                                  coverPortrait43: session.coverPortrait43,
                                  hideBattleHud: session.hideBattleHud,
                                  crtFilter: session.crtFilter,
                                  autoRun: session.autoRun,
                                  controlMode: session.controlMode,
                                  fastForwardSpeed: session.fastForwardSpeed,
                                  swapScreens: session.swapScreens,
                                  stateSlotsUsed: session.stateSlotsUsed,
                                  era: session.game.map { EraTracker.shared.era(for: $0) } ?? "",
                                  scroll: scroll, atb: atb)
        return r.render()
    }
}

// MARK: - Hit testing

enum TechKind: String, CaseIterable, Identifiable {
    case single = "1-TEC", dual = "2-TEC", triple = "3-TEC"
    var id: String { rawValue }
}

enum HitAction {
    case tab(CompanionTab)
    case member(Int)
    case itemKind(ItemKind)
    case techKind(TechKind)
    case openGameMenu
    case setControlMode(ControlMode)
    case setFastForwardSpeed(Int)
    case setRevealEnemyHP(Bool)
    case setWidescreen(Bool)
    case setCoverPortrait43(Bool)
    case setHideBattleHud(Bool)
    case setCRTFilter(CRTFilter)
    case setAutoRun(Bool)
    case setSwapScreens(Bool)
    case openQuickMenu
    case saveSlot(Int)
    case loadSlot(Int)
}

struct HitRegion {
    let x: Int, y: Int, w: Int, h: Int
    let action: HitAction
    func contains(_ px: Int, _ py: Int) -> Bool { px >= x && py >= y && px < x + w && py < y + h }
}

struct RenderedFrame {
    let image: CGImage?
    let hits: [HitRegion]
    let maxScroll: Int
}

/// ATB counts toward the turn; remembers the fullest reading per member this battle
/// so the gauge can show how far along it is.
final class AtbTracker {
    private var peak: [Int: Int] = [:]
    func fraction(id: Int, value: Int) -> Double {
        if value < 0 { peak[id] = nil; return 0 }
        let p = max(peak[id] ?? 1, value, 1)
        peak[id] = p
        return 1 - Double(value) / Double(p)
    }
    func reset() { peak.removeAll() }
}

// MARK: - Era

/// Remembers which era the party was last in on a world map, so interiors can show it too.
final class EraTracker {
    static let shared = EraTracker()
    private var last = UserDefaults.standard.string(forKey: "ChronoLastEra") ?? ""

    func era(for g: CTGameSnapshot) -> String {
        let names = [0x1F0: "1000 A.D.", 0x1F1: "600 A.D.", 0x1F2: "2300 A.D.", 0x1F3: "65000000 B.C.",
                     0x1F4: "12000 B.C.", 0x1F5: "12000 B.C.", 0x1F6: "2300 A.D.", 0x1F7: "1999 A.D."]
        if let e = names[g.location] {
            if e != last {
                last = e
                UserDefaults.standard.set(e, forKey: "ChronoLastEra")
            }
            return e
        }
        let n = g.locationName
        if n.contains("End of Time") { return "End of Time" }
        if n.contains("(Present)") { return "1000 A.D." }
        if n.contains("(Middle Ages)") { return "600 A.D." }
        if n.contains("(Future)") { return "2300 A.D." }
        if n.contains("(Prehistoric)") { return "65000000 B.C." }
        for key in ["Zeal", "Ocean Palace", "Enhasa", "Kajar", "Mt. Woe", "Algetty", "Terra Cave", "Blackbird", "Skyway", "Land Bridge", "Last Village", "Commons", "North Cape"] where n.contains(key) {
            return "12000 B.C."
        }
        return last
    }
}

// MARK: - Items

enum ItemKind: String, CaseIterable, Identifiable {
    case use = "Item", key = "Key", weapon = "Wpn", armor = "Armr", helm = "Helm", acc = "Acc"
    var id: String { rawValue }

    static func of(_ id: Int) -> ItemKind {
        switch id {
        case 0x01...0x5A: return .weapon
        case 0x5B...0x7B: return .armor
        case 0x7C...0x94: return .helm
        case 0x95...0xBC: return .acc
        case 0xBD...0xCF: return .use
        default: return .key
        }
    }
}

// MARK: - Renderer

private struct CompanionRenderer {
    let width: Int
    let height: Int
    let game: CTGameSnapshot?
    let tab: CompanionTab
    let selectedMember: Int
    let itemKind: ItemKind
    let techKind: TechKind
    let revealEnemyHP: Bool
    let widescreen: Bool
    let coverPortrait43: Bool
    let hideBattleHud: Bool
    let crtFilter: CRTFilter
    let autoRun: Bool
    let controlMode: ControlMode
    let fastForwardSpeed: Int
    let swapScreens: Bool
    let stateSlotsUsed: [Bool]
    let era: String
    let scroll: Int
    let atb: AtbTracker

    private var hits: [HitRegion] = []
    private let font = CTPixelFont.shared
    private let line = 10

    init(width: Int, height: Int, game: CTGameSnapshot?, tab: CompanionTab, selectedMember: Int,
         itemKind: ItemKind, techKind: TechKind, revealEnemyHP: Bool, widescreen: Bool, coverPortrait43: Bool, hideBattleHud: Bool, crtFilter: CRTFilter, autoRun: Bool,
         controlMode: ControlMode, fastForwardSpeed: Int, swapScreens: Bool, stateSlotsUsed: [Bool],
         era: String, scroll: Int, atb: AtbTracker) {
        self.width = width
        self.height = height
        self.game = game
        self.tab = tab
        self.selectedMember = selectedMember
        self.itemKind = itemKind
        self.techKind = techKind
        self.revealEnemyHP = revealEnemyHP
        self.widescreen = widescreen
        self.coverPortrait43 = coverPortrait43
        self.hideBattleHud = hideBattleHud
        self.crtFilter = crtFilter
        self.autoRun = autoRun
        self.controlMode = controlMode
        self.fastForwardSpeed = fastForwardSpeed
        self.swapScreens = swapScreens
        self.stateSlotsUsed = stateSlotsUsed
        self.era = era
        self.scroll = scroll
        self.atb = atb
    }

    // Window interior: 3 px frame + 3 px padding.
    private let inset = 6

    mutating func render() -> RenderedFrame {
        var c = CTPixelCanvas(width: width, height: height)
        c.stone(0, 0, width, height, palette: CTTheme.stoneBackdrop)

        guard let g = game, g.inGame else {
            drawTitle(&c)
            return RenderedFrame(image: c.makeCGImage(), hits: hits, maxScroll: 0)
        }

        // Fixed header: where, when, gold; then the tabs.
        let headerH = inset + line * 2 + 3
        drawHeader(&c, g, h: headerH)
        let tabsY = headerH
        let tabsH = inset + 8 + 5
        drawTabs(&c, y: tabsY, h: tabsH)
        let top = tabsY + tabsH

        // Scrolling content, drawn into its own canvas and clipped below the tabs.
        var content = CTPixelCanvas(width: width, height: 1200)
        var contentHits: [HitRegion] = []
        let contentH: Int
        switch tab {
        case .party:
            contentH = g.scene == .battle
                ? drawBattle(&content, g, hits: &contentHits)
                : drawParty(&content, g, hits: &contentHits)
        case .items:
            contentH = drawItems(&content, g, hits: &contentHits)
        case .tech:
            contentH = drawTech(&content, g, hits: &contentHits)
        case .order:
            contentH = drawOrder(&content, g, hits: &contentHits)
        case .config:
            contentH = drawConfig(&content, hits: &contentHits)
        case .save:
            contentH = drawSave(&content, g, hits: &contentHits)
        }
        let viewH = height - top
        let maxScroll = max(0, contentH - viewH)
        let s = min(scroll, maxScroll)
        c.blit(content, dx: 0, dy: top - s, clip: (0, top, width, viewH))
        for h in contentHits {
            let y = h.y + top - s
            if y + h.h > top {
                hits.append(HitRegion(x: h.x, y: max(top, y), w: h.w, h: h.h - max(0, top - y), action: h.action))
            }
        }
        if maxScroll > 0 { drawScrollMarks(&c, top: top, viewH: viewH, s: s, maxScroll: maxScroll) }
        return RenderedFrame(image: c.makeCGImage(), hits: hits, maxScroll: maxScroll)
    }

    // MARK: Text helpers

    private func text(_ c: inout CTPixelCanvas, _ s: String, _ x: Int, _ y: Int,
                      _ pal: (UInt32, UInt32, UInt32) = CTTheme.textWhite) {
        font.drawGame(s, at: x, y: y, palette: pal, into: &c)
    }

    private func textRight(_ c: inout CTPixelCanvas, _ s: String, right: Int, _ y: Int,
                           _ pal: (UInt32, UInt32, UInt32) = CTTheme.textWhite) {
        font.drawGame(s, at: right - font.measure(s), y: y, palette: pal, into: &c)
    }

    private func fit(_ s: String, _ chars: Int) -> String {
        chars <= 0 ? "" : (s.count <= chars ? s : String(s.prefix(chars)))
    }

    private func pad(_ s: String, _ n: Int) -> String {
        s.count >= n ? s : s + String(repeating: " ", count: n - s.count)
    }

    private func num(_ v: Int, _ width: Int) -> String {
        let s = String(v)
        return s.count >= width ? s : String(repeating: " ", count: width - s.count) + s
    }

    private func chars(forWidth w: Int) -> Int { max(0, (w - inset * 2) / 8) }

    // MARK: Header and tabs

    private mutating func drawHeader(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, h: Int) {
        c.gameWindow(0, 0, width, h, lit: false)
        let gold = "\(g.gold)G"
        let time = "TIME " + timeString(g.playSeconds)
        let right = width - inset
        textRight(&c, gold, right: right, inset - 1)
        textRight(&c, time, right: right, inset - 1 + line)
        let room = chars(forWidth: width) - max(gold.count, time.count) - 1
        text(&c, fit(g.locationName.isEmpty ? "-" : g.locationName, room), inset, inset - 1)
        text(&c, fit(era, room), inset, inset - 1 + line, CTTheme.textGrey)
    }

    private mutating func drawTabs(_ c: inout CTPixelCanvas, y: Int, h: Int) {
        let tabs = CompanionTab.allCases
        let w = width / tabs.count
        let useShort = w < 60
        for (i, t) in tabs.enumerated() {
            let x = i * w
            let tw = i == tabs.count - 1 ? width - x : w
            let on = t == tab
            c.gameWindow(x, y, tw, h, lit: on)
            let label = useShort ? t.shortTitle : t.title.uppercased()
            text(&c, label, x + (tw - font.measure(label)) / 2, y + (h - 8) / 2, on ? CTTheme.textWhite : CTTheme.textGrey)
            hits.append(HitRegion(x: x, y: y, w: tw, h: h, action: .tab(t)))
        }
    }

    private func timeString(_ s: Int) -> String {
        String(format: "%02d:%02d", s / 3600, (s / 60) % 60)
    }

    private func drawScrollMarks(_ c: inout CTPixelCanvas, top: Int, viewH: Int, s: Int, maxScroll: Int) {
        // The game's little up/down arrows at the right edge.
        let x = width - 10
        if s > 0 { arrow(&c, x: x, y: top + 3, up: true) }
        if s < maxScroll { arrow(&c, x: x, y: top + viewH - 7, up: false) }
    }

    private func arrow(_ c: inout CTPixelCanvas, x: Int, y: Int, up: Bool) {
        for i in 0..<4 {
            let row = up ? i : 3 - i
            c.fill(x + 3 - i, y + row + 1, i * 2 + 1, 1, color: CTTheme.textWhite.0)
            c.fill(x + 3 - i, y + row, i * 2 + 1, 1, color: 0xf8f8f8)
        }
    }

    // MARK: Party (field)

    private func hpPalette(_ m: CTMemberInfo) -> (UInt32, UInt32, UInt32) {
        if m.maxHp > 0 && m.hp == 0 { return CTTheme.textRed }
        if m.maxHp > 0 && m.hp * 4 <= m.maxHp { return CTTheme.textGold }
        return CTTheme.textWhite
    }

    private func drawParty(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, hits: inout [HitRegion]) -> Int {
        let everyone = g.party + g.reserve
        let selected = everyone.first(where: { $0.characterId == selectedMember }) ?? g.party.first
        let twoColumns = width >= 270
        let leftW = twoColumns ? min(width / 2, max(12 * 8 + inset * 2 + 4, width * 36 / 100)) : width
        let memberH = inset + line * 4 + 3
        var y = 0
        for m in g.party {
            let on = m.characterId == selected?.characterId
            c.gameWindow(0, y, leftW, memberH, lit: on)
            let right = leftW - inset
            let y0 = y + inset - 1
            text(&c, fit(m.name, 7), inset, y0, on ? CTTheme.textGold : CTTheme.textWhite)
            textRight(&c, "LV" + num(m.level, 2), right: right, y0)
            text(&c, "HP", inset, y0 + line, CTTheme.textGrey)
            textRight(&c, "\(m.hp)/\(m.maxHp)", right: right, y0 + line, hpPalette(m))
            text(&c, "MP", inset, y0 + line * 2, CTTheme.textGrey)
            textRight(&c, "\(m.mp)/\(m.maxMp)", right: right, y0 + line * 2)
            text(&c, CTPixelFont.icon(0x20) + " \(m.attack)", inset, y0 + line * 3)
            textRight(&c, CTPixelFont.icon(0x2E) + " \(m.defense)", right: right, y0 + line * 3)
            hits.append(HitRegion(x: 0, y: y, w: leftW, h: memberH, action: .member(m.characterId)))
            y += memberH
        }
        var bottom = y
        if let sel = selected {
            if twoColumns {
                let h = drawStatus(&c, sel, x: leftW, y: 0, w: width - leftW, minHeight: y)
                bottom = max(bottom, h)
            } else {
                bottom += drawStatus(&c, sel, x: 0, y: bottom, w: width)
            }
        }
        if !g.reserve.isEmpty {
            bottom += drawReserve(&c, g.reserve, y: bottom, selected: selected?.characterId ?? -1, hits: &hits)
        }
        return bottom
    }

    /// The status page, laid out like the game's: equipment with icons, stats, EXP.
    private func drawStatus(_ c: inout CTPixelCanvas, _ m: CTMemberInfo, x: Int, y: Int, w: Int, minHeight: Int = 0) -> Int {
        let cols = chars(forWidth: w)
        func pair(_ a: String, _ av: Int, _ b: String, _ bv: Int) -> String {
            pad(a, 5) + num(av, 3) + " " + pad(b, 6) + num(bv, 3)
        }
        let equip = [
            (m.weaponIcon, m.weapon),
            (m.helmetIcon, m.helmet),
            (m.armorIcon, m.armor),
            (m.accessoryIcon, m.accessory),
        ]
        let stats = [
            pair("PWR.", m.power, "ATK.", m.attack),
            pair("SPD.", m.speed, "DEF.", m.defense),
            pair("HIT", m.hit, "EV.", m.evade),
            pair("MAG.", m.magic, "STAM.", m.stamina),
            pad("MDEF", 5) + num(m.magicDefense, 3),
        ]

        // Wide layout (Duo portrait): equipment + EXP on the left, stats on the right.
        if cols >= 34 {
            let naturalH = inset * 2 + line * 8 - 2
            let h = max(minHeight, naturalH)
            c.gameWindow(x, y, w, h, lit: false)
            let y0 = y + inset - 1
            let right = x + w - inset
            let level = "LEVEL" + num(m.level, 3)
            text(&c, fit(m.name, max(0, cols - level.count - 1)), x + inset, y0, CTTheme.textGold)
            textRight(&c, level, right: right, y0)
            text(&c, "HP \(m.hp)/\(m.maxHp)", x + inset, y0 + line, hpPalette(m))
            textRight(&c, "MP \(m.mp)/\(m.maxMp)", right: right, y0 + line)

            let extraRows = max(0, (h - naturalH) / line)
            let bodyStart = 2 + (extraRows >= 1 ? 1 : 0)
            let expStart = bodyStart + 4 + (extraRows >= 2 ? 1 : 0)

            let statCols = 18
            let equipCols = max(10, cols - statCols - 2)
            let statX = right - statCols * 8
            for (i, (icon, name)) in equip.enumerated() {
                let s = CTPixelFont.icon(icon) + (name.isEmpty ? "-" : name)
                text(&c, fit(s, equipCols), x + inset, y0 + line * (bodyStart + i))
            }
            for (i, s) in stats.enumerated() {
                text(&c, s, statX, y0 + line * (bodyStart + i))
            }
            text(&c, "EXP", x + inset, y0 + line * expStart, CTTheme.textGrey)
            text(&c, "\(m.exp)", x + inset + 5 * 8, y0 + line * expStart)
            text(&c, "NEXT", x + inset, y0 + line * (expStart + 1), CTTheme.textGrey)
            text(&c, "\(m.expNext)", x + inset + 5 * 8, y0 + line * (expStart + 1))
            let tpLabel = m.techsLearned >= 8 ? "MAX" : "\(m.tpNext)"
            text(&c, "TP NEXT", statX, y0 + line * (expStart + 1), CTTheme.textGrey)
            textRight(&c, tpLabel, right: right, y0 + line * (expStart + 1), m.techsLearned >= 8 ? CTTheme.textGold : CTTheme.textWhite)
            return h
        }

        var lines: [String] = [""]   // name / level drawn separately
        lines.append("HP \(m.hp)/\(m.maxHp) MP \(m.mp)/\(m.maxMp)")
        for (icon, name) in equip {
            lines.append(CTPixelFont.icon(icon) + (name.isEmpty ? "-" : name))
        }
        lines.append(contentsOf: stats)
        lines.append(pad("EXP", 6) + num(m.exp, 9))
        lines.append(pad("NEXT", 6) + num(m.expNext, 9))
        let h = max(minHeight, inset * 2 + line * lines.count - 2)
        c.gameWindow(x, y, w, h, lit: false)
        let level = "LEVEL" + num(m.level, 3)
        textRight(&c, level, right: x + w - inset, y + inset - 1)
        text(&c, fit(m.name, max(0, cols - level.count - 1)), x + inset, y + inset - 1, CTTheme.textGold)
        for (i, l) in lines.enumerated() where i > 0 {
            text(&c, fit(l, cols), x + inset, y + inset - 1 + i * line)
        }
        return h
    }

    private func drawReserve(_ c: inout CTPixelCanvas, _ members: [CTMemberInfo], y: Int, selected: Int,
                             hits: inout [HitRegion]) -> Int {
        let colW = width >= 270 ? width / 2 : width
        let perRow = width / colW
        let rows = (members.count + perRow - 1) / perRow
        let h = inset * 2 + line * (rows + 1) - 1
        c.gameWindow(0, y, width, h, lit: false)
        text(&c, "RESERVE", inset, y + inset - 1, CTTheme.textGrey)
        for (i, m) in members.enumerated() {
            let cx = (i % perRow) * colW
            let cy = y + inset - 1 + line * (1 + i / perRow)
            let pal = m.characterId == selected ? CTTheme.textGold : CTTheme.textWhite
            text(&c, fit(pad(m.name, 6) + "LV" + num(m.level, 2), chars(forWidth: colW)), cx + inset, cy, pal)
            hits.append(HitRegion(x: cx, y: cy - 1, w: colW, h: line + 1, action: .member(m.characterId)))
        }
        return h
    }

    // MARK: Battle

    private func drawBattle(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, hits: inout [HitRegion]) -> Int {
        let twoColumns = width >= 270
        let leftW = twoColumns ? min(width / 2, max(14 * 8 + inset * 2 + 4, width * 38 / 100)) : width
        let memberH = inset + line * 4 + 3
        var y = 0
        for m in g.party {
            let ko = m.maxHp > 0 && m.hp == 0
            let frac = atb.fraction(id: m.characterId, value: ko ? -1 : m.atb)
            let ready = !ko && m.atb == 0
            let right = leftW - inset
            let y0 = y + inset - 1
            c.gameWindow(0, y, leftW, memberH, lit: ready)
            text(&c, fit(m.name, 7), inset, y0, ko ? CTTheme.textRed : ready ? CTTheme.textGold : CTTheme.textWhite)
            if ko || ready {
                textRight(&c, ko ? "KO" : "READY", right: right, y0, ko ? CTTheme.textRed : CTTheme.textGold)
            }
            text(&c, "HP", inset, y0 + line, CTTheme.textGrey)
            textRight(&c, "\(m.hp)/\(m.maxHp)", right: right, y0 + line, hpPalette(m))
            text(&c, "MP", inset, y0 + line * 2, CTTheme.textGrey)
            textRight(&c, "\(m.mp)/\(m.maxMp)", right: right, y0 + line * 2)
            gauge(&c, x: inset, y: y0 + line * 3 + 1, w: leftW - inset * 2, frac: ko ? 0 : frac, ready: ready)
            y += memberH
        }
        let enemies = g.enemies
        let ex = twoColumns ? leftW : 0
        let ey = twoColumns ? 0 : y
        let ew = twoColumns ? width - leftW : width
        let rows = max(1, enemies.count)
        let eh = max(twoColumns ? y : 0, inset * 2 + line * (rows + 1) - 2)
        c.gameWindow(ex, ey, ew, eh, lit: false)
        let left = enemies.filter { $0.hp > 0 }.count
        text(&c, "ENEMIES", ex + inset, ey + inset - 1, CTTheme.textGrey)
        textRight(&c, "\(left)", right: ex + ew - inset, ey + inset - 1, CTTheme.textGrey)
        for (i, e) in enemies.enumerated() {
            let ly = ey + inset - 1 + line * (i + 1)
            let label = e.name.isEmpty ? "\(e.slot + 1)" : fit(e.name, 10)
            let dead = e.hp == 0
            text(&c, label, ex + inset, ly, dead ? CTTheme.textGrey : CTTheme.textWhite)
            let nameW = max(font.measure(label) + 4, 84)
            let barX = ex + inset + nameW
            if revealEnemyHP {
                let numStr = num(e.hp, 5)
                let numW = font.measure(numStr)
                let barW = ew - inset * 2 - nameW - numW - 4
                if barW >= 12 {
                    bar(&c, x: barX, y: ly + 2, w: barW, frac: e.maxHp > 0 ? Double(e.hp) / Double(e.maxHp) : 0, color: 0xe84848)
                }
                textRight(&c, numStr, right: ex + ew - inset, ly, dead ? CTTheme.textGrey : CTTheme.textWhite)
            } else {
                textRight(&c, dead ? "KO" : "???", right: ex + ew - inset, ly, dead ? CTTheme.textGrey : CTTheme.textWhite)
            }
        }
        return max(y, ey + eh)
    }

    private func gauge(_ c: inout CTPixelCanvas, x: Int, y: Int, w: Int, frac: Double, ready: Bool) {
        bar(&c, x: x, y: y + 1, w: w, frac: frac, color: ready ? 0xf8d860 : 0xd8e0f0)
    }

    private func bar(_ c: inout CTPixelCanvas, x: Int, y: Int, w: Int, frac: Double, color: UInt32) {
        guard w > 4 else { return }
        c.fill(x, y, w, 5, color: CTTheme.frameDark)
        c.fill(x + 1, y + 1, w - 2, 3, color: 0x101820)
        let fw = Int(Double(w - 2) * max(0, min(1, frac)))
        if fw > 0 {
            c.fill(x + 1, y + 1, fw, 3, color: color)
            c.fill(x + 1, y + 1, fw, 1, color: CTPixelFont.blend(color, 0xffffff, 0.45))
        }
    }

    // MARK: Items

    private func drawItems(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, hits: inout [HitRegion]) -> Int {
        let kinds = ItemKind.allCases
        let tabH = inset + 8 + 5
        let w = width / kinds.count
        for (i, k) in kinds.enumerated() {
            let x = i * w
            let tw = i == kinds.count - 1 ? width - x : w
            let on = k == itemKind
            c.gameWindow(x, 0, tw, tabH, lit: on)
            let label = fit(k.rawValue, chars(forWidth: tw))
            text(&c, label, x + (tw - font.measure(label)) / 2, (tabH - 8) / 2, on ? CTTheme.textWhite : CTTheme.textGrey)
            hits.append(HitRegion(x: x, y: 0, w: tw, h: tabH, action: .itemKind(k)))
        }
        let list = g.items.filter { ItemKind.of($0.itemId) == itemKind }
        let cols = width >= 270 ? 2 : 1
        let colW = (width - inset * 2) / cols
        let rows = max(1, (list.count + cols - 1) / cols)
        let h = inset * 2 + line * rows - 1
        c.gameWindow(0, tabH, width, h, lit: false)
        if list.isEmpty {
            text(&c, "None", inset, tabH + inset - 1, CTTheme.textGrey)
        }
        let nameChars = max(4, (colW - 16) / 8 - 3)
        for (i, it) in list.enumerated() {
            let col = i % cols
            let x = inset + col * colW
            let y = tabH + inset - 1 + (i / cols) * line
            text(&c, CTPixelFont.icon(it.icon) + fit(it.name, nameChars - (it.icon > 0 ? 1 : 0)), x, y)
            if itemKind != .key {
                let countRight = col == cols - 1 ? width - inset : x + colW - 14
                textRight(&c, ":" + num(it.count, 2), right: countRight, y)
            }
        }
        return tabH + h
    }

    // MARK: Tech (1-TEC, 2-TEC, 3-TEC)

    private func charName(_ id: Int, in g: CTGameSnapshot) -> String {
        let all = g.party + g.reserve
        if let m = all.first(where: { $0.characterId == id }) { return m.name }
        let fallback = ["Crono", "Marle", "Lucca", "Robo", "Frog", "Ayla", "Magus"]
        return id >= 0 && id < fallback.count ? fallback[id] : "?"
    }

    private func drawTech(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, hits: inout [HitRegion]) -> Int {
        let kinds = TechKind.allCases
        let tabH = inset + 8 + 5
        let w = width / kinds.count
        for (i, k) in kinds.enumerated() {
            let x = i * w
            let tw = i == kinds.count - 1 ? width - x : w
            let on = k == techKind
            c.gameWindow(x, 0, tw, tabH, lit: on)
            let label = k.rawValue
            text(&c, label, x + (tw - font.measure(label)) / 2, (tabH - 8) / 2, on ? CTTheme.textWhite : CTTheme.textGrey)
            hits.append(HitRegion(x: x, y: 0, w: tw, h: tabH, action: .techKind(k)))
        }
        switch techKind {
        case .single:
            return tabH + drawSingleTechs(&c, g, top: tabH, hits: &hits)
        case .dual:
            return tabH + drawComboTechs(&c, g, top: tabH, techs: g.dualTechs, title: "DOUBLE TECHS")
        case .triple:
            return tabH + drawComboTechs(&c, g, top: tabH, techs: g.tripleTechs, title: "TRIPLE TECHS")
        }
    }

    private func drawSingleTechs(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, top: Int, hits: inout [HitRegion]) -> Int {
        let everyone = g.party + g.reserve
        let selected = everyone.first(where: { $0.characterId == selectedMember }) ?? g.party.first
        let twoColumns = width >= 270
        let leftW = twoColumns ? min(width / 2, max(12 * 8 + inset * 2 + 4, width * 36 / 100)) : width
        let rowH = inset + line * 2 + 3
        var y = top
        for m in everyone {
            let on = m.characterId == selected?.characterId
            c.gameWindow(0, y, leftW, rowH, lit: on)
            let right = leftW - inset
            let y0 = y + inset - 1
            text(&c, fit(m.name, 7), inset, y0, on ? CTTheme.textGold : CTTheme.textWhite)
            textRight(&c, "\(m.techsLearned)/8", right: right, y0, m.techsLearned >= 8 ? CTTheme.textGold : CTTheme.textGrey)
            text(&c, "MP \(m.mp)/\(m.maxMp)", inset, y0 + line, CTTheme.textGrey)
            let tpStr = m.techsLearned >= 8 ? "MAX" : "TP \(m.tpNext)"
            textRight(&c, tpStr, right: right, y0 + line, CTTheme.textGrey)
            hits.append(HitRegion(x: 0, y: y, w: leftW, h: rowH, action: .member(m.characterId)))
            y += rowH
        }
        guard let sel = selected else { return y - top }
        let rx = twoColumns ? leftW : 0
        let ry = twoColumns ? top : y
        let rw = twoColumns ? width - leftW : width
        let listRows = max(8, sel.singleTechs.count)
        let naturalH = inset * 2 + line * (listRows + 1) - 2
        let rh = max(twoColumns ? (y - top) : 0, naturalH)
        c.gameWindow(rx, ry, rw, rh, lit: false)
        let y0 = ry + inset - 1
        let right = rx + rw - inset
        text(&c, sel.name, rx + inset, y0, CTTheme.textGold)
        let nextStr = sel.techsLearned >= 8 ? "ALL LEARNED" : "NEXT \(sel.tpNext) TP"
        textRight(&c, nextStr, right: right, y0, CTTheme.textGrey)
        let nameCols = max(8, chars(forWidth: rw) - 6)
        for (i, t) in sel.singleTechs.enumerated() {
            let ly = y0 + line * (i + 1)
            if t.learned {
                let prefix = t.icon > 0 ? CTPixelFont.icon(t.icon) : " "
                text(&c, prefix + fit(t.name, nameCols), rx + inset, ly, CTTheme.textWhite)
                textRight(&c, "\(t.mp) MP", right: right, ly, CTTheme.textGrey)
            } else {
                text(&c, " " + fit(t.name.isEmpty ? "----------" : t.name, nameCols), rx + inset, ly, CTTheme.textGrey)
                textRight(&c, "--", right: right, ly, CTTheme.textGrey)
            }
        }
        return max(y, ry + rh) - top
    }

    private func drawComboTechs(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, top: Int,
                                techs: [CTTechInfo], title: String) -> Int {
        let activeIds = Set(g.party.map { $0.characterId })
        let inParty = techs.filter { t in
            let ids = t.memberIds.map { $0.intValue }
            return !ids.isEmpty && ids.allSatisfy { activeIds.contains($0) }
        }
        let otherLearned = techs.filter { t in
            guard t.learned else { return false }
            let ids = t.memberIds.map { $0.intValue }
            return !ids.allSatisfy { activeIds.contains($0) }
        }
        let right = width - inset
        let cols = chars(forWidth: width)

        // Active party combo techs window
        let activeRows = max(1, inParty.count) + 1
        let h1 = inset * 2 + line * activeRows - 2
        c.gameWindow(0, top, width, h1, lit: false)
        let y0 = top + inset - 1
        let learnedActive = inParty.filter { $0.learned }.count
        text(&c, "ACTIVE PARTY " + title, inset, y0, CTTheme.textGold)
        textRight(&c, "\(learnedActive)/\(inParty.count)", right: right, y0, CTTheme.textGrey)
        if inParty.isEmpty {
            text(&c, "Need more party members", inset, y0 + line, CTTheme.textGrey)
        } else {
            for (i, t) in inParty.enumerated() {
                let ly = y0 + line * (i + 1)
                let who = t.memberIds.map { charName($0.intValue, in: g) }.joined(separator: "+")
                let pal = t.learned ? CTTheme.textWhite : CTTheme.textGrey
                let nm = t.learned ? t.name : "(\(t.name))"
                text(&c, fit(nm, max(10, cols - who.count - 2)), inset, ly, pal)
                textRight(&c, who, right: right, ly, t.learned ? CTTheme.textGold : CTTheme.textGrey)
            }
        }

        if otherLearned.isEmpty { return h1 }

        // Reserve / other learned combo techs
        let h2 = inset * 2 + line * (otherLearned.count + 1) - 2
        c.gameWindow(0, top + h1, width, h2, lit: false)
        let y2 = top + h1 + inset - 1
        text(&c, "OTHER LEARNED", inset, y2, CTTheme.textGrey)
        for (i, t) in otherLearned.enumerated() {
            let ly = y2 + line * (i + 1)
            let who = t.memberIds.map { charName($0.intValue, in: g) }.joined(separator: "+")
            text(&c, fit(t.name, max(10, cols - who.count - 2)), inset, ly, CTTheme.textWhite)
            textRight(&c, who, right: right, ly, CTTheme.textGrey)
        }
        return h1 + h2
    }

    // MARK: Order (Exchange / Party Lineup)

    private func drawOrder(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, hits: inout [HitRegion]) -> Int {
        let twoColumns = width >= 270
        let leftW = twoColumns ? width / 2 : width
        let activeRows = max(1, g.party.count) * 2 + 1
        let reserveRows = max(1, g.reserve.count) * 2 + 1
        let h1 = inset * 2 + line * activeRows - 2
        let h2 = inset * 2 + line * reserveRows - 2
        let boxH = twoColumns ? max(h1, h2) : h1

        // Active party lineup
        c.gameWindow(0, 0, leftW, boxH, lit: false)
        let y0 = inset - 1
        let lRight = leftW - inset
        text(&c, "ACTIVE PARTY", inset, y0, CTTheme.textGold)
        for (i, m) in g.party.enumerated() {
            let ly = y0 + line * (1 + i * 2)
            let tag = i == 0 ? "1 LEAD " : "\(i + 1) "
            text(&c, tag + m.name, inset, ly, i == 0 ? CTTheme.textGold : CTTheme.textWhite)
            textRight(&c, "LV" + num(m.level, 2), right: lRight, ly)
            text(&c, "HP \(m.hp)/\(m.maxHp)", inset + 16, ly + line, hpPalette(m))
            textRight(&c, "MP \(m.mp)/\(m.maxMp)", right: lRight, ly + line, CTTheme.textGrey)
        }

        // Reserve roster
        let rx = twoColumns ? leftW : 0
        let ry = twoColumns ? 0 : boxH
        let rw = twoColumns ? width - leftW : width
        let rh = twoColumns ? boxH : h2
        c.gameWindow(rx, ry, rw, rh, lit: false)
        let ry0 = ry + inset - 1
        let rRight = rx + rw - inset
        text(&c, "RESERVE", rx + inset, ry0, CTTheme.textGrey)
        if g.reserve.isEmpty {
            text(&c, "No reserve members yet", rx + inset, ry0 + line, CTTheme.textGrey)
        } else {
            for (i, m) in g.reserve.enumerated() {
                let ly = ry0 + line * (1 + i * 2)
                text(&c, m.name, rx + inset, ly, CTTheme.textWhite)
                textRight(&c, "LV" + num(m.level, 2), right: rRight, ly)
                text(&c, "HP \(m.hp)/\(m.maxHp)", rx + inset, ly + line, hpPalette(m))
                textRight(&c, "MP \(m.mp)/\(m.maxMp)", right: rRight, ly + line, CTTheme.textGrey)
            }
        }

        let topBottom = twoColumns ? boxH : (boxH + rh)
        let btnH = inset + 8 + 7
        c.gameWindow(0, topBottom, width, btnH, lit: true)
        let btnLabel = "OPEN IN-GAME MENU (SWITCH / EQUIP)"
        text(&c, fit(btnLabel, chars(forWidth: width)),
             max(inset, (width - font.measure(fit(btnLabel, chars(forWidth: width)))) / 2),
             topBottom + (btnH - 8) / 2, CTTheme.textGold)
        hits.append(HitRegion(x: 0, y: topBottom, w: width, h: btnH, action: .openGameMenu))
        return topBottom + btnH
    }

    // MARK: Config (Interactive Settings)

    private func drawConfig(_ c: inout CTPixelCanvas, hits: inout [HitRegion]) -> Int {
        let rowH = inset + 8 + 7
        var y = 0

        func optionRow(_ title: String, choices: [(String, Bool, HitAction)]) {
            let labelW = min(width * 34 / 100, 12 * 8 + inset * 2)
            c.gameWindow(0, y, labelW, rowH, lit: false)
            text(&c, fit(title, chars(forWidth: labelW)), inset, y + (rowH - 8) / 2, CTTheme.textGrey)
            let remW = width - labelW
            let bw = remW / max(1, choices.count)
            for (i, ch) in choices.enumerated() {
                let bx = labelW + i * bw
                let cw = i == choices.count - 1 ? width - bx : bw
                c.gameWindow(bx, y, cw, rowH, lit: ch.1, accent: ch.1)
                let s = fit(ch.0, chars(forWidth: cw))
                text(&c, s, bx + (cw - font.measure(s)) / 2, y + (rowH - 8) / 2, ch.1 ? CTTheme.textGold : CTTheme.textWhite)
                hits.append(HitRegion(x: bx, y: y, w: cw, h: rowH, action: ch.2))
            }
            y += rowH
        }

        optionRow("CONTROLS", choices: [
            ("HYBRID", controlMode == .hybrid, .setControlMode(.hybrid)),
            ("TOUCH", controlMode == .touchScreen, .setControlMode(.touchScreen)),
            ("PAD", controlMode == .touchPad, .setControlMode(.touchPad)),
        ])
        optionRow("FAST-FWD", choices: [
            ("2X", fastForwardSpeed == 2, .setFastForwardSpeed(2)),
            ("3X", fastForwardSpeed == 3, .setFastForwardSpeed(3)),
            ("4X", fastForwardSpeed == 4, .setFastForwardSpeed(4)),
            ("6X", fastForwardSpeed == 6, .setFastForwardSpeed(6)),
        ])
        optionRow("WIDESCRN", choices: [
            ("ON", widescreen, .setWidescreen(true)),
            ("OFF", !widescreen, .setWidescreen(false)),
        ])
        optionRow("CVR 4:3", choices: [
            ("ON", coverPortrait43, .setCoverPortrait43(true)),
            ("OFF", !coverPortrait43, .setCoverPortrait43(false)),
        ])
        optionRow("BTL HUD", choices: [
            ("HIDE", hideBattleHud, .setHideBattleHud(true)),
            ("SHOW", !hideBattleHud, .setHideBattleHud(false)),
        ])
        optionRow("CRT", choices: CRTFilter.allCases.map { ($0.shortLabel, crtFilter == $0, .setCRTFilter($0)) })
        optionRow("AUTO RUN", choices: [
            ("ON", autoRun, .setAutoRun(true)),
            ("OFF", !autoRun, .setAutoRun(false)),
        ])
        optionRow("ENEMY HP", choices: [
            ("SHOW", revealEnemyHP, .setRevealEnemyHP(true)),
            ("HIDE", !revealEnemyHP, .setRevealEnemyHP(false)),
        ])
        optionRow("SCREENS", choices: [
            ("GAME TOP", !swapScreens, .setSwapScreens(false)),
            ("SWAPPED", swapScreens, .setSwapScreens(true)),
        ])

        // Bottom row: open full game settings / iOS options sheet
        let halfW = width / 2
        c.gameWindow(0, y, halfW, rowH, lit: false)
        let gLabel = fit("GAME CONFIG (X)", chars(forWidth: halfW))
        text(&c, gLabel, (halfW - font.measure(gLabel)) / 2, y + (rowH - 8) / 2, CTTheme.textWhite)
        hits.append(HitRegion(x: 0, y: y, w: halfW, h: rowH, action: .openGameMenu))

        c.gameWindow(halfW, y, width - halfW, rowH, lit: false)
        let mLabel = fit("ROM / IMPORT / RESET", chars(forWidth: width - halfW))
        text(&c, mLabel, halfW + (width - halfW - font.measure(mLabel)) / 2, y + (rowH - 8) / 2, CTTheme.textGold)
        hits.append(HitRegion(x: halfW, y: y, w: width - halfW, h: rowH, action: .openQuickMenu))
        y += rowH
        return y
    }

    // MARK: Save & Journey

    private func drawSave(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot, hits: inout [HitRegion]) -> Int {
        let rowH = inset + 8 + 7
        var y = 0

        // Quick save slots 1..3 (interactive right on the companion!)
        let btnW = min(68, max(44, width * 16 / 100))
        let infoW = width - btnW * 2
        for slot in 0..<3 {
            let used = slot < stateSlotsUsed.count && stateSlotsUsed[slot]
            c.gameWindow(0, y, infoW, rowH, lit: false)
            let ly = y + (rowH - 8) / 2
            text(&c, "QUICK SLOT \(slot + 1)", inset, ly, CTTheme.textWhite)
            textRight(&c, used ? "SAVED" : "EMPTY", right: infoW - inset, ly, used ? CTTheme.textGold : CTTheme.textGrey)

            c.gameWindow(infoW, y, btnW, rowH, lit: true)
            let sLbl = "SAVE"
            text(&c, sLbl, infoW + (btnW - font.measure(sLbl)) / 2, ly, CTTheme.textGold)
            hits.append(HitRegion(x: infoW, y: y, w: btnW, h: rowH, action: .saveSlot(slot)))

            let lx = infoW + btnW
            let lw = width - lx
            c.gameWindow(lx, y, lw, rowH, lit: false)
            let lLbl = "LOAD"
            text(&c, lLbl, lx + (lw - font.measure(lLbl)) / 2, ly, used ? CTTheme.textWhite : CTTheme.textGrey)
            if used {
                hits.append(HitRegion(x: lx, y: y, w: lw, h: rowH, action: .loadSlot(slot)))
            }
            y += rowH
        }

        // Journey summary + Companions below
        let cols = chars(forWidth: width)
        let right = width - inset
        let locLines = wrap(g.locationName.isEmpty ? "-" : g.locationName, cols)
        let topRows = 1 + locLines.count + 3
        let h1 = inset * 2 + line * topRows - 2
        c.gameWindow(0, y, width, h1, lit: false)
        var row = 0
        text(&c, fit(era.isEmpty ? "Somewhere in time" : era, cols), inset, y + inset - 1 + row * line, CTTheme.textGold)
        row += 1
        for l in locLines {
            text(&c, l, inset, y + inset - 1 + row * line)
            row += 1
        }
        text(&c, "TIME", inset, y + inset - 1 + row * line, CTTheme.textGrey)
        textRight(&c, timeString(g.playSeconds), right: right, y + inset - 1 + row * line)
        row += 1
        text(&c, "GOLD", inset, y + inset - 1 + row * line, CTTheme.textGrey)
        textRight(&c, "\(g.gold)G", right: right, y + inset - 1 + row * line)
        row += 1
        text(&c, "ITEMS", inset, y + inset - 1 + row * line, CTTheme.textGrey)
        textRight(&c, "\(g.items.count)", right: right, y + inset - 1 + row * line)
        y += h1

        let everyone = g.party + g.reserve
        let h2 = inset * 2 + line * (everyone.count + 1) - 2
        c.gameWindow(0, y, width, h2, lit: false)
        text(&c, "COMPANIONS", inset, y + inset - 1, CTTheme.textGrey)
        for (i, m) in everyone.enumerated() {
            let ly = y + inset - 1 + line * (i + 1)
            let leftStr = pad(m.name, 6) + "LV" + num(m.level, 2)
            let statsStr = cols >= 50
                ? "PWR " + num(m.power, 2) + "  MAG " + num(m.magic, 2) + "  SPD " + num(m.speed, 2) + "  ATK " + num(m.attack, 3) + "  DEF " + num(m.defense, 3)
                : "PWR " + num(m.power, 2) + "  MAG " + num(m.magic, 2) + "  SPD " + num(m.speed, 2)
            text(&c, leftStr, inset, ly)
            textRight(&c, fit(statsStr, max(0, cols - leftStr.count - 1)), right: right, ly)
        }
        return y + h2
    }

    private func wrap(_ s: String, _ cols: Int) -> [String] {
        guard cols > 0 else { return [] }
        var out: [String] = []
        var cur = ""
        for word in s.split(separator: " ") {
            let w = String(word)
            if cur.isEmpty { cur = w }
            else if cur.count + 1 + w.count <= cols { cur += " " + w }
            else { out.append(cur); cur = w }
        }
        if !cur.isEmpty { out.append(cur) }
        return out.map { fit($0, cols) }
    }

    // MARK: Title

    private mutating func drawTitle(_ c: inout CTPixelCanvas) {
        let cols = chars(forWidth: min(width, 260))
        let lines: [(String, (UInt32, UInt32, UInt32))] = [
            ("CHRONO DUO", CTTheme.textGold),
            ("", CTTheme.textWhite),
            ("Start a new game or", CTTheme.textWhite),
            ("continue a save.", CTTheme.textWhite),
            ("", CTTheme.textWhite),
            ("Your party, items and", CTTheme.textGrey),
            ("journey appear here.", CTTheme.textGrey),
        ]
        let w = min(width, max(cols, 22) * 8 + inset * 2)
        let h = inset * 2 + line * lines.count - 1
        let x = (width - w) / 2
        let y = max(0, (height - h) / 2)
        c.gameWindow(x, y, w, h, lit: false)
        for (i, l) in lines.enumerated() {
            let s = fit(l.0, chars(forWidth: w))
            text(&c, s, x + (w - font.measure(s)) / 2, y + inset - 1 + i * line, l.1)
        }
    }
}
