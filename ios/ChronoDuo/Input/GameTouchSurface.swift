import SwiftUI
import UIKit

/// Touch layer over the game screen.
/// - Drag anywhere: a floating 8-way stick appears where the finger landed. Pulling further
///   out holds B, which makes the party run on the field.
/// - Tap: A (talk, check, confirm).
/// - Two-finger tap: B (cancel / back).
struct GameTouchSurface: UIViewRepresentable {
    let onHoldButton: (CTButton, Bool) -> Void
    let onPulseButton: (CTButton) -> Void
    let onInputActivity: () -> Void

    func makeUIView(context: Context) -> SurfaceView {
        let v = SurfaceView()
        v.onHoldButton = onHoldButton
        v.onPulseButton = onPulseButton
        v.onInputActivity = onInputActivity
        return v
    }

    func updateUIView(_ uiView: SurfaceView, context: Context) {
        uiView.onHoldButton = onHoldButton
        uiView.onPulseButton = onPulseButton
        uiView.onInputActivity = onInputActivity
    }

    final class SurfaceView: UIView {
        var onHoldButton: ((CTButton, Bool) -> Void)?
        var onPulseButton: ((CTButton) -> Void)?
        var onInputActivity: (() -> Void)?

        private var activeTouch: UITouch?
        private var startPoint: CGPoint = .zero
        private var currentPoint: CGPoint = .zero
        private var maxDist: CGFloat = 0
        private var isDragging = false
        private var activeDirs: Set<CTButton> = []
        private var isRunning = false
        private var touchCountPeak = 0
        private let haptics = UIImpactFeedbackGenerator(style: .light)

        private let deadzone: CGFloat = 12
        private let runRadius: CGFloat = 52

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isOpaque = false
            isMultipleTouchEnabled = true
            contentMode = .redraw
        }

        required init?(coder: NSCoder) { fatalError() }

        override func draw(_ rect: CGRect) {
            guard isDragging, let ctx = UIGraphicsGetCurrentContext() else { return }
            let ringR: CGFloat = 46
            let gold = UIColor(red: 0.98, green: 0.82, blue: 0.36, alpha: 1)
            ctx.setFillColor(UIColor(red: 0.05, green: 0.08, blue: 0.22, alpha: 0.35).cgColor)
            ctx.fillEllipse(in: CGRect(x: startPoint.x - ringR, y: startPoint.y - ringR, width: ringR * 2, height: ringR * 2))
            ctx.setStrokeColor((isRunning ? gold : UIColor(white: 1, alpha: 0.45)).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: startPoint.x - ringR, y: startPoint.y - ringR, width: ringR * 2, height: ringR * 2))

            let dx = currentPoint.x - startPoint.x
            let dy = currentPoint.y - startPoint.y
            let dist = hypot(dx, dy)
            let clamped = min(dist, ringR)
            let px = dist > 0.1 ? startPoint.x + dx / dist * clamped : startPoint.x
            let py = dist > 0.1 ? startPoint.y + dy / dist * clamped : startPoint.y
            let puckR: CGFloat = 17
            ctx.setFillColor((isRunning ? gold.withAlphaComponent(0.7) : UIColor(white: 1, alpha: 0.45)).cgColor)
            ctx.fillEllipse(in: CGRect(x: px - puckR, y: py - puckR, width: puckR * 2, height: puckR * 2))
        }

        private func releaseAll() {
            for b in activeDirs { onHoldButton?(b, false) }
            activeDirs.removeAll()
            if isRunning {
                isRunning = false
                onHoldButton?(.B, false)
            }
        }

        private func updateMovement(to p: CGPoint) {
            currentPoint = p
            let dx = p.x - startPoint.x
            let dy = p.y - startPoint.y
            let dist = hypot(dx, dy)
            maxDist = max(maxDist, dist)
            if !isDragging && dist > deadzone {
                isDragging = true
                haptics.impactOccurred(intensity: 0.35)
            }
            guard isDragging else { return }

            var next: Set<CTButton> = []
            if dist > deadzone {
                let angle = atan2(dy, dx)
                if angle > -2.7489 && angle < -0.3927 { next.insert(.up) }
                if angle > 0.3927 && angle < 2.7489 { next.insert(.down) }
                if abs(angle) < 1.1781 { next.insert(.right) }
                if abs(angle) > 1.9635 { next.insert(.left) }
            }
            for b in activeDirs.subtracting(next) { onHoldButton?(b, false) }
            for b in next.subtracting(activeDirs) { onHoldButton?(b, true) }
            activeDirs = next

            let wantRun = dist >= runRadius && !next.isEmpty
            if wantRun != isRunning {
                isRunning = wantRun
                onHoldButton?(.B, wantRun)
            }
            setNeedsDisplay()
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            onInputActivity?()
            let count = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? touches.count
            touchCountPeak = max(touchCountPeak, count)
            if count >= 2 {
                // A second finger turns this into a two-finger tap: stop steering.
                releaseAll()
                isDragging = false
                setNeedsDisplay()
                return
            }
            guard activeTouch == nil, let t = touches.first else { return }
            activeTouch = t
            startPoint = t.location(in: self)
            currentPoint = startPoint
            maxDist = 0
            isDragging = false
            touchCountPeak = 1
            haptics.prepare()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard touchCountPeak < 2, let t = activeTouch, touches.contains(t) else { return }
            updateMovement(to: t.location(in: self))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            let remaining = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0
            if let t = activeTouch, touches.contains(t) { activeTouch = nil }
            guard remaining == 0 else { return }
            let wasDrag = isDragging || maxDist >= deadzone
            let peak = touchCountPeak
            isDragging = false
            activeTouch = nil
            touchCountPeak = 0
            releaseAll()
            setNeedsDisplay()
            if peak >= 2 {
                onPulseButton?(.B)
            } else if !wasDrag {
                onPulseButton?(.A)
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            activeTouch = nil
            isDragging = false
            touchCountPeak = 0
            releaseAll()
            setNeedsDisplay()
        }
    }
}
