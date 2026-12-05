import Foundation
import Observation
import QuartzCore
import SwiftUI
import UIKit

enum ControlMode: String, CaseIterable, Identifiable {
    case hybrid         // touch on the game screen + bottom deck with stick and A/B
    case touchScreen    // touch on the game screen + bottom deck with big A/B pads
    case touchPad       // classic flanking D-pad + A/B/X/Y
    case controllerOnly // physical gamepad only

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hybrid: return "Hybrid"
        case .touchScreen: return "Touch"
        case .touchPad: return "Pad"
        case .controllerOnly: return "Controller"
        }
    }
}

enum CRTFilter: String, CaseIterable, Identifiable {
    case off       = "off"
    case pvm       = "pvm"
    case trinitron = "trinitron"
    case tv        = "tv"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .off:       return "OFF"
        case .pvm:       return "PVM"
        case .trinitron: return "CRT"
        case .tv:        return "TV"
        }
    }

    var label: String {
        switch self {
        case .off:       return "Off"
        case .pvm:       return "PVM"
        case .trinitron: return "Trinitron"
        case .tv:        return "Curved TV"
        }
    }

    var shaderMode: Int32 {
        switch self {
        case .off:       return 0
        case .pvm:       return 1
        case .trinitron: return 2
        case .tv:        return 3
        }
    }
}

enum CompanionTab: String, CaseIterable, Identifiable {
    case party, items, tech, order, config, save
    var id: String { rawValue }
    var title: String {
        switch self {
        case .party: return "Party"
        case .items: return "Items"
        case .tech: return "Tech"
        case .order: return "Order"
        case .config: return "Config"
        case .save: return "Save"
        }
    }
    var shortTitle: String {
        switch self {
        case .party: return "PRTY"
        case .items: return "ITEM"
        case .tech: return "TECH"
        case .order: return "ORDR"
        case .config: return "CFG"
        case .save: return "SAVE"
        }
    }
}

enum CompanionAction {
    case nextTab, prevTab, scrollUp, scrollDown
}

/// Runs the Chrono Trigger engine: 60 Hz pacing from the display link, audio, controls,
/// OLED idle care, the ROM and save files, and the companion screen's game state.
@Observable
final class EmulatorSession {
    let bridge = CTEngineBridge()
    let hinge = HingeObserver()
    let haptics = HapticEngine()
    let audio: AudioPlayer
    let gamepad: GamepadManager

    var isRunning = false
    var isPaused = false
    var romError: String? = nil
    var topWidth: Int = 256
    var topHeight: Int = 224
    var isFastForward = false
    var scene: CTScene = .boot
    var isFieldIdle = false
    var walkTarget: CGPoint? = nil
    var game: CTGameSnapshot? = nil
    var companionTab: CompanionTab = .party
    var companionScrollRequest = 0   // +1 / -1 nudges from the controller's right stick
    var widescreen: Bool {
        didSet {
            UserDefaults.standard.set(widescreen, forKey: "ChronoWidescreen")
            updateTopExtraColumns()
        }
    }

    var coverPortrait43: Bool {
        didSet {
            UserDefaults.standard.set(coverPortrait43, forKey: "ChronoCover43")
            updateTopExtraColumns()
        }
    }

    var isCompactPortrait = false
    var isCompactLandscape = false

    var useCoverPortrait43: Bool { isCompactPortrait && coverPortrait43 }
    var effectiveHideBattleHud: Bool { hideBattleHud && !isCompactLandscape }

    var hideBattleHud: Bool {
        didSet {
            UserDefaults.standard.set(hideBattleHud, forKey: "ChronoHideBattleHud")
            bridge.setHideBattleHud(effectiveHideBattleHud)
        }
    }

    var crtFilter: CRTFilter {
        didSet {
            UserDefaults.standard.set(crtFilter.rawValue, forKey: "ChronoCRTFilter")
            if !suppressCRTPresetSync {
                applyCRTPresetDefaults(crtFilter)
            }
        }
    }

    var crtScanlines: Bool {
        didSet {
            UserDefaults.standard.set(crtScanlines, forKey: "ChronoCRTScanlines")
            syncCRTFilterFromToggles()
        }
    }

    var crtMask: Bool {
        didSet {
            UserDefaults.standard.set(crtMask, forKey: "ChronoCRTMask")
            syncCRTFilterFromToggles()
        }
    }

    var crtGlow: Bool {
        didSet {
            UserDefaults.standard.set(crtGlow, forKey: "ChronoCRTGlow")
            syncCRTFilterFromToggles()
        }
    }

