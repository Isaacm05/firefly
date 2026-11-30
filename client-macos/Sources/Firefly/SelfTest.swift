import AppKit

/// `Firefly --selftest`: checks the parts that need no screen, window or server. Exit code 0 = pass.
enum SelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool) { print((ok ? "PASS " : "FAIL ") + name); if !ok { failures += 1 } }

        let plan = try? Mock.plan()
        check("decodes /plan", plan?.steps.count == 2 && plan?.target?.label == "Print")
        let locate = try? Mock.locate()
        check("decodes /locate (needs_caption)", locate?.target?.needsCaption == true)
        let nullTarget = try? JSONDecoder().decode(LocateResponse.self, from: Data(#"{"target":null}"#.utf8))
        check("decodes target: null", nullTarget != nil && nullTarget?.target == nil)

        if let t = plan?.target {
            let r = t.rect(in: CGSize(width: 1000, height: 500))
            check("maps normalized box to points", abs(r.minX - 705) < 0.01 && abs(r.minY - 406) < 0.01 && abs(r.width - 85) < 0.01)
        } else { check("maps normalized box to points", false) }

        let w = 2560, h = 1440
        let cs = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
           let img = ctx.makeImage(), let b64 = try? Capture.encode(img), let data = Data(base64Encoded: b64) {
            check("encodes a JPEG", data.starts(with: [0xFF, 0xD8]))
        } else { check("encodes a JPEG", false) }

        check("mock mode when no FIREFLY_API_URL", GroundingClient(env: [:]).isMock)
        check("live mode with FIREFLY_API_URL", !GroundingClient(env: ["FIREFLY_API_URL": "http://127.0.0.1:8000"]).isMock)
        let vis = CGRect(x: 0, y: 70, width: 1470, height: 886 - 30)      // Dock at the bottom, menu bar at the top
        let bar = CGSize(width: 880, height: 104)
        let printBtn = Target(x: 0.705, y: 0.812, w: 0.085, h: 0.05, label: "Print", instruction: "Click Print", caption: "", needsCaption: false, confidence: 0.9)
        let r = printBtn.rect(in: CGSize(width: 1470, height: 956))
        let appKit = CGRect(x: r.minX, y: 956 - r.maxY, width: r.width, height: r.height)       // bottom of the screen
        check("bar stays at the bottom with no highlight", BarPlacement.origin(visible: vis, size: bar, avoiding: nil).y == vis.minY)
        check("bar moves to the top when the highlight is at the bottom", BarPlacement.origin(visible: vis, size: bar, avoiding: appKit).y > 500)
        let high = CGRect(x: 700, y: 700, width: 100, height: 40)
        check("bar stays at the bottom when the highlight is high up", BarPlacement.origin(visible: vis, size: bar, avoiding: high).y == vis.minY)
        let tall = MainActor.assumeIsolated { NSHostingView(rootView: SettingsView(initialTab: 0)).fittingSize.height }
        let short = MainActor.assumeIsolated { NSHostingView(rootView: SettingsView(initialTab: 1)).fittingSize.height }
        check("Voice and call settings is shorter than Reading (the panel drops)", short > 0 && short < tall)
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}

import SwiftUI

/// `Firefly --render <dir>`: draws the start card and the live bar to PNGs (light and dark), so the look can
/// be checked without a screen or any permission.
@MainActor
enum RenderPreview {
    static func run(into dir: String) {
        _ = NSApplication.shared
        let session = SessionController()
        for (name, appearance, scheme) in [("light", NSAppearance.Name.aqua, ColorScheme.light), ("dark", .darkAqua, .dark)] {
            NSAppearance.current = NSAppearance(named: appearance)
            NSApp.appearance = NSAppearance(named: appearance)
            func save<V: View>(_ view: V, _ file: String) {
                let bg = scheme == .dark ? Color(hex: 0x1B1B1A) : Color(hex: 0xE3E3DE)
                let r = ImageRenderer(content: view.padding(20).background(bg).environment(\.colorScheme, scheme))
                r.scale = 2
                guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else { return }
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(file)-\(name).png"))
            }
            save(StartCard(session: session, arrowX: 300), "start")
            UIState.shared.startPage = .settings
            save(StartCard(session: session, arrowX: 300), "start-settings")
            UIState.shared.startPage = .start
            save(ControlBar(session: session).frame(width: 980), "bar")
            save(SettingsView(), "settings")
            save(SettingsView(initialTab: 1), "settings-voice")
            // the on-screen highlight, over a stand-in screen
            let hv = HighlightView(frame: NSRect(x: 0, y: 0, width: 900, height: 520))
            hv.configure(mode: .showing, target: Target(x: 0.62, y: 0.55, w: 0.14, h: 0.1, label: "Print", instruction: "Click Print",
                                                       caption: "Bottom right of the window", needsCaption: true, confidence: 0.9))
            if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                hv.cacheDisplay(in: hv.bounds, to: rep)
                let img = NSImage(size: hv.bounds.size)
                img.lockFocus()
                (scheme == .dark ? NSColor(srgbRed: 0.18, green: 0.18, blue: 0.19, alpha: 1) : NSColor(srgbRed: 0.85, green: 0.86, blue: 0.88, alpha: 1)).setFill()
                NSRect(origin: .zero, size: hv.bounds.size).fill()
                rep.draw(in: NSRect(origin: .zero, size: hv.bounds.size))
                img.unlockFocus()
                if let tiff = img.tiffRepresentation, let r2 = NSBitmapImageRep(data: tiff), let png = r2.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: "\(dir)/highlight-\(name).png"))
                }
            }
        }
        print("rendered into \(dir)")
    }
}

/// `Firefly --probe`: checks the backend from the command line. Finds the server, sends a synthetic
/// screenshot to /plan and says what came back. No screen or permission needed.
enum Probe {
    static func run() async -> Int32 {
        let client = GroundingClient()
        await client.detect()
        guard let url = client.baseURL else { print("No grounding API answering (tried \(GroundingClient.defaultLocal.absoluteString)). The app would use mock answers."); return 1 }
        print("Grounding API found at \(url.absoluteString)")
        guard let ctx = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let img = ctx.makeImage(), let b64 = try? Capture.encode(img) else { print("could not build a test image"); return 1 }
        do {
            let plan = try await client.plan(instruction: "Click Print", imageBase64: b64)
            print("/plan ok: \(plan.steps.count) step(s), target: \(plan.target?.label ?? "none")")
            return 0
        } catch GroundingError.badStatus(let code) {
            print("/plan answered HTTP \(code)" + (code == 502 ? " (model error: is GEMINI_API_KEY set in backend/.env?)" : ""))
        } catch {
            print("/plan failed: \(error)")
        }
        return 1
    }
}
