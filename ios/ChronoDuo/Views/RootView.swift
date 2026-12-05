import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Bindable var session: EmulatorSession
    @Environment(\.scenePhase) private var scenePhase

    @State private var coverFocusCompanion = false
    @State private var showCompactCompanion = false

    var body: some View {
        GeometryReader { geo in
            // Test switches:
            // -ChronoDuoCover 1 forces the cover screen layout
            // -ChronoDuoPreview 1 simulates the inner display (669x951 portrait clamshell)
            // -ChronoDuoPreviewSize WxH simulates any screen size (e.g. 951x669)
            let forcedCover = UserDefaults.standard.bool(forKey: "ChronoDuoCover")
            let preview = UserDefaults.standard.bool(forKey: "ChronoDuoPreview")
            let custom = UserDefaults.standard.string(forKey: "ChronoDuoPreviewSize")?
                .split(separator: "x").compactMap { Double($0) }
            let isSimulatedSize = preview || custom?.count == 2
            let size: CGSize = custom?.count == 2
                ? CGSize(width: custom![0], height: custom![1])
                : preview ? CGSize(width: 669, height: 951) : geo.size
            let topInset: CGFloat = isSimulatedSize ? 0 : geo.safeAreaInsets.top
            let isCover = forcedCover || DuoDevice.isCover(size)
            let isLandscape = size.width > size.height
            let isUnfoldedInner = !isCover && min(size.width, size.height) >= DuoDevice.coverLimit
            let isCompactPortrait = !isUnfoldedInner && !isLandscape
            let isCompactLandscape = !isUnfoldedInner && isLandscape

            ZStack {
                Color.black.ignoresSafeArea()

                HingeSensorView(observer: session.hinge)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)

                if !session.isRunning {
                    RomPickerView(session: session, compact: isCover || size.width < 460)
                        .padding(.top, topInset)
                } else if isUnfoldedInner && !isLandscape {
                    // iPhone Duo Unfolded Portrait / Clamshell — Nintendo DS layout
                    unfoldedPortraitLayout(size: size, topInset: topInset)
                } else if isUnfoldedInner && isLandscape {
                    // iPhone Duo Unfolded Landscape — side-by-side book layout
                    unfoldedLandscapeLayout(size: size, topInset: topInset)
                } else if isLandscape {
                    // Cover screen or slab iPhone in landscape: zero-overlap full-width game + slim bottom rail
                    compactLandscapeLayout(
                        size: size,
                        leadingInset: isSimulatedSize ? 0 : geo.safeAreaInsets.leading,
                        trailingInset: isSimulatedSize ? 0 : geo.safeAreaInsets.trailing
                    )
                } else {
                    // Cover screen or slab iPhone in portrait
                    compactPortraitLayout(size: size, topInset: topInset)
                }

                if let banner = session.statusBanner {
                    VStack {
                        Text(banner)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                            .padding(.top, max(12, topInset + 4))
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(isSimulatedSize
                         ? min(geo.size.width / size.width, geo.size.height / size.height)
                         : 1.0)
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: geo.size, initial: true) { _, newSize in
                DuoDevice.recordScreenSize(newSize)
            }
            .onChange(of: isCompactPortrait, initial: true) { _, compact in
                session.noteCompactPortrait(compact)
            }
            .onChange(of: isCompactLandscape, initial: true) { _, compactLand in
                session.noteCompactLandscape(compactLand)
            }
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .onChange(of: scenePhase) { _, phase in
            session.handleScenePhase(phase)
        }
        .sheet(item: activeSheetBinding) { sheet in
            switch sheet {
            case .romPicker:
                DocumentPickerSheet(
                    contentTypes: DocumentPickerSheet.romContentTypes,
                    onPick: { url in
                        session.presentRomPicker = false
                        session.importAndStartROM(from: url)
                    },
                    onCancel: {
                        session.presentRomPicker = false
                    }
                )
                .ignoresSafeArea()
            case .saveImporter:
                DocumentPickerSheet(
                    contentTypes: DocumentPickerSheet.saveContentTypes,
                    onPick: { url in
                        session.presentSaveImporter = false
                        session.importBatterySave(from: url)
                    },
                    onCancel: {
                        session.presentSaveImporter = false
                    }
                )
                .ignoresSafeArea()
            case .quickMenu:
                quickMenuSheet
            }
        }
    }

    private enum ActiveSheet: Identifiable {
        case romPicker
        case saveImporter
        case quickMenu

        var id: Int { hashValue }
    }

    private var activeSheetBinding: Binding<ActiveSheet?> {
        Binding(
            get: {
                if session.presentRomPicker { return .romPicker }
                if session.presentSaveImporter { return .saveImporter }
                if session.presentQuickMenu { return .quickMenu }
                return nil
            },
            set: { newValue in
                if newValue == nil {
                    session.presentRomPicker = false
                    session.presentSaveImporter = false
                    session.presentQuickMenu = false
                }
            }
        )
    }

    /// True when the dedicated bottom 1/3 touch control deck should be reserved below the companion.
    private var showBottomTouchDeck: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "ChronoDuoForceDeck") { return true }
        #endif
        return session.directTouchEnabled && !session.gamepad.hasPhysicalController
    }

    /// Hinge seam spacing and inner corner radius for unfolded dual-screen layouts,
    /// mirroring the iPhone Duo's outer hardware corners across the center fold.
    private let duoHingeGap: CGFloat = 18
    private let duoHingeRadius: CGFloat = 26

    // MARK: - Unfolded Duo Portrait / Clamshell (50/50 Framed Dual-Screen Hinge)

    @ViewBuilder
    private func unfoldedPortraitLayout(size: CGSize, topInset: CGFloat) -> some View {
        let upperH = floor((size.height - duoHingeGap) * 0.5)
        let lowerH = size.height - duoHingeGap - upperH
        let stripH: CGFloat = showBottomTouchDeck ? 0 : 24
        let upperClip = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: duoHingeRadius,
            bottomTrailingRadius: duoHingeRadius,
            topTrailingRadius: 0,
            style: .continuous
        )
        let lowerClip = UnevenRoundedRectangle(
            topLeadingRadius: duoHingeRadius,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: duoHingeRadius,
            style: .continuous
        )

        if session.swapScreens {
            // Companion fills the upper rounded screen; lower rounded screen holds Game + Deck.
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    ZStack {
                        CTTheme.bg
                        bottomScreenView
                            .padding(.top, topInset)
                            .padding(.bottom, 6)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if stripH > 0 {
                        hingeControlStrip(compact: false)
                            .frame(width: size.width, height: stripH)
                    }
                }
                .frame(width: size.width, height: upperH)
                .clipShape(upperClip)

                Color.black
                    .frame(width: size.width, height: duoHingeGap)

                swappedLowerGamePane(size: CGSize(width: size.width, height: lowerH), compact: false)
                    .clipShape(lowerClip)
            }
            .background(Color.black)
        } else {
            // Game fills the upper rounded screen at its exact square-pixel aspect ratio;
            // lower rounded screen holds full-bleed Companion + pixelated touch control deck.
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    topScreenContainer
                        .padding(.top, topInset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if stripH > 0 {
                        hingeControlStrip(compact: false)
                            .frame(width: size.width, height: stripH)
                    }
                }
                .frame(width: size.width, height: upperH)
                .background(Color.black)
                .clipShape(upperClip)

                Color.black
                    .frame(width: size.width, height: duoHingeGap)

                bottomPaneContainer(size: CGSize(width: size.width, height: lowerH), compact: false, topPad: 6)
                    .clipShape(lowerClip)
            }
            .background(Color.black)
        }
    }

    @ViewBuilder
    private func swappedLowerGamePane(size: CGSize, compact: Bool) -> some View {
        if showBottomTouchDeck {
            let deckH = round(size.height / 3.0)
            let gameH = max(120, size.height - deckH)
            VStack(spacing: 0) {
                topScreenContainer
                    .frame(width: size.width, height: gameH)
                    .background(Color.black)
                deckView(compact: compact)
                    .frame(width: size.width, height: deckH)
            }
            .frame(width: size.width, height: size.height)
        } else if session.showTouchPad {
            let flankW = max(116, min(142, size.width * 0.20))
            ZStack {
                Color.black
                HStack(spacing: 4) {
                    leftFlankControls(width: flankW)
                    topScreenContainer
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    rightFlankControls(width: flankW)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .frame(width: size.width, height: size.height)
        } else {
            topScreenContainer
                .frame(width: size.width, height: size.height)
                .background(Color.black)
        }
    }

    @ViewBuilder
    private func deckUtilityBar(compact: Bool, topPad: CGFloat = 6, bottomPad: CGFloat = 5) -> some View {
        DeckUtilityBar(
            compact: compact,
            isAutoRun: session.autoRun,
            isFastForward: session.isFastForward,
            topPad: topPad,
            bottomPad: bottomPad,
            onPulseButton: { btn in
                session.gamepad.pulseButton(btn)
            },
            onToggleAutoRun: {
                session.toggleAutoRun()
            },
            onToggleFastForward: {
                session.toggleFastForward()
            },
            onSwapScreens: {
                session.swapScreens.toggle()
                session.noteInputActivity()
            },
            onOpenMenu: {
                session.presentQuickMenu = true
            }
        )
    }

    @ViewBuilder
    private func deckView(compact: Bool, showUtilityBar: Bool = true) -> some View {
        TouchControlDeck(
            compact: compact,
            showStick: session.controlMode == .hybrid,
            showUtilityBar: showUtilityBar,
            isAutoRun: session.autoRun,
            isFastForward: session.isFastForward,
            onHoldButton: { btn, down in
                session.gamepad.setButton(btn, down: down)
            },
            onPulseButton: { btn in
                session.gamepad.pulseButton(btn)
            },
            onToggleAutoRun: {
                session.toggleAutoRun()
            },
            onToggleFastForward: {
                session.toggleFastForward()
            },
            onSwapScreens: {
                session.swapScreens.toggle()
                session.noteInputActivity()
            },
            onOpenMenu: {
                session.presentQuickMenu = true
            }
        )
    }

    @ViewBuilder
    private func bottomPaneContainer(size: CGSize, compact: Bool, topPad: CGFloat = 0) -> some View {
        if showBottomTouchDeck {
            let barTop = max(4, topPad + 2)
            let barBottom: CGFloat = compact ? 4 : 5
            let barH = (compact ? 28.0 : 34.0) + barTop + barBottom
            let isHybrid = session.controlMode == .hybrid
            let padH: CGFloat = compact
                ? round(min(138, max(112, size.height * (isHybrid ? 0.34 : 0.27))))
                : round(min(180, max(134, size.height * (isHybrid ? 0.37 : 0.29))))
            let compH = max(120, size.height - barH - padH)

            VStack(spacing: 0) {
                deckUtilityBar(compact: compact, topPad: barTop, bottomPad: barBottom)
                    .frame(width: size.width, height: barH)

                ZStack {
                    CTTheme.bg
                    bottomScreenView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: size.width, height: compH)

                deckView(compact: compact, showUtilityBar: false)
                    .frame(width: size.width, height: padH)
            }
            .frame(width: size.width, height: size.height)
        } else {
            ZStack {
                CTTheme.bg

                if session.showTouchPad {
                    let flankW = max(116, min(142, size.width * 0.20))
                    HStack(spacing: 4) {
                        leftFlankControls(width: flankW)
                        bottomScreenView
                            .padding(.top, topPad)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        rightFlankControls(width: flankW)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                } else {
                    bottomScreenView
                        .padding(.top, topPad)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - Unfolded Duo Landscape (50/50 Framed Book Split — Swaps Left/Right when swapScreens is ON)

    @ViewBuilder
    private func unfoldedLandscapeLayout(size: CGSize, topInset: CGFloat) -> some View {
        let leftW = floor((size.width - duoHingeGap) * 0.5)
        let rightW = size.width - duoHingeGap - leftW
        let leftClip = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: duoHingeRadius,
            topTrailingRadius: duoHingeRadius,
            style: .continuous
        )
        let rightClip = UnevenRoundedRectangle(
            topLeadingRadius: duoHingeRadius,
            bottomLeadingRadius: duoHingeRadius,
            bottomTrailingRadius: 0,
            topTrailingRadius: 0,
            style: .continuous
        )

        let gameW = session.swapScreens ? rightW : leftW
        let compW = session.swapScreens ? leftW : rightW

        let gameColumn = VStack(spacing: 0) {
            if !showBottomTouchDeck {
                hingeControlStrip(compact: false)
                    .padding(.top, topInset)
                    .frame(height: 24 + topInset)
            }
            topScreenContainer
                .padding(.top, showBottomTouchDeck ? topInset : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if session.showTouchPad {
                compactBottomGamepadRow(height: 150)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            }
        }
        .frame(width: gameW, height: size.height)
        .background(Color.black)

        let companionColumn = Group {
            if showBottomTouchDeck {
                let barTop = max(6, topInset + 4)
                let barBottom: CGFloat = 4
                let barH = 28.0 + barTop + barBottom
                let isHybrid = session.controlMode == .hybrid
                let padH = round(min(176, max(116, size.height * (isHybrid ? 0.32 : 0.24))))
                let compH = max(120, size.height - barH - padH)

                VStack(spacing: 0) {
                    deckUtilityBar(compact: true, topPad: barTop, bottomPad: barBottom)
                        .frame(width: compW, height: barH)

                    ZStack {
                        CTTheme.bg
                        bottomScreenView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: compW, height: compH)

                    deckView(compact: true, showUtilityBar: false)
                        .frame(width: compW, height: padH)
                }
                .frame(width: compW, height: size.height)
            } else {
                ZStack {
                    CTTheme.bg
                    bottomScreenView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: compW, height: size.height)
            }
        }

        HStack(spacing: 0) {
            if session.swapScreens {
                companionColumn
                    .clipShape(leftClip)
                Color.black
                    .frame(width: duoHingeGap, height: size.height)
                gameColumn
                    .clipShape(rightClip)
            } else {
                gameColumn
                    .clipShape(leftClip)
                Color.black
                    .frame(width: duoHingeGap, height: size.height)
                companionColumn
                    .clipShape(rightClip)
            }
        }
        .background(Color.black)
    }

    // MARK: - Cover Screen / Slab iPhone (Portrait)

    @ViewBuilder
    private func compactPortraitLayout(size: CGSize, topInset: CGFloat) -> some View {
        let usableH = max(320, size.height - topInset)
        let minLowerH: CGFloat = showBottomTouchDeck
            ? (session.controlMode == .hybrid ? 250 : 216)
            : 170
        let maxTopH = max(200, usableH - minLowerH)
        let naturalTopH: CGFloat = {
            if session.useCoverPortrait43 {
                return min(maxTopH, round(size.width * 3.0 / 4.0))
            } else if session.widescreen {
                return min(maxTopH, round(usableH * 0.48))
            } else {
                return min(maxTopH, round(size.width * 224.0 / 256.0))
            }
        }()
        let topRegionH = naturalTopH + topInset

        if showBottomTouchDeck {
            let remainingH = max(200, size.height - topRegionH)
            let isHybrid = session.controlMode == .hybrid

            VStack(spacing: 0) {
                if session.swapScreens {
                    let deckH = round(min(isHybrid ? 168 : 130, max(isHybrid ? 136 : 104, remainingH * (isHybrid ? 0.50 : 0.38))))
                    let compH = max(92, remainingH - deckH)
                    ZStack {
                        CTTheme.bg
                        bottomScreenView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.top, topInset)
                    .frame(width: size.width, height: compH + topInset)
                    .background(CTTheme.bg)

                    topScreenContainer
                        .frame(width: size.width, height: naturalTopH)
                        .background(Color.black)

                    deckView(compact: true)
                        .frame(width: size.width, height: deckH)
                } else {
                    let barH: CGFloat = 34
                    let padH = round(min(isHybrid ? 136 : 96, max(isHybrid ? 108 : 82, remainingH * (isHybrid ? 0.41 : 0.30))))
                    let midCompH = max(92, remainingH - barH - padH)

                    topScreenContainer
                        .padding(.top, topInset)
                        .frame(width: size.width, height: topRegionH)
                        .background(Color.black)

                    deckUtilityBar(compact: true, topPad: 3, bottomPad: 3)
                        .frame(width: size.width, height: barH)

                    ZStack {
                        CTTheme.bg
                        bottomScreenView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: size.width, height: midCompH)

                    deckView(compact: true, showUtilityBar: false)
                        .frame(width: size.width, height: padH)
                }
            }
        } else {
            VStack(spacing: 0) {
                if !session.swapScreens {
                    topScreenContainer
                        .padding(.top, topInset)
                        .frame(width: size.width, height: topRegionH)
                        .background(Color.black)
                } else {
                    ZStack {
                        Color(red: 0.05, green: 0.05, blue: 0.08)
                        bottomScreenView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.top, topInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.05, green: 0.05, blue: 0.08))
                }

                HStack(spacing: 8) {
                    if session.showTouchPad {
                        Button {
                            coverFocusCompanion.toggle()
                        } label: {
                            Label(coverFocusCompanion ? "Controls" : "Full Companion",
                                  systemImage: coverFocusCompanion ? "gamecontroller" : "rectangle.expand.vertical")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    if let name = session.gamepad.connectedControllerName {
                        Label(name, systemImage: "gamecontroller.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.26))
                            .lineLimit(1)
                    }

                    Button {
                        session.swapScreens.toggle()
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(white: 0.85))
                    }
                    .buttonStyle(.plain)

                    menuButton
                }
                .padding(.horizontal, 10)
                .frame(width: size.width, height: 28)
                .background(Color(red: 0.07, green: 0.07, blue: 0.10))

                if session.swapScreens {
                    topScreenContainer
                        .frame(width: size.width, height: naturalTopH)
                        .background(Color.black)
                } else {
                    ZStack {
                        Color(red: 0.05, green: 0.05, blue: 0.08)
                        bottomScreenView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if !coverFocusCompanion && session.showTouchPad {
                    compactBottomGamepadRow(height: min(172, size.height * 0.27))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color(red: 0.07, green: 0.07, blue: 0.11))
                }
            }
        }
    }

    // MARK: - Cover Screen / Slab iPhone (Landscape — Zero-Overlap Game + Ultra-Slim Bottom Rail)

    @ViewBuilder
    private func compactLandscapeLayout(size: CGSize, leadingInset: CGFloat, trailingInset: CGFloat) -> some View {
        let controllerOnly = session.gamepad.hasPhysicalController || session.controlMode == .controllerOnly
        let companionVisible = showCompactCompanion
        let naturalLeftover = floor(size.height - (size.width / session.topAspectRatio))
        let railH: CGFloat = controllerOnly
            ? max(38, min(48, naturalLeftover))
            : max(66, min(84, naturalLeftover))
        let stageH = max(160, size.height - railH)

        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                topScreenContainer(holdJoystick: !controllerOnly)
                    .frame(width: size.width, height: stageH)
                    .background(Color.black)

                if companionVisible {
                    ZStack {
                        Color(red: 0.05, green: 0.05, blue: 0.08)
                        bottomScreenView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: size.width, height: stageH)
                    .transition(.opacity)

                    do {
                        DeckPillButton("Game", icon: .close, active: false) {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showCompactCompanion = false
                            }
                            session.noteInputActivity()
                        }
                        .frame(width: 78, height: 28)
                        .padding(.top, 8)
                        .padding(.trailing, max(10, trailingInset))
                    }
                }
            }
            .frame(width: size.width, height: stageH)

            CompactLandscapeRail(
                controllerOnly: controllerOnly,
                controllerName: session.gamepad.connectedControllerName,
                isAutoRun: session.autoRun,
                isFastForward: session.isFastForward,
                companionOpen: companionVisible,
                leadingInset: leadingInset,
                trailingInset: trailingInset,
                onHoldButton: { btn, down in
                    session.gamepad.setButton(btn, down: down)
                },
                onPulseButton: { btn in
                    session.gamepad.pulseButton(btn)
                },
                onToggleAutoRun: {
                    session.toggleAutoRun()
                },
                onToggleFastForward: {
                    session.toggleFastForward()
                },
                onToggleCompanion: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showCompactCompanion.toggle()
                    }
                    session.noteInputActivity()
                },
                onOpenMenu: {
                    session.presentQuickMenu = true
                }
            )
            .frame(width: size.width, height: railH)
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: - Shared Screen & Control Subviews

    private var topScreenContainer: some View {
        topScreenContainer(holdJoystick: false)
    }

    private func topScreenContainer(holdJoystick: Bool) -> some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                topScreenView
                if holdJoystick || session.controlMode != .controllerOnly {
                    GameTouchSurface(
                        bridge: session.bridge,
                        isFieldIdle: session.isFieldIdle,
                        holdJoystickMode: holdJoystick,
                        gameAspect: session.topAspectRatio,
                        walkTarget: session.walkTarget,
                        onHoldButton: { btn, down in
                            session.gamepad.setButton(btn, down: down)
                        },
                        onPulseButton: { btn in
                            session.gamepad.pulseButton(btn)
                        },
                        onInputActivity: {
                            session.noteInputActivity()
                        }
                    )
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: geo.size, initial: true) { _, newSize in
                session.noteTopContainerSize(newSize)
            }
        }
    }

    private var topScreenView: some View {
        ScreenMetalView(bridge: session.bridge, crtFilter: session.crtFilter, crtFlags: session.crtFlags)
            .aspectRatio(session.topAspectRatio, contentMode: .fit)
            .opacity(session.isDimmed ? 0.35 : 1)
    }

    private var bottomScreenView: some View {
        CompanionView(session: session)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(session.isDimmed ? 0.35 : 1)
    }

    private func hingeControlStrip(compact: Bool) -> some View {
        HStack(spacing: compact ? 5 : 8) {
            if session.hinge.isClamshell, let deg = session.hinge.angleDegrees {
                Label("\(Int(deg.rounded()))°", systemImage: "laptopcomputer")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.6))
            }
            if let name = session.gamepad.connectedControllerName {
                Label(name, systemImage: "gamecontroller.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.26))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                session.swapScreens.toggle()
                session.noteInputActivity()
            } label: {
                Label("Swap", systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(white: 0.85))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                session.controlMode = .hybrid
                session.noteInputActivity()
            } label: {
                Label("Hybrid", systemImage: "dpad")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(white: 0.85))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)

            menuButton
        }
        .padding(.horizontal, compact ? 8 : 12)
        .background(Color(red: 0.07, green: 0.07, blue: 0.11))
    }

    private var menuButton: some View {
        Button {
            session.presentQuickMenu = true
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color(white: 0.82))
        }
        .buttonStyle(.plain)
    }

    private func leftFlankControls(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            TouchPillButton("L") { down in
                session.gamepad.setButton(.L, down: down)
            }
            .frame(height: 28)

            Spacer(minLength: 4)

            TouchDPadView { btn, down in
                session.gamepad.setButton(btn, down: down)
            }
            .frame(width: width - 8, height: width - 8)

            Spacer(minLength: 4)

            TouchPillButton("SELECT") { down in
                session.gamepad.setButton(.select, down: down)
            }
            .frame(height: 26)
        }
        .frame(width: width)
    }

    private func rightFlankControls(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            TouchPillButton("R") { down in
                session.gamepad.setButton(.R, down: down)
            }
            .frame(height: 28)

            Spacer(minLength: 4)

            TouchFaceButtonsView { btn, down in
                session.gamepad.setButton(btn, down: down)
            }
            .frame(width: width - 8, height: width - 8)

            Spacer(minLength: 4)

            TouchPillButton("START") { down in
                session.gamepad.setButton(.start, down: down)
            }
            .frame(height: 26)
        }
        .frame(width: width)
    }

    private func compactBottomGamepadRow(height: CGFloat) -> some View {
        let padSide = min(132, height - 26)
        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                TouchPillButton("L") { session.gamepad.setButton(.L, down: $0) }
                    .frame(width: 76, height: 24)
                Spacer()
                TouchPillButton("SELECT") { session.gamepad.setButton(.select, down: $0) }
                    .frame(width: 68, height: 24)
                TouchPillButton("START") { session.gamepad.setButton(.start, down: $0) }
                    .frame(width: 68, height: 24)
                Spacer()
                TouchPillButton("R") { session.gamepad.setButton(.R, down: $0) }
                    .frame(width: 76, height: 24)
            }
            HStack {
                TouchDPadView { session.gamepad.setButton($0, down: $1) }
                    .frame(width: padSide, height: padSide)
                Spacer()
                TouchFaceButtonsView { session.gamepad.setButton($0, down: $1) }
                    .frame(width: padSide, height: padSide)
            }
        }
        .frame(height: height)
    }

    // MARK: - Sheets

    private var quickMenuSheet: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Control Style", selection: $session.controlMode) {
                        ForEach(ControlMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Widescreen", isOn: $session.widescreen)

                    Toggle("Closed Portrait 4:3", isOn: $session.coverPortrait43)

                    Toggle("Hide Battle HUD", isOn: $session.hideBattleHud)

                    Toggle("Permanent Run", isOn: $session.autoRun)

                    Toggle("Game on Bottom", isOn: $session.swapScreens)

                    HStack {
                        Text("Physical Controller")
                        Spacer()
                        Text(session.gamepad.connectedControllerName ?? "None connected")
                            .foregroundStyle(.secondary)
                    }
                    if session.hinge.available {
                        HStack {
                            Text("Hinge")
                            Spacer()
                            Text("\(session.hinge.status.rawValue) (\(Int((session.hinge.angleDegrees ?? 0).rounded()))°)")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Display & Controls")
                }

                Section {
                    Picker("CRT Preset", selection: $session.crtFilter) {
                        ForEach(CRTFilter.allCases) { f in
                            Text(f.label).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("Scanlines", isOn: $session.crtScanlines)
                    Toggle("Phosphor Mask", isOn: $session.crtMask)
                    Toggle("Glow / Bloom", isOn: $session.crtGlow)
                    Toggle("Curvature", isOn: $session.crtCurvature)
                } header: {
                    Text("CRT Filter")
                } footer: {
                    Text("Pick a preset or toggle individual CRT effects live.")
                }

                Section {
                    ForEach(0..<3, id: \.self) { slot in
                        HStack {
                            Text("Slot \(slot + 1)")
                                .font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Button("Save") {
                                session.saveState(slot)
                            }
                            .buttonStyle(.bordered)
                            Button("Load") {
                                session.loadState(slot)
                                session.presentQuickMenu = false
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!session.stateSlotsUsed[slot])
                        }
                    }
                } header: {
                    Text("Quick Save")
                } footer: {
                    Text("Quick saves capture the exact moment. Your in-game saves at save points are kept separately and are never rolled back by loading one.")
                }

                Section {
                    Stepper("Fast-forward: \(session.fastForwardSpeed)×", value: $session.fastForwardSpeed, in: 2...6)
                    Toggle("Show enemy HP", isOn: $session.revealEnemyHP)
                } header: {
                    Text("Game")
                } footer: {
                    Text("Enemy HP is hidden by default, as the game intends.")
                }

                if session.controlMode == .hybrid || session.controlMode == .touchScreen {
                    Section("Touch Controls") {
                        controlRow("Drag on game", "Move · pull further to run")
                        controlRow("Tap on game", "A: talk, check, confirm")
                        controlRow("Two-finger tap", "B: cancel")
                        controlRow("Menu", "X: open the game menu")
                        controlRow("FF", "Toggle fast-forward")
                    }
                } else {
                    Section("Controller") {
                        controlRow("A (Right)", "Talk, check, confirm")
                        controlRow("B (Bottom)", "Cancel · hold to run")
                        controlRow("X (Top)", "Menu")
                        controlRow("L + R", "Run from battle")
                        controlRow("R2", "Hold to fast-forward")
                        controlRow("L2", "Next companion tab")
                    }
                }

                Section("ROM & Saves") {
                    Button {
                        session.presentQuickMenu = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            session.presentSaveImporter = true
                        }
                    } label: {
                        Label("Import SNES Save (.srm)", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        session.presentQuickMenu = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            session.presentRomPicker = true
                        }
                    } label: {
                        Label("Change ROM File", systemImage: "folder")
                    }

                    Button(role: .destructive) {
                        session.resetGame()
                        session.presentQuickMenu = false
                    } label: {
                        Label("Reset Game (unsaved progress is lost)", systemImage: "arrow.counterclockwise")
                    }
                }
            }
            .navigationTitle("Chrono Duo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.presentQuickMenu = false }
                }
            }
            .onAppear { session.refreshStateSlots() }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }

    private func controlRow(_ key: String, _ desc: String) -> some View {
        HStack {
            Text(key).font(.system(size: 13, weight: .semibold, design: .monospaced))
            Spacer()
            Text(desc).font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}
