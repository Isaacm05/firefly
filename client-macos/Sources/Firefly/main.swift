import AppKit

if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run()) }
if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { RenderPreview.run(into: CommandLine.arguments[i + 1]) }
    exit(0)
}

if CommandLine.arguments.contains("--probe") {
    var code: Int32 = 1
    let done = DispatchSemaphore(value: 0)
    Task { code = await Probe.run(); done.signal() }
    done.wait()
    exit(code)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)      // menu bar only, no Dock icon
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
