import SwiftUI
import UIKit

/// Direct touch layer over the Chrono Trigger game screen (EarthBound Duo style).
///
/// - **On open field or overworld (`isFieldIdle == true`):**
///   - **Tap a spot on the ground/door/NPC:** Crono walks directly to that world position,
///     with a subtle golden destination ring tracked in world space until arrival.
///   - **Tap on/near Crono:** Immediate Talk / Check (`A`).
///   - **Touch & hold / glide finger:** Continuous follow-the-finger (*Phantom Hourglass* style —
///     Crono walks smoothly toward your finger; hold further out to run).
///   - **2-finger tap:** Opens the in-game menu (`X`).
/// - **In dialogue, menus, battles, title, or cutscenes (`isFieldIdle == false`):**
///   - **Tap anywhere:** Confirm / Advance (`A`).
///   - **Swipe Up / Down / Left / Right:** Step cursor in menus, battles, and file select.
///   - **2-finger tap:** Back / Cancel (`B`).
struct GameTouchSurface: UIViewRepresentable {
    let bridge: CTEngineBridge
    let isFieldIdle: Bool
    var holdJoystickMode: Bool = false
    var gameAspect: CGFloat? = nil
    let walkTarget: CGPoint?
    let onHoldButton: (CTButton, Bool) -> Void
    let onPulseButton: (CTButton) -> Void
    let onInputActivity: () -> Void

    func makeUIView(context: Context) -> SurfaceView {
        let v = SurfaceView()
        v.bridge = bridge
        v.isFieldIdle = isFieldIdle
        v.holdJoystickMode = holdJoystickMode
        v.gameAspect = gameAspect
        v.walkTarget = walkTarget
        v.onHoldButton = onHoldButton
        v.onPulseButton = onPulseButton
        v.onInputActivity = onInputActivity
        return v
    }

    func updateUIView(_ uiView: SurfaceView, context: Context) {
        uiView.bridge = bridge
        uiView.isFieldIdle = isFieldIdle
        if uiView.holdJoystickMode != holdJoystickMode {
            uiView.holdJoystickMode = holdJoystickMode
            if !holdJoystickMode { uiView.releaseHoldJoystick() }
        }
        uiView.gameAspect = gameAspect
        if uiView.walkTarget != walkTarget {
            uiView.walkTarget = walkTarget
            uiView.setNeedsDisplay()
        }
        uiView.onHoldButton = onHoldButton
        uiView.onPulseButton = onPulseButton
        uiView.onInputActivity = onInputActivity
    }

    final class SurfaceView: UIView {
        weak var bridge: CTEngineBridge?
        var isFieldIdle = false
        var holdJoystickMode = false
        var gameAspect: CGFloat? = nil
        var walkTarget: CGPoint?
        var onHoldButton: ((CTButton, Bool) -> Void)?
        var onPulseButton: ((CTButton) -> Void)?
        var onInputActivity: (() -> Void)?

        private var activeTouches: Set<UITouch> = []
        private var primaryTouch: UITouch?
        private var startPoint: CGPoint = .zero
        private var swipeOrigin: CGPoint = .zero
        private var currentPoint: CGPoint = .zero
        private var touchStartTime: TimeInterval = 0
        private var maxMovement: CGFloat = 0
        private var peakTouchCount = 0
        private var isFollowingFinger = false
        private var didMenuSwipe = false
        private var startedOnField = false
        private var followTimer: DispatchWorkItem?

        // Optional floating joystick for compact landscape mode
        private var isJoystickActive = false
        private var stickOrigin: CGPoint = .zero
        private var stickOffset: CGPoint = .zero
        private var activeStickDirs: Set<CTButton> = []
        private var isJoystickRunning = false
        private let stickWellRadius: CGFloat = 44
        private let stickMaxTravel: CGFloat = 36

        // Brief visual tap feedback ripple
        private var rippleCenter: CGPoint?
        private var rippleColor: UIColor = UIColor(red: 0.97, green: 0.85, blue: 0.38, alpha: 0.8)
        private var rippleWorkItem: DispatchWorkItem?

        private let haptics = UIImpactFeedbackGenerator(style: .light)
        private let menuStepDistance: CGFloat = 30

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isOpaque = false
            isMultipleTouchEnabled = true
            contentMode = .redraw
        }

        required init?(coder: NSCoder) { fatalError() }

        deinit {
            followTimer?.cancel()
            for b in activeStickDirs { onHoldButton?(b, false) }
            if isJoystickRunning { onHoldButton?(.B, false) }
        }

