import AppKit

/// One guided task: the helper's instruction becomes steps; each step is located on a fresh screenshot,
/// highlighted, and the next one starts after the learner acts. Screenshots live in memory only.
@MainActor
final class SessionController: ObservableObject {
    enum State: Equatable { case off, ready, working, guiding }

    @Published private(set) var state: State = .off
    @Published private(set) var status = "Firefly is off"
    var onLiveChange: ((Bool) -> Void)?
    /// Where the highlight is on screen (AppKit screen coordinates), or nil when there is none. The control bar
    /// uses it to get out of the way.
    var onHighlight: ((CGRect?) -> Void)?

    private let client = GroundingClient()
    private let overlay = OverlayController()
    private let input = InputObserver()
    private var steps: [Step] = []
    private var index = 0
    private var screen: NSScreen?
    private var task: Task<Void, Never>?

    var isMock: Bool { client.isMock }
    @Published private(set) var live = false          // true when a grounding API is answering

    /// Checks whether the grounding API is up, so the start card and the next request use the right mode.
    func refreshBackend() {
        Task {
            await client.detect()
            live = !client.isMock
        }
    }

    /// "Read aloud" on the bar: say the current step again, whatever the setting is.
    func readCurrentAloud() {
        guard state == .guiding, index < steps.count else { return }
        Speaker.shared.say(steps[index].instruction, force: true)
    }
    var isLive: Bool { state != .off }

    func start() {
        guard state == .off else { return }
        refreshBackend()
        state = .ready
        status = "Firefly is listening"
        onLiveChange?(true)
    }

    func stop() {
        Speaker.shared.stop()
        onHighlight?(nil)
        task?.cancel()
        input.stop()
        overlay.hide()
        state = .off
        status = "Firefly is off"
        onLiveChange?(false)
    }

    func submit(_ instruction: String) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isLive, !text.isEmpty, state != .working else { return }
        task?.cancel()
        input.stop()
        task = Task { await self.plan(text) }
    }

    // MARK: flow

    private func plan(_ instruction: String) async {
        state = .working
        status = "Finding it…"
        let screen = Capture.screenUnderCursor()
        self.screen = screen
        overlay.showFinding(on: screen)
        do {
            let image = try await Capture.jpegBase64(of: screen)
            let plan = try await client.plan(instruction: instruction, imageBase64: image, testInput: true)
            guard !plan.steps.isEmpty else { return fail(Message.noSteps) }
            steps = plan.steps
            index = 0
            guard let target = plan.target else { return fail(Message.notFound(steps[0].label)) }
            present(target)
        } catch is CancellationError {
        } catch {
            fail(permissionDenied(error) ? Message.needsPermission : Message.wentWrong)
        }
    }

    /// ScreenCaptureKit reports a missing Screen Recording grant as SCStreamError.userDeclined (-3801).
    private func permissionDenied(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && e.code == -3801 {
            Capture.requestPermission()      // asks once, only now that a capture really failed
            return true
        }
        return false
    }

    private func present(_ target: Target) {
        guard let screen else { return }
        overlay.show(target, on: screen)
        Speaker.shared.say(target.instruction)
        let f = screen.frame, r = target.rect(in: f.size)
        onHighlight?(CGRect(x: f.minX + r.minX, y: f.maxY - r.maxY, width: r.width, height: r.height))
        state = .guiding
        status = target.instruction
        input.start { [weak self] in
            Task { @MainActor in self?.learnerActed() }
        }
    }

    private func learnerActed() {
        guard state == .guiding else { return }
        input.stop()
        overlay.confirm()
        status = "Confirmed"
        task = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            await self.advance()
        }
    }

    private func advance() async {
        index += 1
        guard index < steps.count, let screen else {
            onHighlight?(nil)
            overlay.hide()
            state = .ready
            status = Message.allDone
            return
        }
        state = .working
        status = "Finding it…"
        overlay.showFinding(on: screen)
        try? await Task.sleep(nanoseconds: 800_000_000)   // let the learner's click settle (contract: ~0.8 s)
        do {
            let image = try await Capture.jpegBase64(of: screen)
            let result = try await client.locate(step: steps[index], imageBase64: image)
            guard let target = result.target else { return fail(Message.notFound(steps[index].label)) }
            present(target)
        } catch is CancellationError {
        } catch {
            fail(permissionDenied(error) ? Message.needsPermission : Message.wentWrong)
        }
    }

    private func fail(_ message: String) {
        onHighlight?(nil)
        overlay.hide()
        input.stop()
        state = .ready
        status = message
    }
}
