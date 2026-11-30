import AppKit
import SwiftUI

/// Menu bar icon: a hollow ring when off, a glowing amber dot when live.
enum OrbImage {
    static func make(live: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 20)
        let img = NSImage(size: size, flipped: false) { rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            if live {
                let amber = NSColor(srgbRed: 1, green: 0.714, blue: 0.239, alpha: 1)
                let colors = [amber.withAlphaComponent(0.55).cgColor, amber.withAlphaComponent(0).cgColor] as CFArray
                if let ctx = NSGraphicsContext.current?.cgContext,
                   let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: 10, options: [])
                }
                amber.setFill()
                NSBezierPath(ovalIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)).fill()
            } else {
                NSColor.black.setStroke()
                let ring = NSBezierPath(ovalIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
                ring.lineWidth = 1.6
                ring.stroke()
            }
            return true
        }
        img.isTemplate = !live          // the off ring follows the menu bar's light/dark appearance
        return img
    }
}

// MARK: Lime theme (matches the Lime for Mac mockup)

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: opacity)
    }
    init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
    }
}

enum Lime {
    static let card = Color(light: Color(hex: 0xFFFFFF), dark: Color(hex: 0x171717))
    static let tint = Color(light: Color(hex: 0xF3F3F0), dark: Color(hex: 0x202020))       // --glass-2
    static let hair = Color(light: Color.black.opacity(0.11), dark: Color.white.opacity(0.12))
    static let ink = Color(light: Color(hex: 0x111111), dark: Color(hex: 0xF2F2EE))
    static let inkOn = Color(light: Color(hex: 0xFFFFFF), dark: Color(hex: 0x0B0B0B))
    static let text2 = Color(light: Color(hex: 0x6B6B66), dark: Color(hex: 0xA3A39B))
    static let crit = Color(light: Color(hex: 0xC0392B), dark: Color(hex: 0xFF8F84))
    static let lime = Color(hex: 0xC8F03C)
    static let amber = Color(hex: 0xFFB63D)
    static let shadow = Color(light: Color.black.opacity(0.14), dark: Color.black.opacity(0.55))
}

struct PillStyle: ButtonStyle {
    var kind: Kind = .primary
    enum Kind { case primary, outline, danger }
    func makeBody(configuration: Configuration) -> some View {
        let fg: Color = kind == .primary ? Lime.inkOn : (kind == .danger ? Lime.crit : Lime.ink)
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(fg)
            .padding(.horizontal, 22).frame(minHeight: 44)
            .background(Capsule().fill(kind == .primary ? Lime.ink : Color.clear))
            .overlay(Capsule().stroke(Lime.hair, lineWidth: kind == .primary ? 0 : 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct Orb: View {
    var live = true
    var body: some View {
        Circle().fill(live ? Lime.amber : Color.clear)
            .overlay(Circle().stroke(Lime.text2, lineWidth: live ? 0 : 1.5))
            .frame(width: 10, height: 10)
            .shadow(color: live ? Lime.amber.opacity(0.5) : .clear, radius: 6)
    }
}

struct CallOption: View {
    let symbol: String, title: String, sub: String, selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17, weight: .regular))
                .foregroundColor(selected ? Lime.ink : Lime.text2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .medium)).foregroundColor(Lime.ink)
                Text(sub).font(.system(size: 12)).foregroundColor(Lime.text2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(RoundedRectangle(cornerRadius: 22).fill(selected ? Lime.card : Lime.tint))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(selected ? Lime.ink : Color.clear, lineWidth: 2))
        .overlay(alignment: .topTrailing) {
            if selected {
                Circle().fill(Lime.lime).frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Lime.ink, lineWidth: 1)).padding(12)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }
}

/// The start card that opens under the menu bar icon.
struct StartCard: View {
    @ObservedObject var session: SessionController
    var arrowX: CGFloat
    var onResize: () -> Void = {}
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var ui = UIState.shared