        func releaseHoldJoystick() {
            for b in activeStickDirs { onHoldButton?(b, false) }
            activeStickDirs.removeAll()
            if isJoystickRunning {
                isJoystickRunning = false
                onHoldButton?(.B, false)
            }
            if isJoystickActive {
                isJoystickActive = false
                stickOffset = .zero
                setNeedsDisplay()
            }
        }

        private func gameFrameRect() -> CGRect {
            guard let aspect = gameAspect, aspect > 0, bounds.width > 1, bounds.height > 1 else {
                return bounds
            }
            let viewAspect = bounds.width / bounds.height
            if viewAspect > aspect {
                let w = bounds.height * aspect
                return CGRect(x: (bounds.width - w) * 0.5, y: 0, width: w, height: bounds.height)
            } else {
                let h = bounds.width / aspect
                return CGRect(x: 0, y: (bounds.height - h) * 0.5, width: bounds.width, height: h)
            }
        }

        private func normalized(_ p: CGPoint) -> (CGFloat, CGFloat) {
            let gf = gameFrameRect()
            let nx = gf.width > 1 ? max(0, min(1, (p.x - gf.minX) / gf.width)) : 0.5
            let ny = gf.height > 1 ? max(0, min(1, (p.y - gf.minY) / gf.height)) : 0.5
            return (nx, ny)
        }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let gold = UIColor(red: 0.97, green: 0.85, blue: 0.38, alpha: 0.9)

