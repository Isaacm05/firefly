import Foundation

// Types from doc/api-contract.md. Coordinates are normalized 0-1, top-left origin,
// relative to the screenshot that was sent.

struct Step: Codable, Equatable {
    let label: String
    let instruction: String
}

struct Target: Codable, Equatable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double
    let label: String
    let instruction: String
    let caption: String
    let needsCaption: Bool
    let confidence: Double

    enum CodingKeys: String, CodingKey {
        case x, y, w, h, label, instruction, caption, confidence
        case needsCaption = "needs_caption"
    }

    /// The box in a view whose origin is the top-left and whose size is the screen's size in points.
    func rect(in size: CGSize) -> CGRect {
        CGRect(x: x * size.width, y: y * size.height, width: w * size.width, height: h * size.height)
    }
}

struct PlanResponse: Codable, Equatable {
    let steps: [Step]
    let target: Target?
}

struct LocateResponse: Codable, Equatable {
    let target: Target?
}

/// What the learner reads when something goes wrong (contract: "What the client shows").
enum Message {
    static let noSteps = "I could not work out the steps. Ask your helper to say it another way."
    static func notFound(_ label: String) -> String { "I couldn't find \"\(label)\". Ask your helper to say it another way." }
    static let wentWrong = "Something went wrong. Ask your helper to try again."
    static let allDone = "All done!"
    static let needsPermission = "Allow Screen Recording for Firefly in System Settings, then open Firefly again."
}