    private var startPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Orb(live: session.isLive)
                Text("Firefly").font(.system(size: 13, weight: .medium)).foregroundColor(Lime.text2)
            }.padding(.bottom, 16)
            Text(session.isLive ? "Firefly is on" : "Start a session").font(.system(size: 28, weight: .medium)).tracking(-0.85)
                .foregroundColor(Lime.ink).padding(.bottom, 4)
            Text(session.isLive ? session.status : "How are you talking to your helper?")
                .font(.system(size: 14)).foregroundColor(Lime.text2).lineLimit(3).padding(.bottom, 16)
            if !session.isLive {
                HStack(spacing: 10) {
                    Button { settings.callType = 0 } label: { CallOption(symbol: "video", title: "Video call", sub: "Screen share", selected: settings.callType == 0) }
                        .buttonStyle(.plain)
                    Button { settings.callType = 1 } label: { CallOption(symbol: "phone", title: "Phone", sub: "On speaker", selected: settings.callType == 1) }
                        .buttonStyle(.plain)
                }.padding(.bottom, 20)
                Button { session.start() } label: { Text("Start Firefly").frame(maxWidth: .infinity) }
                    .buttonStyle(PillStyle()).controlSize(.large)
            } else {
                Button { session.stop() } label: { Text("Stop Firefly").frame(maxWidth: .infinity) }
                    .buttonStyle(PillStyle(kind: .danger))
            }
            HStack(alignment: .center, spacing: 12) {
                Text(!session.isLive ? "Firefly points. It never clicks or types for you.\n" + (session.live ? "Live: connected to the grounding API." : "Mock mode: canned answers, no server.")
                                     : "Firefly points. It never clicks or types for you.")
                    .font(.system(size: 12)).foregroundColor(Lime.text2)
                Spacer(minLength: 0)
                Button("Settings") { ui.startPage = .settings; DispatchQueue.main.async { onResize() } }.buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium)).foregroundColor(Lime.text2)
            }.padding(.top, 14)
        }
    }

    var body: some View {
        Group {
            if ui.startPage == .settings {
                SettingsView(embedded: true,
                             onClose: { ui.startPage = .start; DispatchQueue.main.async { onResize() } },
                             onResize: onResize)
            } else {
                startPage
            }
        }
        .padding(28).frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 26).fill(Lime.card).shadow(color: Lime.shadow, radius: 12, y: 6))
        .background(alignment: .topLeading) {                                  // the arrow that points at the icon
            RoundedRectangle(cornerRadius: 3).fill(Lime.card).frame(width: 16, height: 16)
                .rotationEffect(.degrees(45)).offset(x: arrowX - 8, y: -7)
        }
        .padding(.horizontal, 24).padding(.bottom, 40).padding(.top, 14)
    }
}

/// Shared UI flags the SwiftUI views read.
final class UIState: ObservableObject {
    static let shared = UIState()
    enum StartPage { case start, settings }
    @Published var settingsOpen = false
    @Published var startPage: StartPage = .start      // the start card can show settings as a page, with Back
}

/// The little animated bars next to the status (frame 03). Purely visual until live audio is wired in.
struct Waveform: View {
    private let base: [CGFloat] = [8, 15, 7, 17, 10, 13, 6]
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<base.count, id: \.self) { i in
                    let phase = sin(t * 5.7 + Double(i) * 0.9) * 0.5 + 0.5          // 0...1, each bar out of step
                    Capsule().fill(Lime.ink).frame(width: 3, height: 5 + (base[i] - 5) * (0.35 + 0.65 * CGFloat(phase)))
                }
            }.frame(height: 18)
        }
    }
}