    var crtCurvature: Bool {
        didSet {
            UserDefaults.standard.set(crtCurvature, forKey: "ChronoCRTCurvature")
            syncCRTFilterFromToggles()
        }
    }

    /// Bitmask passed to the Metal CRT shader: 1=scanlines, 2=mask, 4=glow, 8=curvature.
    var crtFlags: Int32 {
        var f: Int32 = 0
        if crtScanlines { f |= 1 }
        if crtMask      { f |= 2 }
        if crtGlow      { f |= 4 }
        if crtCurvature { f |= 8 }
        return f
    }

    private var suppressCRTPresetSync = false

    private func applyCRTPresetDefaults(_ preset: CRTFilter) {
        suppressCRTPresetSync = true
        defer { suppressCRTPresetSync = false }
        switch preset {
        case .off:
            crtScanlines = false
            crtMask = false
            crtGlow = false
            crtCurvature = false
        case .pvm:
            crtScanlines = true
            crtMask = true
            crtGlow = true
            crtCurvature = false
        case .trinitron:
            crtScanlines = true
            crtMask = true
            crtGlow = true
            crtCurvature = true
        case .tv:
            crtScanlines = true
            crtMask = true
            crtGlow = true
            crtCurvature = true
        }
    }

    private func syncCRTFilterFromToggles() {
        guard !suppressCRTPresetSync else { return }
        let anyOn = crtScanlines || crtMask || crtGlow || crtCurvature
        suppressCRTPresetSync = true
        defer { suppressCRTPresetSync = false }
        if !anyOn && crtFilter != .off {
            crtFilter = .off
        } else if anyOn && crtFilter == .off {
            crtFilter = .pvm
        }
    }

    var autoRun: Bool {
        didSet {
            UserDefaults.standard.set(autoRun, forKey: "ChronoAutoRun")
            bridge.setAutoRun(autoRun)
        }
    }

    var revealEnemyHP: Bool {
        didSet { UserDefaults.standard.set(revealEnemyHP, forKey: "ChronoRevealEnemyHP") }
    }

    var controlMode: ControlMode {
        didSet {
            UserDefaults.standard.set(controlMode.rawValue, forKey: "ChronoControlMode")
            gamepad.releaseAll()
        }
    }

    /// Companion on top, game on the bottom (right above the touch controls).
    var swapScreens: Bool {
        didSet { UserDefaults.standard.set(swapScreens, forKey: "ChronoSwapScreens") }
    }

    var fastForwardSpeed: Int {
        didSet {
            UserDefaults.standard.set(fastForwardSpeed, forKey: "ChronoFFSpeed")
            bridge.setFastForwardSpeed(fastForwardSpeed)
        }
    }

    var showTouchPad: Bool { controlMode == .touchPad && !gamepad.hasPhysicalController }
    var directTouchEnabled: Bool { controlMode == .hybrid || controlMode == .touchScreen }

    var presentRomPicker = false
    var presentSaveImporter = false
    var presentQuickMenu = false
    var statusBanner: String? = nil
    var stateSlotsUsed: [Bool] = [false, false, false]

    private var displayLink: CADisplayLink?
    private var lastInputTime = CACurrentMediaTime()
    private var idleDimmed = false
    private var idleSleepAllowed = false
    private var bannerTask: Task<Void, Never>?
    private var lastSnapshotGen: UInt64 = 0
    private var lastTopContainerSize: CGSize = .zero
    private var appliedExtraColumns: Int = -1
    private var tick = 0

    private var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var savesDir: URL { documentsDir.appendingPathComponent("Saves", isDirectory: true) }
    private var storedRomURL: URL { documentsDir.appendingPathComponent("ChronoTrigger.sfc") }

