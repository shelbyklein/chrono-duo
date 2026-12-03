import SwiftUI

/// The second screen: party status, items and the journey so far, read live from the game.
/// During battle the party tab shows ATB gauges and the enemies.
struct CompanionView: View {
    @Bindable var session: EmulatorSession

    var body: some View {
        ZStack {
            LinearGradient(colors: [CTTheme.bg2, CTTheme.bg], startPoint: .top, endPoint: .bottom)
            if let g = session.game, g.inGame {
                VStack(spacing: 8) {
                    StatusStrip(game: g, era: EraTracker.shared.era(for: g))
                    TabStrip(tab: $session.companionTab) { session.noteInputActivity() }
                    Group {
                        switch session.companionTab {
                        case .party: PartyPanel(game: g, revealEnemyHP: session.revealEnemyHP)
                        case .items: ItemsPanel(game: g)
                        case .journey: JourneyPanel(game: g, era: EraTracker.shared.era(for: g))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .padding(10)
            } else {
                TitlePanel()
                    .padding(14)
            }
        }
        .clipped()
    }
}

// MARK: - Era

/// Remembers which era the party was last in on a world map, so interiors can show it too.
final class EraTracker {
    static let shared = EraTracker()
    private var last = UserDefaults.standard.string(forKey: "ChronoLastEra") ?? ""

    func era(for g: CTGameSnapshot) -> String {
        let names = [0x1F0: "1000 AD", 0x1F1: "600 AD", 0x1F2: "2300 AD", 0x1F3: "65,000,000 BC",
                     0x1F4: "12,000 BC", 0x1F5: "12,000 BC", 0x1F6: "2300 AD", 0x1F7: "1999 AD"]
        if let e = names[g.location] {
            if e != last {
                last = e
                UserDefaults.standard.set(e, forKey: "ChronoLastEra")
            }
            return e
        }
        let n = g.locationName
        if n.contains("End of Time") { return "End of Time" }
        if n.contains("(Present)") { return "1000 AD" }
        if n.contains("(Middle Ages)") { return "600 AD" }
        if n.contains("(Future)") { return "2300 AD" }
        if n.contains("(Prehistoric)") { return "65,000,000 BC" }
        return last
    }
}

// MARK: - Window chrome

/// The game's menu window look: a blue gradient panel in a silver frame.
struct CTWindow<Content: View>: View {
    var highlight = false
    var padding: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [CTTheme.panelHi, CTTheme.panel, Color(red: 0.06, green: 0.12, blue: 0.40)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(highlight ? CTTheme.accent : CTTheme.border.opacity(0.85), lineWidth: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 1)
                    .padding(2)
            )
    }
}

private extension Text {
    func ctLabel(_ size: CGFloat = 13, weight: Font.Weight = .bold) -> some View {
        self.font(.system(size: size, weight: weight, design: .rounded))
            .foregroundStyle(CTTheme.text)
            .shadow(color: .black.opacity(0.7), radius: 0, x: 1, y: 1)
    }
    func ctDim(_ size: CGFloat = 11) -> some View {
        self.font(.system(size: size, weight: .semibold, design: .rounded))
            .foregroundStyle(CTTheme.dim)
    }
}

func formatPlayTime(_ s: Int) -> String {
    String(format: "%d:%02d", s / 3600, (s / 60) % 60)
}

func characterColor(_ id: Int) -> Color {
    switch id {
    case 0: return Color(red: 0.92, green: 0.30, blue: 0.24)   // Crono
    case 1: return Color(red: 0.98, green: 0.80, blue: 0.35)   // Marle
    case 2: return Color(red: 0.62, green: 0.48, blue: 0.95)   // Lucca
    case 3: return Color(red: 0.85, green: 0.68, blue: 0.30)   // Robo
    case 4: return Color(red: 0.40, green: 0.78, blue: 0.40)   // Frog
    case 5: return Color(red: 0.98, green: 0.58, blue: 0.25)   // Ayla
    default: return Color(red: 0.70, green: 0.45, blue: 0.85)  // Magus
    }
}

// MARK: - Top strip and tabs

private struct StatusStrip: View {
    let game: CTGameSnapshot
    let era: String

    var body: some View {
        CTWindow(padding: 7) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(game.locationName.isEmpty ? "—" : game.locationName)
                        .ctLabel(14)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if !era.isEmpty {
                        Text(era).ctDim(10)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(game.gold)G").ctLabel(13).monospacedDigit()
                    Text(formatPlayTime(game.playSeconds)).ctDim(10).monospacedDigit()
                }
            }
        }
    }
}