struct BarButton: View {
    let title: String
    let icon: AnyView
    var kind: Kind = .outline
    var action: () -> Void
    enum Kind { case outline, on, danger }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                Text(title).font(.system(size: 13, weight: .regular)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(kind == .on ? Lime.inkOn : (kind == .danger ? Lime.crit : Lime.ink))
            .padding(.horizontal, 14).frame(height: 34)
            .background(Capsule().fill(kind == .on ? Lime.ink : Color.clear))
            .overlay(Capsule().stroke(kind == .on ? Lime.ink : Lime.hair, lineWidth: 1))
            .contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}

/// The bar's typed field is off unless asked for: `defaults write edu.purdue.firefly.mac testInput -bool true`
/// (undo with `defaults delete edu.purdue.firefly.mac testInput`) or launch with FIREFLY_TEST_INPUT=1.
enum TestInput {
    static var enabled: Bool {
        ProcessInfo.processInfo.environment["FIREFLY_TEST_INPUT"] == "1" || UserDefaults.standard.bool(forKey: "testInput")
    }
}

/// The floating bar while Firefly is live (frame 03): status and waveform on the left, then Read aloud,
/// Settings and Stop. The typed field stands in for the helper's voice until speech is wired in.
struct ControlBar: View {
    @ObservedObject var session: SessionController
    @ObservedObject private var ui = UIState.shared
    var openSettings: () -> Void = {}
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Orb()
            Text(session.status).font(.system(size: 14, weight: .medium)).foregroundColor(Lime.ink).lineLimit(1)
            Waveform().padding(.leading, 4)
            Spacer(minLength: 12)
            if TestInput.enabled {
                TextField("Test: type what your helper said", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 13)).focused($focused).onSubmit(go)
                    .padding(.horizontal, 14).frame(width: 200, height: 32)
                    .background(Capsule().fill(Lime.tint))
            }
            Rectangle().fill(Lime.hair).frame(width: 1, height: 18).padding(.horizontal, 2)
            BarButton(title: "Read aloud", icon: AnyView(Image(systemName: "speaker.wave.1").font(.system(size: 14))),
                      action: { session.readCurrentAloud() })
            BarButton(title: "Settings", icon: AnyView(Image(systemName: "gearshape").font(.system(size: 14))),
                      kind: ui.settingsOpen ? .on : .outline, action: openSettings)
            BarButton(title: "Stop", icon: AnyView(RoundedRectangle(cornerRadius: 3).stroke(Lime.crit, lineWidth: 1.4).frame(width: 11, height: 11)),
                      kind: .danger, action: { session.stop() })
        }
        .padding(.leading, 18).padding(.trailing, 7).frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 20).fill(Lime.card).shadow(color: Lime.shadow, radius: 12, y: 6))
        .padding(.horizontal, 24).padding(.bottom, 36).padding(.top, 8)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focused = true } }
    }

    private func go() {
        session.submit(text); text = ""
    }
}