    init() {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: "ChronoControlMode"), let saved = ControlMode(rawValue: raw) {
            controlMode = saved
        } else {
            controlMode = .hybrid
        }
        swapScreens = d.bool(forKey: "ChronoSwapScreens")
        fastForwardSpeed = d.object(forKey: "ChronoFFSpeed") as? Int ?? 3
        widescreen = d.object(forKey: "ChronoWidescreen") as? Bool ?? true
        coverPortrait43 = d.object(forKey: "ChronoCover43") as? Bool ?? true
        hideBattleHud = d.object(forKey: "ChronoHideBattleHud") as? Bool ?? true
        let initialCRT: CRTFilter
        if let raw = d.string(forKey: "ChronoCRTFilter"), let saved = CRTFilter(rawValue: raw) {
            initialCRT = saved
        } else {
            initialCRT = .pvm
        }
        crtFilter = initialCRT
        let defaultScan = initialCRT != .off
        let defaultCurve = (initialCRT == .trinitron || initialCRT == .tv)
        crtScanlines = d.object(forKey: "ChronoCRTScanlines") as? Bool ?? defaultScan
        crtMask      = d.object(forKey: "ChronoCRTMask")      as? Bool ?? defaultScan
        crtGlow      = d.object(forKey: "ChronoCRTGlow")      as? Bool ?? defaultScan
        crtCurvature = d.object(forKey: "ChronoCRTCurvature") as? Bool ?? defaultCurve
        autoRun = d.bool(forKey: "ChronoAutoRun")
        revealEnemyHP = d.bool(forKey: "ChronoRevealEnemyHP")
        if let t = d.string(forKey: "ChronoCompanionTab"), let tab = CompanionTab(rawValue: t) {
            companionTab = tab   // dev: -ChronoCompanionTab items
        }
        audio = AudioPlayer(bridge: bridge)
        var activityHook: () -> Void = {}
        gamepad = GamepadManager(bridge: bridge, onInputActivity: { activityHook() })
        activityHook = { [weak self] in self?.noteInputActivity() }
        gamepad.onCompanion = { [weak self] action in self?.handleCompanion(action) }