private struct TabStrip: View {
    @Binding var tab: CompanionTab
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CompanionTab.allCases) { t in
                Button {
                    tab = t
                    onTap()
                } label: {
                    Text(t.title)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(tab == t ? CTTheme.bg : CTTheme.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(tab == t ? CTTheme.accent : CTTheme.panel.opacity(0.7))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(tab == t ? CTTheme.bright : CTTheme.border.opacity(0.4), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Bars

private struct StatBar: View {
    let value: Int
    let maxValue: Int
    let kind: Kind
    enum Kind { case hp, mp, atb, enemy }

    var body: some View {
        GeometryReader { geo in
            let f = maxValue > 0 ? CGFloat(min(max(value, 0), maxValue)) / CGFloat(maxValue) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.55))
                Capsule()
                    .fill(color(f))
                    .frame(width: max(f > 0 ? 4 : 0, geo.size.width * f))
            }
        }
        .frame(height: kind == .atb ? 5 : 7)
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
    }

    private func color(_ f: CGFloat) -> Color {
        switch kind {
        case .mp: return Color(red: 0.35, green: 0.70, blue: 1.0)
        case .atb: return f >= 1 ? CTTheme.accent : Color(red: 0.85, green: 0.85, blue: 0.95)
        case .enemy: return Color(red: 0.92, green: 0.30, blue: 0.30)
        case .hp:
            if f > 0.5 { return Color(red: 0.36, green: 0.86, blue: 0.45) }
            if f > 0.2 { return Color(red: 0.98, green: 0.80, blue: 0.30) }
            return Color(red: 0.95, green: 0.32, blue: 0.28)
        }
    }
}

// MARK: - Party

private struct PartyPanel: View {
    let game: CTGameSnapshot
    let revealEnemyHP: Bool

    var inBattle: Bool { game.scene == .battle }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 7) {
                ForEach(game.party, id: \.characterId) { m in
                    MemberCard(member: m, inBattle: inBattle)
                }
                if inBattle {
                    EnemiesCard(enemies: game.enemies, reveal: revealEnemyHP)
                } else if !game.reserve.isEmpty {
                    ReserveCard(members: game.reserve)
                }
            }
        }
    }
}

private struct MemberCard: View {
    let member: CTMemberInfo
    let inBattle: Bool

