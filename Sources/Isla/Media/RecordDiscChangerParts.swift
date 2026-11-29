import SwiftUI
import IslandCore

// Piezas del selector de discos: disco individual y superficie de giro.

struct ChangerDisc: View {
    let artwork: NSImage?
    let palette: RecordPlayerPalette
    let emphasized: Bool
    /// Studio style: coloured stand-in while there is no cover.
    var placeholder: Color?

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.07))
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .scaledToFill()
            } else if let placeholder {
                Circle().fill(placeholder)
                Circle().fill(AngularGradient(colors: [.white.opacity(0.22), .clear, .white.opacity(0.12), .clear, .white.opacity(0.22)], center: .center))
                Circle().strokeBorder(.black.opacity(0.25), lineWidth: 1).padding(9)
                Circle().strokeBorder(.black.opacity(0.18), lineWidth: 1).padding(15)
            } else {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.16), Color(white: 0.05)],
                            center: .center,
                            startRadius: 2,
                            endRadius: 40
                        )
                    )
            }
            Circle()
                .strokeBorder(.white.opacity(emphasized ? 0.35 : 0.12), lineWidth: emphasized ? 1.3 : 0.7)
            Circle()
                .fill(.black)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.6))
        }
        .clipShape(Circle())
    }
}

struct ChangerTurnSurface: NSViewRepresentable {
    /// Visible part from the centre; gestures beyond it belong to the platter.
    var reach: CGFloat?
    let onTorque: (Double) -> Void
    let onFinish: (Bool) -> Void
    /// While open, the real pointer is watched: a drag a button swallowed, or a gesture cut short, never says it ended.
    var watchesPointer = false
    var onPointerLeft: () -> Void = {}

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.onTorque = onTorque
        view.onFinish = onFinish
        view.reach = reach
        view.onPointerLeft = onPointerLeft
        view.watchPointer(watchesPointer)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.onTorque = onTorque
        view.onFinish = onFinish
        view.reach = reach
        view.onPointerLeft = onPointerLeft
        view.watchPointer(watchesPointer)
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    final class Surface: NSView {
        var onTorque: ((Double) -> Void)?
        var onFinish: ((Bool) -> Void)?
        var reach: CGFloat?
        private var monitor: Any?
        var onPointerLeft: (() -> Void)?
        private var pointerTimer: Timer?
        private var outsideSince: Date?
        private var lastGesture = Date.distantPast

        func watchPointer(_ watching: Bool) {
            guard watching != (pointerTimer != nil) else { return }
            pointerTimer?.invalidate()
            pointerTimer = nil
            outsideSince = nil
            guard watching else { return }
            let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkPointer() }
            }
            RunLoop.main.add(timer, forMode: .common)
            pointerTimer = timer
        }

        private func checkPointer(now: Date = Date()) {
            guard let window else { return }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let busy = NSEvent.pressedMouseButtons != 0 || (active && now.timeIntervalSince(lastGesture) < 0.8)
            if busy || Self.contains(point, bounds: bounds, reach: reach) { outsideSince = nil; return }
            guard let since = outsideSince else { outsideSince = now; return }
            guard now.timeIntervalSince(since) >= 0.2 else { return }
            outsideSince = nil
            active = false
            onPointerLeft?()
        }

        /// The open tray: the visible half circle and a little margin.
        static func contains(_ point: CGPoint, bounds: CGRect, reach: CGFloat?) -> Bool {
            let radius = (reach ?? bounds.width / 2) + 10
            let dx = point.x - bounds.midX, dy = point.y - bounds.midY
            return dx >= -4 && hypot(dx, dy) <= radius
        }

        private var active = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { stop() }; super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .rotate]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func stop() {
            watchPointer(false)
            if active {
                active = false
                RecordGestureClaim.selectorActive = false
                onFinish?(true)
            }
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window else { return event }
            lastGesture = Date()
            if event.type == .rotate { return handleRotate(event) }
            return handleScroll(event)
        }

        private func insideVisibleHalf(_ point: CGPoint) -> Bool {
            guard bounds.width > 8, bounds.height > 8 else { return false }
            guard point.x >= bounds.midX - 2 else { return false }
            let dx = point.x - bounds.midX
            let dy = point.y - bounds.midY
            if let reach, dx > reach { return false }
            return hypot(dx, dy) <= max(bounds.width, bounds.height) * 0.55
        }

        private func handleRotate(_ event: NSEvent) -> NSEvent? {
            let point = convert(event.locationInWindow, from: nil)
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                active = insideVisibleHalf(point)
            } else if !active, event.phase.isEmpty || event.phase.contains(.changed) {
                active = insideVisibleHalf(point)
            }
            guard active else { return event }
            if event.phase.contains(.cancelled) {
                active = false
                DispatchQueue.main.async { self.onFinish?(true) }
                return nil
            }
            let degrees = -Double(event.rotation)
            if degrees != 0 {
                DispatchQueue.main.async { self.onTorque?(degrees) }
            }
            if event.phase.contains(.ended) {
                active = false
                DispatchQueue.main.async { self.onFinish?(false) }
            }
            return nil
        }

        private func handleScroll(_ event: NSEvent) -> NSEvent? {
            guard event.hasPreciseScrollingDeltas else { return event }
            if event.momentumPhase.contains(.changed) || event.momentumPhase.contains(.ended) {
                return event
            }
            let point = convert(event.locationInWindow, from: nil)
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                active = insideVisibleHalf(point)
            } else if !active {
                active = insideVisibleHalf(point)
            }
            guard active else { return event }
            if event.phase.contains(.cancelled) {
                active = false
                DispatchQueue.main.async { self.onFinish?(true) }
                return nil
            }
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
            let dx = direction * event.scrollingDeltaX
            let dy = direction * event.scrollingDeltaY
            let fromCenter = CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY)
            let span = max(Double(bounds.width), 120)
            let r2 = max(span * span * 0.12, 36)
            let degrees = Double(fromCenter.x * dy - fromCenter.y * dx) / r2 * (180 / .pi) * 1.35
            if abs(degrees) > 0.01 {
                DispatchQueue.main.async { self.onTorque?(degrees) }
            }
            if event.phase.contains(.ended) {
                active = false
                DispatchQueue.main.async { self.onFinish?(false) }
            }
            return nil
        }
    }
}
