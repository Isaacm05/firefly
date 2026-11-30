import AppKit
import SwiftUI

/// Click-through overlay that draws the "lantern" highlight: a warm pool of light, a ring around the
/// target, and a firefly that flies in, taps it and fades, on a loop. It never takes a click.
@MainActor
final class OverlayController {
    private var window: NSWindow?
    private var view: HighlightView?

    func showFinding(on screen: NSScreen) {
        ensureWindow(on: screen).configure(mode: .finding, target: nil)
    }

    func show(_ target: Target, on screen: NSScreen) {
        ensureWindow(on: screen).configure(mode: .showing, target: target)
    }

    func confirm() { view?.configure(mode: .confirmed, target: view?.target) }

    func hide() {
        view?.stop()
        window?.orderOut(nil)
        window = nil
        view = nil
    }

    private func ensureWindow(on screen: NSScreen) -> HighlightView {
        if let window, let view, window.frame == screen.frame { return view }
        hide()
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true                      // the learner clicks straight through
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.sharingType = .none
        let v = HighlightView(frame: NSRect(origin: .zero, size: screen.frame.size))
        w.contentView = v
        w.orderFrontRegardless()
        window = w
        view = v
        v.start()
        return v
    }
}

final class HighlightView: NSView {
    enum Mode { case finding, showing, confirmed }

    private(set) var target: Target?
    private var mode: Mode = .finding
    private var started = CACurrentMediaTime()
    private var timer: Timer?