    var body: some View {
        let ko = member.hp == 0 && member.maxHp > 0
        CTWindow(highlight: inBattle && member.atb == 0 && !ko, padding: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(characterColor(member.characterId))
                        .frame(width: 4, height: 14)
                    Text(member.name).ctLabel(15)
                    Text("Lv \(member.level)").ctDim(11)
                    Spacer()
                    if ko {
                        Text("KO").ctLabel(12).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.4))
                    } else if !inBattle && member.expNext > 0 {
                        Text("Next \(member.expNext)").ctDim(10).monospacedDigit()
                    }
                }
                HStack(spacing: 10) {
                    gauge("HP", member.hp, member.maxHp, .hp)
                    gauge("MP", member.mp, member.maxMp, .mp)
                }
                if inBattle {
                    if member.atb >= 0 {
                        // The game counts down to its turn; show it filling up.
                        StatBar(value: max(0, 100 - member.atb * 2), maxValue: 100, kind: .atb)
                    }
                } else {
                    Text(equipLine)
                        .ctDim(10)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .opacity(ko ? 0.65 : 1)
    }

    private var equipLine: String {
        [member.weapon, member.armor, member.helmet, member.accessory]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func gauge(_ label: String, _ v: Int, _ mx: Int, _ kind: StatBar.Kind) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(label).ctDim(10)
                Spacer(minLength: 0)
                Text("\(v)/\(mx)").ctLabel(12).monospacedDigit()
            }
            StatBar(value: v, maxValue: mx, kind: kind)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ReserveCard: View {
    let members: [CTMemberInfo]

    var body: some View {
        CTWindow(padding: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Reserve").ctDim(10)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                    ForEach(members, id: \.characterId) { m in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(characterColor(m.characterId))
                                .frame(width: 3, height: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(m.name).ctLabel(12)
                                    Text("Lv \(m.level)").ctDim(9)
                                }
                                Text("HP \(m.hp)/\(m.maxHp)").ctDim(9).monospacedDigit()
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }
}

private struct EnemiesCard: View {
    let enemies: [CTEnemyInfo]
    let reveal: Bool

    var body: some View {
        CTWindow(padding: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Enemies").ctDim(10)
                    Spacer()
                    Text("\(enemies.filter { $0.hp > 0 }.count) left").ctDim(10)
                }
                if enemies.isEmpty {
                    Text("—").ctDim(11)
                }
                ForEach(enemies, id: \.slot) { e in
                    HStack(spacing: 8) {
                        Text("\(e.slot + 1)").ctLabel(11).frame(width: 14)
                        if reveal {
                            StatBar(value: e.hp, maxValue: e.maxHp, kind: .enemy)
                            Text("\(e.hp)").ctLabel(11).monospacedDigit().frame(width: 48, alignment: .trailing)
                        } else {
                            StatBar(value: e.hp > 0 ? 1 : 0, maxValue: 1, kind: .enemy)
                                .opacity(0.45)
                            Text(e.hp > 0 ? "???" : "—").ctDim(11).frame(width: 48, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Items

private enum ItemKind: String, CaseIterable, Identifiable {
    case use = "Use", key = "Key", weapon = "Weapons", armor = "Armor", helm = "Helms", acc = "Accs"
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

private struct ItemsPanel: View {
    let game: CTGameSnapshot
    @State private var kind: ItemKind = .use

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(ItemKind.allCases) { k in
                        let n = game.items.filter { ItemKind.of($0.itemId) == k }.count
                        Button {
                            kind = k
                        } label: {
                            Text(n > 0 ? "\(k.rawValue) \(n)" : k.rawValue)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(kind == k ? CTTheme.bg : CTTheme.text.opacity(n > 0 ? 1 : 0.5))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(kind == k ? CTTheme.accent : CTTheme.panel.opacity(0.6)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            CTWindow(padding: 8) {
                let list = game.items.filter { ItemKind.of($0.itemId) == kind }
                if list.isEmpty {
                    Text("Nothing here yet.").ctDim(12)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 5) {
                            ForEach(list, id: \.itemId) { it in
                                HStack {
                                    Text(it.name).ctLabel(12, weight: .semibold).lineLimit(1)
                                    Spacer(minLength: 4)
                                    if kind != .key {
                                        Text("\(it.count)").ctLabel(12).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Journey

private struct JourneyPanel: View {
    let game: CTGameSnapshot
    let era: String

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 7) {
                CTWindow(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(era.isEmpty ? "Somewhere in time" : era).ctDim(11)
                        Text(game.locationName.isEmpty ? "—" : game.locationName).ctLabel(18)
                        HStack(spacing: 16) {
                            stat("Play time", formatPlayTime(game.playSeconds))
                            stat("Gold", "\(game.gold)G")
                            stat("Items", "\(game.items.count)")
                        }
                    }
                }
                CTWindow(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Companions").ctDim(10)
                        ForEach(game.party + game.reserve, id: \.characterId) { m in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(characterColor(m.characterId))
                                    .frame(width: 3, height: 16)
                                Text(m.name).ctLabel(13)
                                Spacer()
                                Text("Lv \(m.level)").ctDim(11)
                                Text("Pow \(m.power) · Mag \(m.magic) · Spd \(m.speed)")
                                    .ctDim(10)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).ctDim(9)
            Text(value).ctLabel(13).monospacedDigit()
        }
    }
}

// MARK: - Title

private struct TitlePanel: View {
    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Text("CHRONO DUO")
                .font(.system(size: 24, weight: .black, design: .rounded))
                .foregroundStyle(CTTheme.accent)
                .shadow(color: .black, radius: 0, x: 2, y: 2)
            CTWindow(padding: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Start a new game or continue a save.").ctLabel(13)
                    Text("Your party, items and journey appear here once you're playing. In battle this screen shows everyone's HP, MP and turn gauges.")
                        .ctDim(11)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
        }
    }
}
