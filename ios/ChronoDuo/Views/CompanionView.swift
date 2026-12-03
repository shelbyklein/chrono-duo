import SwiftUI
import UIKit

/// The second screen, drawn like the game's own menus: its 8x8 font (read from the ROM),
/// silver-framed stone windows on the tan stone backdrop, the focused window lit.
/// Party status, items and the journey so far, read live from the game.
struct CompanionView: View {
    @Bindable var session: EmulatorSession

    @State private var scroll = 0
    @State private var dragStartScroll: Int? = nil
    @State private var selectedMember = 0      // character id shown in the status page
    @State private var itemKind: ItemKind = .use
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
        }
    }

    private func render(width: Int, height: Int) -> RenderedFrame {
        let _ = CTPixelFont.shared.revision
        var r = CompanionRenderer(width: width, height: height, game: session.game,
                                  tab: session.companionTab, selectedMember: selectedMember,
                                  itemKind: itemKind, revealEnemyHP: session.revealEnemyHP,
                                  era: session.game.map { EraTracker.shared.era(for: $0) } ?? "",
                                  scroll: scroll, atb: atb)
        return r.render()
    }
}

// MARK: - Hit testing

enum HitAction {
    case tab(CompanionTab)
    case member(Int)
    case itemKind(ItemKind)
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
    let revealEnemyHP: Bool
    let era: String
    let scroll: Int
    let atb: AtbTracker

    private var hits: [HitRegion] = []
    private let font = CTPixelFont.shared
    private let line = 10

    init(width: Int, height: Int, game: CTGameSnapshot?, tab: CompanionTab, selectedMember: Int,
         itemKind: ItemKind, revealEnemyHP: Bool, era: String, scroll: Int, atb: AtbTracker) {
        self.width = width
        self.height = height
        self.game = game
        self.tab = tab
        self.selectedMember = selectedMember
        self.itemKind = itemKind
        self.revealEnemyHP = revealEnemyHP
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
        case .journey:
            contentH = drawJourney(&content, g)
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
        for (i, t) in tabs.enumerated() {
            let x = i * w
            let tw = i == tabs.count - 1 ? width - x : w
            let on = t == tab
            c.gameWindow(x, y, tw, h, lit: on)
            let label = t.title.uppercased()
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
            text(&c, "\(e.slot + 1)", ex + inset, ly)
            let barX = ex + inset + 12
            if revealEnemyHP {
                let numStr = num(e.hp, 5)
                let barW = ew - inset * 2 - 12 - font.measure(numStr) - 4
                bar(&c, x: barX, y: ly + 2, w: barW, frac: e.maxHp > 0 ? Double(e.hp) / Double(e.maxHp) : 0, color: 0xe84848)
                textRight(&c, numStr, right: ex + ew - inset, ly)
            } else {
                text(&c, e.hp > 0 ? "???" : "-", barX, ly, e.hp > 0 ? CTTheme.textWhite : CTTheme.textGrey)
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

    // MARK: Journey

    private func drawJourney(_ c: inout CTPixelCanvas, _ g: CTGameSnapshot) -> Int {
        let cols = chars(forWidth: width)
        let right = width - inset
        let locLines = wrap(g.locationName.isEmpty ? "-" : g.locationName, cols)
        let topRows = 1 + locLines.count + 1 + 3
        let h1 = inset * 2 + line * topRows - 2
        c.gameWindow(0, 0, width, h1, lit: false)
        var row = 0
        text(&c, fit(era.isEmpty ? "Somewhere in time" : era, cols), inset, inset - 1 + row * line, CTTheme.textGold)
        row += 1
        for l in locLines {
            text(&c, l, inset, inset - 1 + row * line)
            row += 1
        }
        row += 1 // blank separator
        text(&c, "TIME", inset, inset - 1 + row * line, CTTheme.textGrey)
        textRight(&c, timeString(g.playSeconds), right: right, inset - 1 + row * line)
        row += 1
        text(&c, "GOLD", inset, inset - 1 + row * line, CTTheme.textGrey)
        textRight(&c, "\(g.gold)G", right: right, inset - 1 + row * line)
        row += 1
        text(&c, "ITEMS", inset, inset - 1 + row * line, CTTheme.textGrey)
        textRight(&c, "\(g.items.count)", right: right, inset - 1 + row * line)

        let everyone = g.party + g.reserve
        let h2 = inset * 2 + line * (everyone.count + 1) - 2
        c.gameWindow(0, h1, width, h2, lit: false)
        text(&c, "COMPANIONS", inset, h1 + inset - 1, CTTheme.textGrey)
        for (i, m) in everyone.enumerated() {
            let ly = h1 + inset - 1 + line * (i + 1)
            let leftStr = pad(m.name, 6) + "LV" + num(m.level, 2)
            let statsStr = cols >= 50
                ? "PWR " + num(m.power, 2) + "  MAG " + num(m.magic, 2) + "  SPD " + num(m.speed, 2) + "  ATK " + num(m.attack, 3) + "  DEF " + num(m.defense, 3)
                : "PWR " + num(m.power, 2) + "  MAG " + num(m.magic, 2) + "  SPD " + num(m.speed, 2)
            text(&c, leftStr, inset, ly)
            textRight(&c, fit(statsStr, max(0, cols - leftStr.count - 1)), right: right, ly)
        }
        return h1 + h2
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
