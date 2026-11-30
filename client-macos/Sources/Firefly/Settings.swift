import AppKit
import AVFoundation
import SwiftUI

/// Learner preferences, saved in UserDefaults (nothing else is stored, NFR-03).
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let scales: [CGFloat] = [0.85, 1, 1.2]
    static let colors: [(name: String, hex: UInt32)] = [("Yellow", 0xFFD60A), ("Blue", 0x64D2FF), ("Pink", 0xFF6FB5)]

    private let d = UserDefaults.standard
    @Published var textSize: Int { didSet { d.set(textSize, forKey: "textSize") } }
    @Published var colorIndex: Int { didSet { d.set(colorIndex, forKey: "colorIndex") } }
    @Published var readAloud: Bool { didSet { d.set(readAloud, forKey: "readAloud") } }
    @Published var showCaptions: Bool { didSet { d.set(showCaptions, forKey: "showCaptions") } }
    @Published var callType: Int { didSet { d.set(callType, forKey: "callType") } }
    /// 0 = light (the default), 1 = dark. Firefly does not follow the system setting unless asked to.
    @Published var appearance: Int { didSet { d.set(appearance, forKey: "appearance"); applyAppearance() } }

    private init() {
        func int(_ k: String, _ def: Int) -> Int { UserDefaults.standard.object(forKey: k) as? Int ?? def }
        func bool(_ k: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? def }
        textSize = min(2, max(0, int("textSize", 1)))
        colorIndex = min(2, max(0, int("colorIndex", 0)))
        readAloud = bool("readAloud", true)
        showCaptions = bool("showCaptions", true)
        callType = min(1, max(0, int("callType", 0)))
        appearance = min(1, max(0, int("appearance", 0)))
    }

    func applyAppearance() {
        NSApp?.appearance = NSAppearance(named: appearance == 1 ? .darkAqua : .aqua)
    }

    var scale: CGFloat { Self.scales[textSize] }
    var accentHex: UInt32 { Self.colors[colorIndex].hex }
    var accent: NSColor {
        let h = accentHex
        return NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
}

/// Reads each step out loud with the system voice when "Read instructions out loud" is on.
@MainActor
final class Speaker {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()
    func say(_ text: String, force: Bool = false) {
        guard force || AppSettings.shared.readAloud else { return }
        synth.stopSpeaking(at: .immediate)
        synth.speak(AVSpeechUtterance(string: text))
    }
    func stop() { synth.stopSpeaking(at: .immediate) }
}

// MARK: views

struct LimeToggle: View {
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: {
            Capsule().fill(on ? Lime.lime : Lime.hair).frame(width: 44, height: 24)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 16, height: 16).padding(4)
                }
        }.buttonStyle(.plain).animation(.easeOut(duration: 0.15), value: on)
    }
}

struct SettingsView: View {
    @ObservedObject var s = AppSettings.shared
    var embedded = false                   // inside the start card (with a Back button) instead of its own floating card
    var onClose: () -> Void = {}           // the x, or Back when embedded
    var onResize: () -> Void = {}          // the panel re-fits after a tab switch
    @State private var tab: Int

    init(initialTab: Int = 0, embedded: Bool = false, onClose: @escaping () -> Void = {}, onResize: @escaping () -> Void = {}) {
        _tab = State(initialValue: initialTab)
        self.embedded = embedded
        self.onClose = onClose
        self.onResize = onResize
    }