            // World-tracked destination ring while Crono walks to a tapped spot
            if let wt = walkTarget, isFieldIdle, bounds.width > 1, bounds.height > 1 {
                let gf = gameFrameRect()
                let p = CGPoint(x: gf.minX + wt.x * gf.width, y: gf.minY + wt.y * gf.height)
                let outerR: CGFloat = 15
                let innerR: CGFloat = 4
                ctx.setFillColor(gold.withAlphaComponent(0.18).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - outerR, y: p.y - outerR, width: outerR * 2, height: outerR * 2))
                ctx.setStrokeColor(gold.cgColor)
                ctx.setLineWidth(2.0)
                ctx.strokeEllipse(in: CGRect(x: p.x - outerR, y: p.y - outerR, width: outerR * 2, height: outerR * 2))
                ctx.setFillColor(gold.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - innerR, y: p.y - innerR, width: innerR * 2, height: innerR * 2))
            }

            // Ghosted pixelated floating joystick in compact landscape holdJoystickMode
            if isJoystickActive {
                let pixelSize: CGFloat = 2.0
                let halfSpanPx = 30
                let dim = halfSpanPx * 2 + 1
                var c = CTPixelCanvas(width: dim, height: dim)
                let cx = halfSpanPx, cy = halfSpanPx
                let r = Int((stickWellRadius / pixelSize).rounded())
                let rimCol = isJoystickRunning ? CTTheme.hexAccent : CTTheme.hexBorder
                c.fillCircle(cx: cx, cy: cy, r: r, color: CTTheme.hexBg, alpha: 120)
                c.strokeCircle(cx: cx, cy: cy, r: r, thickness: 1, color: rimCol, alpha: 190)

                let travelPx = stickMaxTravel / pixelSize
                let kx = cx + Int((stickOffset.x * travelPx).rounded())
                let ky = cy + Int((stickOffset.y * travelPx).rounded())
                c.fillCircle(cx: kx, cy: ky, r: 10, color: isJoystickRunning ? CTTheme.hexPanelHi : CTTheme.hexPanel, alpha: 195)
                c.strokeCircle(cx: kx, cy: ky, r: 10, thickness: 1, color: rimCol, alpha: 235)

                if let cg = c.makeCGImage() {
                    let span = CGFloat(dim) * pixelSize
                    let drawRect = CGRect(x: stickOrigin.x - span * 0.5, y: stickOrigin.y - span * 0.5, width: span, height: span)
                    ctx.interpolationQuality = .none
                    UIImage(cgImage: cg).draw(in: drawRect)
                }
            }

            // Subtle target dot under finger while leading Crono
            if isFollowingFinger && isFieldIdle {
                let r: CGFloat = 11
                let p = currentPoint
                let ring = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                ctx.setFillColor(gold.withAlphaComponent(0.24).cgColor)
                ctx.fillEllipse(in: ring)
                ctx.setStrokeColor(gold.cgColor)
                ctx.setLineWidth(1.6)
                ctx.strokeEllipse(in: ring)
            }

            // Brief tap ripple
            if let rc = rippleCenter {
                let r: CGFloat = 20
                let ring = CGRect(x: rc.x - r, y: rc.y - r, width: r * 2, height: r * 2)
                ctx.setFillColor(rippleColor.withAlphaComponent(0.18).cgColor)
                ctx.fillEllipse(in: ring)
                ctx.setStrokeColor(rippleColor.cgColor)
                ctx.setLineWidth(1.8)
                ctx.strokeEllipse(in: ring)
            }
        }

        private func showRipple(at point: CGPoint, gold: Bool = true) {
            rippleCenter = point
            rippleColor = gold
                ? UIColor(red: 0.97, green: 0.85, blue: 0.38, alpha: 0.85)
                : UIColor(red: 0.65, green: 0.78, blue: 0.95, alpha: 0.85)
            setNeedsDisplay()
            rippleWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.rippleCenter = nil
                self?.setNeedsDisplay()
            }
            rippleWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: item)
        }

        private func beginFollowing(at p: CGPoint) {
            guard !isFollowingFinger, isFieldIdle else { return }
            isFollowingFinger = true
            currentPoint = p
            let (nx, ny) = normalized(p)
            bridge?.setFollowFingerNormX(nx, y: ny)
            onInputActivity?()
            setNeedsDisplay()
        }

        private func beginHoldJoystick(at origin: CGPoint, current: CGPoint) {
            guard !isJoystickActive else { return }
            bridge?.clearWalkTarget()
            isJoystickActive = true
            stickOrigin = origin
            stickOffset = .zero
            haptics.impactOccurred(intensity: 0.3)
            updateHoldJoystick(to: current)
        }

        private func updateHoldJoystick(to p: CGPoint) {
            var dx = p.x - stickOrigin.x
            var dy = p.y - stickOrigin.y
            let travel = max(1, stickMaxTravel)
            var rawDist = hypot(dx, dy)

            let followLimit = travel + 20
            if rawDist > followLimit {
                let pull = rawDist - followLimit
                stickOrigin.x = max(16, min(bounds.width - 16, stickOrigin.x + (dx / rawDist) * pull))
                stickOrigin.y = max(16, min(bounds.height - 16, stickOrigin.y + (dy / rawDist) * pull))
                dx = p.x - stickOrigin.x
                dy = p.y - stickOrigin.y
                rawDist = hypot(dx, dy)
            }

            let normDist = min(1.0, rawDist / travel)
            stickOffset = rawDist > 0.1 ? CGPoint(x: (dx / rawDist) * normDist, y: (dy / rawDist) * normDist) : .zero

            var nextDirs: Set<CTButton> = []
            if normDist >= 0.20 {
                if isFieldIdle {
                    let angle = atan2(dy, dx)
                    if angle > -2.7489 && angle < -0.3927 { nextDirs.insert(.up) }
                    if angle > 0.3927 && angle < 2.7489 { nextDirs.insert(.down) }
                    if abs(angle) < 1.1781 { nextDirs.insert(.right) }
                    if abs(angle) > 1.9635 { nextDirs.insert(.left) }
                } else {
                    if abs(dx) >= abs(dy) {
                        nextDirs.insert(dx >= 0 ? .right : .left)
                    } else {
                        nextDirs.insert(dy >= 0 ? .down : .up)
                    }
                }
            }

            for b in activeStickDirs.subtracting(nextDirs) { onHoldButton?(b, false) }
            for b in nextDirs.subtracting(activeStickDirs) { onHoldButton?(b, true) }
            activeStickDirs = nextDirs

            let wantRun = isFieldIdle && rawDist >= travel * 1.15 && !nextDirs.isEmpty
            if wantRun != isJoystickRunning {
                isJoystickRunning = wantRun
                onHoldButton?(.B, wantRun)
            }
            onInputActivity?()
            setNeedsDisplay()
        }

        private func handleNonFieldSwipe(to p: CGPoint) {
            let dx = p.x - swipeOrigin.x
            let dy = p.y - swipeOrigin.y
            if hypot(dx, dy) < menuStepDistance { return }
            let btn: CTButton = abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)
            swipeOrigin = p
            didMenuSwipe = true
            haptics.impactOccurred(intensity: 0.4)
            onPulseButton?(btn)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            activeTouches.formUnion(touches)
            peakTouchCount = max(peakTouchCount, activeTouches.count)
            onInputActivity?()

            if activeTouches.count >= 2 {
                followTimer?.cancel()
                followTimer = nil
                if isFollowingFinger {
                    isFollowingFinger = false
                    bridge?.clearWalkTarget()
                }
                releaseHoldJoystick()
                setNeedsDisplay()
                return
            }

            if primaryTouch == nil, let t = touches.first {
                primaryTouch = t
                let p = t.location(in: self)
                startPoint = p
                swipeOrigin = p
                currentPoint = p
                touchStartTime = t.timestamp
                maxMovement = 0
                isFollowingFinger = false
                isJoystickActive = false
                didMenuSwipe = false
                startedOnField = isFieldIdle
                haptics.prepare()

                followTimer?.cancel()
                if holdJoystickMode {
                    let item = DispatchWorkItem { [weak self] in
                        guard let self, self.primaryTouch != nil, self.activeTouches.count == 1 else { return }
                        self.beginHoldJoystick(at: self.startPoint, current: self.currentPoint)
                    }
                    followTimer = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: item)
                } else if isFieldIdle {
                    let item = DispatchWorkItem { [weak self] in
                        guard let self, self.primaryTouch != nil, self.activeTouches.count == 1 else { return }
                        self.beginFollowing(at: self.currentPoint)
                    }
                    followTimer = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard activeTouches.count == 1, let t = primaryTouch, touches.contains(t) else { return }
            let p = t.location(in: self)
            currentPoint = p
            let dist = hypot(p.x - startPoint.x, p.y - startPoint.y)
            maxMovement = max(maxMovement, dist)

            if holdJoystickMode {
                if !isJoystickActive && dist >= 10 {
                    followTimer?.cancel()
                    followTimer = nil
                    beginHoldJoystick(at: startPoint, current: p)
                } else if isJoystickActive {
                    updateHoldJoystick(to: p)
                }
                return
            }

            if !startedOnField && isFieldIdle { startedOnField = true }

            if startedOnField && isFieldIdle {
                if !isFollowingFinger && dist > 12 {
                    followTimer?.cancel()
                    followTimer = nil
                    beginFollowing(at: p)
                } else if isFollowingFinger {
                    let (nx, ny) = normalized(p)
                    bridge?.setFollowFingerNormX(nx, y: ny)
                    onInputActivity?()
                    setNeedsDisplay()
                }
            } else {
                handleNonFieldSwipe(to: p)
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            let lastPoint = touches.first?.location(in: self) ?? currentPoint
            let elapsed = (touches.first?.timestamp ?? CACurrentMediaTime()) - touchStartTime

            for t in touches {
                activeTouches.remove(t)
                if t == primaryTouch { primaryTouch = nil }
            }
            guard activeTouches.isEmpty else { return }

            followTimer?.cancel()
            followTimer = nil

            if isJoystickActive {
                releaseHoldJoystick()
                peakTouchCount = 0
                didMenuSwipe = false
                return
            }

            if isFollowingFinger {
                isFollowingFinger = false
                bridge?.clearWalkTarget()
                setNeedsDisplay()
                peakTouchCount = 0
                return
            }

            let wasQuickTap = !didMenuSwipe && maxMovement < 16 && elapsed < 0.35
            if wasQuickTap {
                if peakTouchCount >= 2 {
                    bridge?.clearWalkTarget()
                    haptics.impactOccurred(intensity: 0.65)
                    showRipple(at: lastPoint, gold: false)
                    // Two-finger tap: open in-game menu on field, or Back/Cancel in menus & dialogue
                    onPulseButton?(isFieldIdle ? .X : .B)
                } else if isFieldIdle {
                    let (nx, ny) = normalized(lastPoint)
                    let walking = bridge?.setWalkTargetNormX(nx, y: ny) ?? false
                    haptics.impactOccurred(intensity: walking ? 0.35 : 0.55)
                    showRipple(at: lastPoint, gold: true)
                    if !walking {
                        onPulseButton?(.A)
                    }
                } else {
                    haptics.impactOccurred(intensity: 0.45)
                    showRipple(at: lastPoint, gold: true)
                    onPulseButton?(.A)
                }
            }

            peakTouchCount = 0
            didMenuSwipe = false
            setNeedsDisplay()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            activeTouches.subtract(touches)
            if let p = primaryTouch, touches.contains(p) { primaryTouch = nil }
            if activeTouches.isEmpty {
                followTimer?.cancel()
                followTimer = nil
                releaseHoldJoystick()
                if isFollowingFinger {
                    isFollowingFinger = false
                    bridge?.clearWalkTarget()
                }
                peakTouchCount = 0
                didMenuSwipe = false
                setNeedsDisplay()
            }
        }
    }
}