        ensureDirectories()
        #if DEBUG
        if let tabArg = UserDefaults.standard.string(forKey: "ChronoDuoTab")?.lowercased() {
            if let t = CompanionTab(rawValue: tabArg) {
                companionTab = t
            } else if tabArg == "journey" {
                companionTab = .save
            }
        }
        #endif
        attemptAutoStart()
    }

    deinit {
        stopDisplayLink()
        audio.stop()
        bridge.stop()
    }

    var topAspectRatio: CGFloat {
        if useCoverPortrait43 { return 4.0 / 3.0 }
        return CGFloat(max(1, topWidth)) / CGFloat(max(1, topHeight))
    }

    func ensureDirectories() {
        try? FileManager.default.createDirectory(at: savesDir, withIntermediateDirectories: true)
    }

    private func attemptAutoStart() {
        // Dev / simulator: -ChronoDuoRom /abs/path/to/rom.sfc
        if let argPath = UserDefaults.standard.string(forKey: "ChronoDuoRom"),
           FileManager.default.fileExists(atPath: argPath),
           startWithROM(at: URL(fileURLWithPath: argPath)) {
            return
        }
        if FileManager.default.fileExists(atPath: storedRomURL.path) {
            if !startWithROM(at: storedRomURL) {
                try? FileManager.default.removeItem(at: storedRomURL)
                romError = "The stored ROM is not an unmodified Chrono Trigger (USA) ROM."
            }
            return
        }
        // A .sfc / .smc / .zip copied into the app's folder in Files.
        if let items = try? FileManager.default.contentsOfDirectory(at: documentsDir, includingPropertiesForKeys: nil),
           let candidate = items.first(where: { ["sfc", "smc", "zip"].contains($0.pathExtension.lowercased()) }) {
            if candidate.pathExtension.lowercased() == "zip" {
                _ = importAndStartROM(from: candidate)
            } else if CTEngineBridge.checkROM(atPath: candidate.path) == .ok {
                try? FileManager.default.copyItem(at: candidate, to: storedRomURL)
                _ = startWithROM(at: storedRomURL)
            }
        }
    }

    /// Handles files opened via "Open in Chrono Duo" / Share Sheet from Files.app.
    func handleIncomingURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "srm" {
            importBatterySave(from: url)
        } else {
            importAndStartROM(from: url)
        }
    }

    @discardableResult
    func importAndStartROM(from pickedURL: URL) -> Bool {
        let accessed = pickedURL.startAccessingSecurityScopedResource()
        defer { if accessed { pickedURL.stopAccessingSecurityScopedResource() } }
        ensureDirectories()

        let rawData: Data
        do {
            rawData = try Data(contentsOf: pickedURL)
        } catch {
            romError = "Could not read that file (\(error.localizedDescription))."
            return false
        }

        let romData: Data
        if ZipRomExtractor.isZip(rawData) {
            guard let extracted = ZipRomExtractor.extractSNESRom(from: rawData) else {
                romError = "No .sfc or .smc ROM was found inside that ZIP archive."
                return false
            }
            romData = extracted
        } else {
            romData = rawData
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("rom-check.bin")
        do {
            try romData.write(to: tmp, options: .atomic)
        } catch {
            romError = "Could not inspect that ROM (\(error.localizedDescription))."
            return false
        }
        defer { try? FileManager.default.removeItem(at: tmp) }

        switch CTEngineBridge.checkROM(atPath: tmp.path) {
        case .ok:
            break
        case .wrongSize:
            romError = "That isn't the Chrono Trigger (USA) SNES ROM. It should be 4 MB (an .sfc or .smc file)."
            return false
        case .wrongGame:
            romError = "That 4 MB ROM isn't the original, unmodified Chrono Trigger (USA). Japanese, European and hacked ROMs aren't supported."
            return false
        default:
            romError = "Could not read that file."
            return false
        }

        if isRunning { stopEmulation() }
        do {
            try? FileManager.default.removeItem(at: storedRomURL)
            try FileManager.default.copyItem(at: tmp, to: storedRomURL)
        } catch {
            romError = "Could not store the ROM (\(error.localizedDescription))."
            return false
        }
        guard startWithROM(at: storedRomURL) else {
            romError = "The ROM could not be started."
            return false
        }
        romError = nil
        return true
    }

    @discardableResult
    private func startWithROM(at url: URL) -> Bool {
        ensureDirectories()
        guard bridge.start(withROMPath: url.path, saveDirectory: savesDir.path) else { return false }
        bridge.setFastForwardSpeed(fastForwardSpeed)
        bridge.setAutoRun(autoRun)
        bridge.setHideBattleHud(effectiveHideBattleHud)
        appliedExtraColumns = -1
        updateTopExtraColumns()
        if bridge.resumeAvailable() && bridge.resumeSuspended() {
            showBanner("Picked up where you left off.")
        }
        if let font = bridge.copyFontData() { CTPixelFont.shared.load(from: font) }
        topWidth = bridge.topWidth
        topHeight = bridge.topHeight
        isRunning = true
        isPaused = false
        romError = nil
        refreshStateSlots()
        noteInputActivity()
        UIApplication.shared.isIdleTimerDisabled = true
        audio.start()
        startDisplayLink()
        return true
    }

    func stopEmulation() {
        stopDisplayLink()
        gamepad.releaseAll()
        audio.stop()
        bridge.stop()
        isRunning = false
        isPaused = false
        game = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if !isRunning {
            if phase == .active {
                attemptAutoStart()
            }
            return
        }
        switch phase {
        case .active:
            setPaused(false)
            noteInputActivity()
        case .inactive, .background:
            setPaused(true)
        @unknown default:
            break
        }
    }

    func setPaused(_ paused: Bool) {
        guard isRunning, isPaused != paused else { return }
        isPaused = paused
        if paused {
            gamepad.releaseAll()
            audio.pause()
            bridge.setPaused(true)
            UIApplication.shared.isIdleTimerDisabled = false
        } else {
            bridge.setPaused(false)
            audio.resume()
            UIApplication.shared.isIdleTimerDisabled = !idleSleepAllowed
        }
    }

    // MARK: - Saves

    func importBatterySave(from pickedURL: URL) {
        let accessed = pickedURL.startAccessingSecurityScopedResource()
        defer { if accessed { pickedURL.stopAccessingSecurityScopedResource() } }
        var data: Data? = nil
        if let raw = try? Data(contentsOf: pickedURL), raw.count <= 1_048_576 { data = raw }
        switch bridge.importSave(data) {
        case 0: showBanner("Save imported. The game restarted; pick Continue.")
        case 1: showBanner("That file isn't a Chrono Trigger (SNES) save.")
        case 2: showBanner("Could not write the imported save.")
        default: showBanner("Could not read that save file.")
        }
    }

    func saveState(_ slot: Int) {
        if bridge.saveStateSlot(slot) {
            haptics.play(.click)
            showBanner("Saved to quick slot \(slot + 1).")
        } else {
            showBanner("Could not save.")
        }
        refreshStateSlots()
    }

    func loadState(_ slot: Int) {
        if bridge.loadStateSlot(slot) {
            gamepad.releaseAll()
            showBanner("Loaded quick slot \(slot + 1).")
        } else {
            showBanner("Quick slot \(slot + 1) is empty.")
        }
    }

    func resetGame() {
        gamepad.releaseAll()
        bridge.resetGame()
        showBanner("Reset.")
    }

    func refreshStateSlots() {
        stateSlotsUsed = (0..<3).map { bridge.hasStateSlot($0) }
    }

    func noteCompactPortrait(_ compact: Bool) {
        guard compact != isCompactPortrait else { return }
        isCompactPortrait = compact
        updateTopExtraColumns()
    }

    func noteCompactLandscape(_ compactLandscape: Bool) {
        guard compactLandscape != isCompactLandscape else { return }
        isCompactLandscape = compactLandscape
        bridge.setHideBattleHud(effectiveHideBattleHud)
    }

    func noteTopContainerSize(_ size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        if abs(size.width - lastTopContainerSize.width) > 1 || abs(size.height - lastTopContainerSize.height) > 1 {
            lastTopContainerSize = size
            updateTopExtraColumns()
        }
    }

    private func updateTopExtraColumns() {
        let extra: Int
        if !widescreen || useCoverPortrait43 || lastTopContainerSize.width <= 10 || lastTopContainerSize.height <= 10 {
            extra = 0
        } else {
            let aspect = lastTopContainerSize.width / lastTopContainerSize.height
            let targetW = Int((224.0 * aspect).rounded())
            extra = max(0, min(96, (targetW - 256) / 2))
        }
        guard extra != appliedExtraColumns else { return }
        appliedExtraColumns = extra
        bridge.setTopExtraColumns(extra)
        topWidth = 256 + 2 * extra
    }

    func toggleAutoRun() {
        autoRun.toggle()
        haptics.play(.tick)
        noteInputActivity()
    }

    func toggleFastForward() {
        bridge.toggleFastForward()
        isFastForward = bridge.isFastForward
        noteInputActivity()
    }

    func handleCompanion(_ action: CompanionAction) {
        let tabs = CompanionTab.allCases
        let i = tabs.firstIndex(of: companionTab) ?? 0
        switch action {
        case .nextTab: companionTab = tabs[(i + 1) % tabs.count]
        case .prevTab: companionTab = tabs[(i + tabs.count - 1) % tabs.count]
        case .scrollUp: companionScrollRequest -= 1
        case .scrollDown: companionScrollRequest += 1
        }
        noteInputActivity()
    }

    func noteInputActivity() {
        lastInputTime = CACurrentMediaTime()
        if idleDimmed || idleSleepAllowed {
            idleDimmed = false
            idleSleepAllowed = false
            if isRunning && !isPaused { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }

    var isDimmed: Bool { idleDimmed }

    func showBanner(_ text: String) {
        statusBanner = text
        bannerTask?.cancel()
        bannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.0))
            if !Task.isCancelled { statusBanner = nil }
        }
    }

    // MARK: - Display link

    private func startDisplayLink() {
        stopDisplayLink()
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func onDisplayLink(_ link: CADisplayLink) {
        guard isRunning else { return }
        bridge.vsync(withTimestampNanos: Int64(link.timestamp * 1_000_000_000.0))

        let h = bridge.takeHaptic()
        if h != .none { haptics.play(h) }

        if bridge.topWidth != topWidth || bridge.topHeight != topHeight {
            topWidth = bridge.topWidth
            topHeight = bridge.topHeight
        }
        let ff = bridge.isFastForward
        if ff != isFastForward { isFastForward = ff }
        let sc = bridge.scene
        if sc != scene {
            scene = sc
            // A battle brings the companion's party tab forward (HP and ATB at a glance).
            if sc == .battle { companionTab = .party }
        }
        let idle = bridge.isFieldIdle
        if idle != isFieldIdle { isFieldIdle = idle }
        if bridge.hasWalkTarget {
            let pt = CGPoint(x: CGFloat(bridge.walkTargetNormX), y: CGFloat(bridge.walkTargetNormY))
            if walkTarget == nil || abs(walkTarget!.x - pt.x) > 0.002 || abs(walkTarget!.y - pt.y) > 0.002 {
                walkTarget = pt
            }
        } else if walkTarget != nil {
            walkTarget = nil
        }

        tick += 1
        if tick % 6 == 0 {
            let gen = bridge.snapshotGeneration
            if gen != lastSnapshotGen {
                lastSnapshotGen = gen
                game = bridge.copySnapshot()
            }
        }
        updateIdleCare()
    }

    private func updateIdleCare() {
        guard !isPaused else { return }
        let idleSeconds = Int(CACurrentMediaTime() - lastInputTime)
        let still = bridge.stillSeconds >= 60
        let shouldDim = (idleSeconds >= 5 * 60 && still) || idleSeconds >= 10 * 60
        let shouldSleep = (idleSeconds >= 15 * 60 && still) || idleSeconds >= 30 * 60
        if shouldDim != idleDimmed { idleDimmed = shouldDim }
        if shouldSleep != idleSleepAllowed {
            idleSleepAllowed = shouldSleep
            UIApplication.shared.isIdleTimerDisabled = !shouldSleep
        }
    }

    private final class DisplayLinkProxy: NSObject {
        weak var owner: EmulatorSession?
        init(_ owner: EmulatorSession) { self.owner = owner }
        @objc func tick(_ link: CADisplayLink) { owner?.onDisplayLink(link) }
    }
}