    private var inset: CGFloat { embedded ? 0 : 20 }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 0) {
            header.padding(.top, embedded ? 0 : 18).padding(.horizontal, embedded ? 0 : 24)
            HStack(spacing: 4) {
                tabButton("Reading", 0); tabButton("Voice and call", 1)
            }
            .padding(4).background(Capsule().fill(Lime.tint)).padding(.horizontal, inset).padding(.top, 12).padding(.bottom, 12)
            Group { tab == 0 ? AnyView(reading) : AnyView(voice) }.padding(.horizontal, inset).padding(.bottom, embedded ? 0 : 20)
        }
        .onChange(of: tab) { _, _ in DispatchQueue.main.async { onResize() } }
        if embedded {
            content
        } else {
            content
                .frame(width: 400, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 26).fill(Lime.card).shadow(color: Lime.shadow, radius: 22, y: 18))
                .padding(.horizontal, 40).padding(.top, 14).padding(.bottom, 48)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if embedded {
                Button(action: onClose) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundColor(Lime.ink)
                        .frame(width: 34, height: 34).overlay(Circle().stroke(Lime.hair, lineWidth: 1)).contentShape(Circle())
                }.buttonStyle(.plain)
            }
            Text("Settings").font(.system(size: embedded ? 24 : 26, weight: .medium)).tracking(-0.8).foregroundColor(Lime.ink)
            Spacer()
            if !embedded {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).foregroundColor(Lime.text2)
                        .frame(width: 34, height: 34).overlay(Circle().stroke(Lime.hair, lineWidth: 1)).contentShape(Circle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func tabButton(_ title: String, _ i: Int) -> some View {
        Button { tab = i } label: {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundColor(tab == i ? Lime.inkOn : Lime.text2)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(tab == i ? Lime.ink : Color.clear))
        }.buttonStyle(.plain)
    }

    private func label(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.7).foregroundColor(Lime.text2)
    }

    private var reading: some View {
        VStack(alignment: .leading, spacing: 10) {
            preview
            label("Text size").padding(.top, 4)
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in
                    Button { s.textSize = i } label: {
                        VStack(spacing: 4) {
                            Text("Aa").font(.system(size: [14, 18, 23][i], weight: .medium)).foregroundColor(Lime.ink).frame(height: 26)
                            Text(["Small", "Medium", "Large"][i]).font(.system(size: 12)).foregroundColor(Lime.text2)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 20).fill(s.textSize == i ? Lime.card : Lime.tint))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(s.textSize == i ? Lime.ink : Color.clear, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }
            label("Appearance").padding(.top, 4)
            HStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { i in
                    Button { s.appearance = i } label: {
                        HStack(spacing: 8) {
                            Image(systemName: i == 0 ? "sun.max" : "moon").font(.system(size: 13))
                            Text(i == 0 ? "Light" : "Dark").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundColor(s.appearance == i ? Lime.inkOn : Lime.text2)
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(Capsule().fill(s.appearance == i ? Lime.ink : Color.clear))
                    }.buttonStyle(.plain)
                }
            }
            .padding(4).background(Capsule().fill(Lime.tint))
            label("Highlight color").padding(.top, 4)
            HStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { i in
                    Button { s.colorIndex = i } label: {
                        Circle().fill(Color(hex: AppSettings.colors[i].hex)).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(Lime.card, lineWidth: 3).padding(-3).opacity(s.colorIndex == i ? 1 : 0))
                            .overlay(Circle().stroke(Lime.ink, lineWidth: 2).padding(-5).opacity(s.colorIndex == i ? 1 : 0))
                    }.buttonStyle(.plain).padding(5).help(AppSettings.colors[i].name)
                }
            }
        }
    }

    /// Live preview: a tiny dialog with the real highlight color and caption size.
    private var preview: some View {
        let hl = Color(hex: s.accentHex)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 18).fill(Color(light: Color(hex: 0xE9E9E4), dark: Color(hex: 0x232322)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Print").font(.system(size: 11, weight: .semibold))
                Text("Office laser").font(.system(size: 11))
                Spacer().frame(height: 10)
                HStack(spacing: 6) {
                    Spacer()
                    Text("Cancel").font(.system(size: 10)).padding(.horizontal, 9).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 5).stroke(Color.black.opacity(0.25)))
                    Text("Print").font(.system(size: 10)).padding(.horizontal, 9).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(hl, lineWidth: 2).padding(-3))
                        .shadow(color: hl.opacity(0.5), radius: 6)
                }
            }
            .foregroundColor(Color(hex: 0x1D1D1F)).padding(10).frame(width: 140)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0xE9EBEA)))
            .offset(x: 12, y: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text("Click Print").font(.system(size: 13 * s.scale, weight: .semibold))
                Text("Bottom right").font(.system(size: 11 * s.scale))
            }
            .foregroundColor(Color(hex: 0x111111)).padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(hl, lineWidth: 2))
            .offset(x: 166, y: 22)
            Text("preview").font(.system(size: 10, design: .monospaced)).foregroundColor(Lime.text2)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12).padding(.top, 8)
        }
        .frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var voice: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Read instructions out loud", "Firefly speaks each step", $s.readAloud)
            Divider().overlay(Lime.hair)
            row("Show text captions", "Show each step as text on screen", $s.showCaptions)
            Divider().overlay(Lime.hair)
            Text("Talk to your helper").font(.system(size: 14, weight: .medium)).foregroundColor(Lime.ink).padding(.top, 12)
            HStack(spacing: 10) {
                Button { s.callType = 0 } label: { CallOption(symbol: "video", title: "Video call", sub: "Screen share", selected: s.callType == 0) }.buttonStyle(.plain)
                Button { s.callType = 1 } label: { CallOption(symbol: "phone", title: "Phone", sub: "On speaker", selected: s.callType == 1) }.buttonStyle(.plain)
            }.padding(.top, 10)
        }
    }

    private func row(_ title: String, _ sub: String, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .medium)).foregroundColor(Lime.ink)
                Text(sub).font(.system(size: 12)).foregroundColor(Lime.text2)
            }
            Spacer()
            LimeToggle(on: on)
        }.padding(.vertical, 11)
    }
}
