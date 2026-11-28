import ACPWire
import Foundation
import FoundationModels

/// How a model error ends the turn: an optional explanation streamed to the user,
/// and a stop reason (or `nil` to fail the request with an error).
struct ModelFailure {
    var userMessage: String?
    var stopReason: StopReason?

    init(_ error: any Error) {
        switch error {
        case let error as PrivateCloudComputeLanguageModel.Error:
            switch error {
            case .quotaLimitReached(let info):
                var message = "You've reached your Private Cloud Compute usage limit."
                if let resetDate = info.resetDate {
                    message += " It resets \(resetDate.formatted(.relative(presentation: .named)))."
                }
                self.init(userMessage: message, stopReason: .endTurn)
            case .networkFailure:
                self.init(userMessage: "Couldn't reach Private Cloud Compute. Check your network connection and try again.", stopReason: nil)
            case .serviceUnavailable:
                self.init(userMessage: "Private Cloud Compute is temporarily unavailable. Try again in a moment.", stopReason: nil)
            @unknown default:
                self.init(userMessage: "Private Cloud Compute failed: \(error.localizedDescription)", stopReason: nil)
            }
        case let error as LanguageModelError:
            switch error {
            case .refusal, .guardrailViolation:
                self.init(userMessage: nil, stopReason: .refusal)
            case .contextSizeExceeded:
                self.init(userMessage: "This conversation is too long for the model's context. Start a new thread to continue.", stopReason: .maxTokens)
            case .rateLimited:
                self.init(userMessage: "The model is rate-limited right now. Try again shortly.", stopReason: nil)
            default:
                self.init(userMessage: "The model request failed: \(error.localizedDescription)", stopReason: nil)
            }
        default:
            self.init(userMessage: "The model request failed: \(error.localizedDescription)", stopReason: nil)
        }
    }

    private init(userMessage: String?, stopReason: StopReason?) {
        self.userMessage = userMessage
        self.stopReason = stopReason
    }
}