    private var accent: NSColor { AppSettings.shared.accent }      // from Settings (yellow by default)
    private var sc: CGFloat { AppSettings.shared.scale }            // text size from Settings
    private let green = NSColor(srgbRed: 0.227, green: 0.659, blue: 0.227, alpha: 1)       // #3AA83A
    private let lime = NSColor(srgbRed: 0.784, green: 0.941, blue: 0.235, alpha: 1)        // #C8F03C
    private let ink = NSColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1)

    override var isFlipped: Bool { true }

    // Follow light/dark like the rest of the app: the card colours come from the Lime palette.
    private var cardColor: NSColor { NSColor(Lime.card) }
    private var inkColor: NSColor { NSColor(Lime.ink) }
    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    private var labelColor: NSColor { NSColor(Lime.text2) }

    /// Fills a rounded card with the mockup's soft shadow (0 18px 44px; 14% black, 55% in dark).
    private func fillCard(_ r: CGRect, radius: CGFloat) -> NSBezierPath {
        let box = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.55 : 0.14)
        shadow.shadowBlurRadius = 30
        shadow.shadowOffset = NSSize(width: 0, height: -14)
        shadow.set()
        cardColor.setFill()
        box.fill()
        NSGraphicsContext.restoreGraphicsState()
        return box
    }

    func configure(mode: Mode, target: Target?) {
        self.mode = mode
        self.target = target
        if mode == .showing {
            started = CACurrentMediaTime()
        }
        needsDisplay = true
    }

    func start() {
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.needsDisplay = true }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func stop() { timer?.invalidate(); timer = nil }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let now = CACurrentMediaTime() - started
        guard let target else { return }
        let rect = target.rect(in: bounds.size)
        let center = CGPoint(x: rect.midX, y: rect.midY)

        if mode == .showing { drawPool(ctx, at: center, t: now) }
        drawRing(ctx, rect: rect)
        if mode == .showing {
            drawFirefly(ctx, to: center, t: now)
            if AppSettings.shared.showCaptions {
                drawLabel(target, near: rect)
            }
        } else if mode == .confirmed {
            drawDone(above: rect)
        }
    }

    private func drawPool(_ ctx: CGContext, at c: CGPoint, t: Double) {
        let breathe = 0.85 + 0.15 * sin(t * 2.5)
        let colors = [accent.withAlphaComponent(0.2 * breathe).cgColor, accent.withAlphaComponent(0).cgColor] as CFArray
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: 170, options: [])
    }

    private func drawRing(_ ctx: CGContext, rect: CGRect) {
        let color = mode == .confirmed ? green : accent
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: -6), xRadius: 10, yRadius: 10)
        ctx.saveGState()
        let glow = NSShadow()
        glow.shadowColor = color.withAlphaComponent(0.55)
        glow.shadowBlurRadius = mode == .confirmed ? 0 : 14
        glow.shadowOffset = .zero
        glow.set()
        color.setStroke()
        path.lineWidth = 3
        path.stroke()
        ctx.restoreGState()
    }

    /// The firefly flies in (1.4 s), taps (0.35 s), fades (0.3 s), rests (1.2 s), then repeats.
    private func drawFirefly(_ ctx: CGContext, to c: CGPoint, t: Double) {
        let fly = 1.4, tap = 0.35, fade = 0.3, rest = 1.2
        let cycle = fly + tap + fade + rest
        let u = t.truncatingRemainder(dividingBy: cycle)
        // The firefly always takes off from the mouse as it is now, so the whole path follows it.
        let m = NSEvent.mouseLocation
        let f = window?.frame ?? .zero
        let start = window == nil ? CGPoint(x: max(60, c.x - 380), y: max(90, c.y - 260)) : CGPoint(x: m.x - f.minX, y: f.maxY - m.y)
        func pos(_ p: Double) -> CGPoint {
            let e = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2          // ease in-out
            let ctl = CGPoint(x: (start.x + c.x) / 2 - 40, y: min(start.y, c.y) - 90)
            let a = 1 - e
            return CGPoint(x: a * a * start.x + 2 * a * e * ctl.x + e * e * c.x,
                           y: a * a * start.y + 2 * a * e * ctl.y + e * e * c.y)
        }
        var alpha = 1.0
        var progress = 1.0
        if u < fly { progress = u / fly }
        else if u < fly + tap { progress = 1 }
        else if u < fly + tap + fade { alpha = 1 - (u - fly - tap) / fade }
        else { return }

        if u < fly {                                                   // trail: one unbroken ribbon, thin at the tail
            let n = 40, span = 0.3
            ctx.saveGState()
            ctx.setAlpha(0.55)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)     // segments overlap, so draw opaque and fade the layer once
            ctx.setLineCap(.round)
            ctx.setStrokeColor(accent.cgColor)
            for k in 0..<n {
                let a = pos(max(0, progress - span * Double(k + 1) / Double(n)))
                let b = pos(max(0, progress - span * Double(k) / Double(n)))
                ctx.setLineWidth(1.5 + 4.5 * (1 - Double(k) / Double(n)))
                ctx.move(to: a)
                ctx.addLine(to: b)
                ctx.strokePath()
            }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        if u >= fly && u < fly + tap {                                 // ripple
            let rp = (u - fly) / tap
            accent.withAlphaComponent(0.6 * (1 - rp)).setStroke()
            let r = 8 + 36 * rp
            let ring = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ring.lineWidth = 2.5
            ring.stroke()
        }
        let p = pos(progress)
        let colors = [NSColor.white.withAlphaComponent(alpha).cgColor,
                      accent.withAlphaComponent(0.85 * alpha).cgColor,
                      accent.withAlphaComponent(0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 1]) {
            ctx.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: 22, options: [])
        }
    }

    // MARK: chips

    /// One pill beside the target: what the helper said, plus the extra hint when there is one.
    private func drawLabel(_ t: Target, near rect: CGRect) {
        let line = NSMutableAttributedString(string: t.instruction, attributes: [.font: NSFont.systemFont(ofSize: 15 * sc, weight: .medium), .foregroundColor: inkColor])
        if t.needsCaption {
            line.append(NSAttributedString(string: "   " + t.caption, attributes: [.font: NSFont.systemFont(ofSize: 15 * sc), .foregroundColor: labelColor]))
        }
        let size = line.size()
        let h = size.height + 18
        let w = size.width + 56
        var x = rect.maxX - w + 10
        var y = rect.minY - h - 22
        if y < 60 { y = rect.maxY + 22 }
        x = min(max(16, x), bounds.maxX - w - 16)
        let r = CGRect(x: x, y: y, width: w, height: h)
        let box = fillCard(r, radius: h / 2)
        accent.setStroke(); box.lineWidth = 2; box.stroke()
        NSColor(Lime.amber).setFill()
        NSBezierPath(ovalIn: CGRect(x: r.minX + 18, y: r.midY - 5, width: 10, height: 10)).fill()
        line.draw(at: CGPoint(x: r.minX + 38, y: r.midY - size.height / 2))
    }

    private func drawDone(above rect: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor(srgbRed: 0.106, green: 0.149, blue: 0, alpha: 1), .kern: 0.5]
        let text = "✓ DONE"
        let size = (text as NSString).size(withAttributes: attrs)
        let r = CGRect(x: rect.maxX - size.width - 20 + 8, y: rect.minY - 36, width: size.width + 20, height: 22)
        lime.setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        (text as NSString).draw(at: CGPoint(x: r.minX + 10, y: r.midY - size.height / 2), withAttributes: attrs)
    }
}
