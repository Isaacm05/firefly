import Foundation

enum GroundingError: Error {
    case badStatus(Int)
    case network
    case unreadable
}

/// Talks to the grounding API (POST /plan, POST /locate). It uses FIREFLY_API_URL if set, otherwise the local
/// server (http://127.0.0.1:8000) when one is answering, otherwise canned responses, so the app also runs
/// without a server or an API key. FIREFLY_MOCK=1 forces the canned responses.
final class GroundingClient {
    static let defaultLocal = URL(string: "http://127.0.0.1:8000")!
    private(set) var baseURL: URL?
    private let forcedMock: Bool
    private let configuredURL: URL?
    private let session: URLSession

    init(env: [String: String] = ProcessInfo.processInfo.environment) {
        forcedMock = env["FIREFLY_MOCK"] == "1"
        configuredURL = env["FIREFLY_API_URL"].flatMap { URL(string: $0) }
        baseURL = forcedMock ? nil : configuredURL
        let cfg = URLSessionConfiguration.ephemeral   // nothing cached to disk
        cfg.timeoutIntervalForRequest = 25
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    var isMock: Bool { baseURL == nil }

    /// Picks live or mock: the configured URL, else the local server if it answers (any HTTP reply counts).
    func detect() async {
        guard !forcedMock else { baseURL = nil; return }
        let candidate = configuredURL ?? Self.defaultLocal
        var req = URLRequest(url: candidate)
        req.timeoutInterval = 1.0
        baseURL = ((try? await session.data(for: req))?.1 as? HTTPURLResponse) != nil ? candidate : nil
    }

    func plan(instruction: String, imageBase64: String, testInput: Bool = false) async throws -> PlanResponse {
        guard let baseURL else { try await Task.sleep(nanoseconds: 700_000_000); return try Mock.plan() }
        return try await post(baseURL, "plan", ["instruction": instruction, "image": imageBase64], testInput: testInput)
    }

    func locate(step: Step, imageBase64: String) async throws -> LocateResponse {
        guard let baseURL else {
            try await Task.sleep(nanoseconds: 500_000_000)
            return try Mock.locate()
        }
        let body: [String: Any] = ["step": ["label": step.label, "instruction": step.instruction], "image": imageBase64]
        return try await post(baseURL, "locate", body)
    }

    private func post<T: Decodable>(_ base: URL, _ path: String, _ body: [String: Any], testInput: Bool = false) async throws -> T {
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if testInput { req.setValue("1", forHTTPHeaderField: "X-Firefly-Test-Input") }  // bar test field beats the backend terminal
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch { throw GroundingError.network }
        guard let http = resp as? HTTPURLResponse else { throw GroundingError.network }
        guard http.statusCode == 200 else { throw GroundingError.badStatus(http.statusCode) }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw GroundingError.unreadable }
    }
}

/// Canned bodies copied from mock-frameworks/plan.json and locate.json.
enum Mock {
    static let planJSON = """
    {"steps":[{"label":"Print","instruction":"Click Print"},{"label":"OK","instruction":"Click OK"}],
     "target":{"x":0.705,"y":0.812,"w":0.085,"h":0.05,"label":"Print","instruction":"Click Print",
     "caption":"The blue button at the bottom right of this window.","needs_caption":false,"confidence":0.93}}
    """
    static let locateJSON = """
    {"target":{"x":0.612,"y":0.64,"w":0.06,"h":0.045,"label":"OK","instruction":"Click OK",
     "caption":"The OK button under the printer list.","needs_caption":true,"confidence":0.88}}
    """
    static func plan() throws -> PlanResponse { try JSONDecoder().decode(PlanResponse.self, from: Data(planJSON.utf8)) }
    static func locate() throws -> LocateResponse { try JSONDecoder().decode(LocateResponse.self, from: Data(locateJSON.utf8)) }
}