/// Frame 05: shown for a few seconds after Stop.
struct StoppedToast: View {
    var onStart: () -> Void
    var onClose: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundColor(Color(hex: 0x1B2600))
                .frame(width: 30, height: 30).background(Circle().fill(Lime.lime))
            VStack(alignment: .leading, spacing: 1) {
                Text("Firefly stopped").font(.system(size: 17, weight: .medium)).foregroundColor(Lime.ink)
                Text("Nothing from this call was saved.").font(.system(size: 13)).foregroundColor(Lime.text2)
            }.lineLimit(1).fixedSize()
            Spacer(minLength: 4)
            BarButton(title: "Start again", icon: AnyView(EmptyView()), action: onStart)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundColor(Lime.text2)
                    .frame(width: 34, height: 34).overlay(Circle().stroke(Lime.hair, lineWidth: 1)).contentShape(Circle())
            }.buttonStyle(.plain)
        }
        .padding(.vertical, 16).padding(.leading, 18).padding(.trailing, 14)
        .background(RoundedRectangle(cornerRadius: 26).fill(Lime.card).shadow(color: Lime.shadow, radius: 22, y: 18))
        .padding(.horizontal, 40).padding(.top, 14).padding(.bottom, 48)
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session = SessionController()
    private var item: NSStatusItem!
    private var startPanel: KeyPanel?
    private var barPanel: KeyPanel?
    private var settingsPanel: KeyPanel?
    private var settingsOutside: Any?
    private var stoppedPanel: KeyPanel?
    private var stoppedTimer: DispatchWorkItem?
    private var outsideClick: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.shared.applyAppearance()      // light by default
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = OrbImage.make(live: false)
        item.button?.toolTip = "Start Firefly"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        session.onHighlight = { [weak self] rect in self?.moveBar(avoiding: rect) }
        session.onLiveChange = { [weak self] live in
            guard let self else { return }
            self.item.button?.image = OrbImage.make(live: live)
            self.item.button?.toolTip = live ? "Firefly is listening" : "Start Firefly"
            self.closeStart()
            self.closeSettings()
            self.closeStopped()
            if live { self.showBar() } else { self.hideBar(); self.showStopped() }
        }
    }

    private func makePanel<V: View>(_ view: V) -> KeyPanel {
        let host = NSHostingView(rootView: view)
        host.setFrameSize(host.fittingSize)
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel],     // never activates Firefly, so the learner's app keeps focus and gets their first click
                         backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false          // NSPanel hides when the app is deactivated by default; ours must stay
        p.contentView = host
        return p
    }

    // MARK: where the menu bar icon is. Menu bar managers (Ice, Bartender) can push it off-screen, so fall back
    // to the top right, just under the menu bar.

    private func iconAnchor() -> (rect: CGRect, screen: NSScreen) {
        if let button = item.button, let bwin = button.window {
            let rect = bwin.convertToScreen(button.convert(button.bounds, to: nil))
            if let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) { return (rect, screen) }
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        return (CGRect(x: screen.frame.maxX - 90, y: screen.visibleFrame.maxY, width: 28, height: 24), screen)
    }

    // MARK: start card under the menu bar icon

    @objc private func toggle() {
        closeStopped()
        if startPanel != nil { closeStart(); return }
        let (iconRect, screen) = iconAnchor()
        let width: CGFloat = 380 + 48
        var x = iconRect.midX - width / 2
        x = min(max(screen.frame.minX + 8, x), screen.frame.maxX - width - 8)
        let arrowX = min(max(48, iconRect.midX - x - 24), 380 - 24)       // within the card, under the icon
        UIState.shared.startPage = .start
        session.refreshBackend()
        let panel = makePanel(StartCard(session: session, arrowX: arrowX, onResize: { [weak self] in self?.layoutStart(animated: true) }))
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: x, y: iconRect.minY - size.height + 4))
        panel.makeKeyAndOrderFront(nil)
        startPanel = panel
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closeStart() }
        }
    }

    /// Re-fits the start card when it swaps between the start page and settings. Its top stays under the icon.
    private func layoutStart(animated: Bool) {
        guard let panel = startPanel, let host = panel.contentView else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let (icon, _) = iconAnchor()
        let frame = NSRect(x: panel.frame.minX, y: icon.minY - size.height + 4, width: size.width, height: size.height)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func closeStart() {
        UIState.shared.startPage = .start
        startPanel?.orderOut(nil)
        startPanel = nil
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
    }

    // MARK: settings, anchored to the bar (live) or to the menu bar icon (off). Same button closes it again.

    private func toggleSettings() {
        if settingsPanel != nil { closeSettings(); return }
        let panel = makePanel(SettingsView(onClose: { [weak self] in self?.closeSettings() }, onResize: { [weak self] in self?.layoutSettings(animated: true) }))
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        settingsPanel = panel
        UIState.shared.settingsOpen = true
        layoutSettings(animated: false)
        panel.makeKeyAndOrderFront(nil)
        if barPanel == nil {       // under the icon: a click elsewhere dismisses it, like the start card
            settingsOutside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.closeSettings() }
            }
        }
    }

    private func closeSettings() {
        UIState.shared.settingsOpen = false
        settingsPanel?.orderOut(nil)
        settingsPanel = nil
        if let settingsOutside { NSEvent.removeMonitor(settingsOutside) }
        settingsOutside = nil
    }

    /// Floats the settings card just above the bar's right end (below it if the bar has moved to the top), or
    /// under the menu bar icon when Firefly is off. The edge nearest its anchor stays put when the height changes,
    /// so switching tabs makes it grow or drop away from the anchor.
    private func settingsOrigin(for size: CGSize) -> NSPoint {
        if let bar = barPanel {
            let b = bar.frame
            let screen = bar.screen ?? NSScreen.main ?? NSScreen.screens[0]
            let x = b.maxX - size.width + 16
            let y = b.midY > screen.frame.midY ? b.minY + 40 - size.height : b.maxY - 46
            return NSPoint(x: x, y: y)
        }
        let (icon, screen) = iconAnchor()
        var x = icon.midX - size.width / 2
        x = min(max(screen.frame.minX + 8, x), screen.frame.maxX - size.width - 8)
        return NSPoint(x: x, y: icon.minY - size.height + 18)
    }


    private func layoutSettings(animated: Bool) {
        guard let panel = settingsPanel, let host = panel.contentView else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let frame = NSRect(origin: settingsOrigin(for: size), size: size)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: "Firefly stopped" toast under the menu bar icon. Disappears on its own, or with Start again / close.

    private func showStopped() {
        let panel = makePanel(StoppedToast(onStart: { [weak self] in self?.session.start() }, onClose: { [weak self] in self?.closeStopped() }))
        let screen = iconAnchor().screen
        let size = panel.frame.size
        // top right, just under the menu bar; the card's own 40pt side and 14pt top padding are shadow room
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - size.width + 40 - 16, y: screen.visibleFrame.maxY - size.height + 14 - 8))
        panel.makeKeyAndOrderFront(nil)
        stoppedPanel = panel
        let hide = DispatchWorkItem { [weak self] in self?.closeStopped() }
        stoppedTimer = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: hide)
    }

    private func closeStopped() {
        stoppedTimer?.cancel()
        stoppedTimer = nil
        stoppedPanel?.orderOut(nil)
        stoppedPanel = nil
    }

    // MARK: floating bar above the Dock

    private func showBar() {
        hideBar()
        let screen = Capture.screenUnderCursor()
        let panel = makePanel(ControlBar(session: session, openSettings: { [weak self] in self?.toggleSettings() }).frame(width: min(screen.visibleFrame.width - 32, 980)))
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY))
        panel.makeKeyAndOrderFront(nil)
        barPanel = panel
    }

    /// Keeps the bar off the highlight: it sits above the Dock, and hops to the top of the screen when the
    /// highlight would be underneath it.
    private func moveBar(avoiding rect: CGRect?) {
        guard let panel = barPanel else { return }
        let screen = rect.flatMap { r in NSScreen.screens.first { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) } }
            ?? Capture.screenUnderCursor()
        let size = panel.frame.size
        let origin = BarPlacement.origin(visible: screen.visibleFrame, size: size, avoiding: rect)
        let target = NSRect(origin: origin, size: size)
        guard panel.frame != target else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in self?.layoutSettings(animated: false) })
    }

    private func hideBar() {
        barPanel?.orderOut(nil)
        barPanel = nil
    }
}

/// Where the floating bar sits: above the Dock normally, at the top when the highlight (or its caption and
/// lantern) would be underneath it. The bar panel has 8 pt of padding above its card and 36 pt below.
enum BarPlacement {
    static func origin(visible v: CGRect, size: CGSize, avoiding rect: CGRect?) -> CGPoint {
        let x = v.midX - size.width / 2
        let bottom = CGPoint(x: x, y: v.minY)
        let top = CGPoint(x: x, y: v.maxY - size.height)
        guard let rect else { return bottom }
        func card(_ o: CGPoint) -> CGRect { CGRect(x: o.x, y: o.y + 36, width: size.width, height: size.height - 44) }
        let keepClear = rect.insetBy(dx: -80, dy: -80)          // room for the ring, the caption and the lantern
        if !card(bottom).intersects(keepClear) { return bottom }
        if !card(top).intersects(keepClear) { return top }
        return card(bottom).midY > rect.midY ? top : bottom      // both clash: go to the side farther from it
    }
}
