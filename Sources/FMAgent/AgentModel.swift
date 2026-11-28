import ACPWire
import Foundation
import FoundationModels

/// The models a session can run on, named as the `fm` CLI names them.
enum AgentModel: String, CaseIterable, Sendable, Codable {
    /// Apple Foundation Model on Private Cloud Compute: ~32K context, reasoning, a usage quota.
    case pcc
    /// The on-device Apple Foundation Model: 8K context, no reasoning, no quota.
    case system

    var name: String {
        switch self {
        case .pcc: "PCC"
        case .system: "System"
        }
    }

    var description: String {
        switch self {
        case .pcc: "Apple Foundation Model on Private Cloud Compute"
        case .system: "On-device Apple Foundation Model"
        }
    }

    /// How much one tool result may hold: a fixed share of the model's context.
    var outputCap: OutputCap {
        switch self {
        case .pcc: .standard
        case .system: .small
        }
    }
}

/// Both models, created once per process.
struct Models: Sendable {
    let pcc = PrivateCloudComputeLanguageModel()
    let system = SystemLanguageModel.default

    func languageModel(_ model: AgentModel) -> any LanguageModel {
        switch model {
        case .pcc: pcc
        case .system: system
        }
    }

    func supportsReasoning(_ model: AgentModel) -> Bool {
        languageModel(model).capabilities.contains(.reasoning)
    }

    /// The reasoning level to request: `nil` for models that can't reason (asking
    /// anyway fails the request).
    func reasoningLevel(_ mode: ReasoningMode, for model: AgentModel) -> ContextOptions.ReasoningLevel? {
        supportsReasoning(model) ? mode.reasoningLevel : nil
    }

    /// `nil` when the model is ready; otherwise a sentence for the user.
    func unavailabilityMessage(_ model: AgentModel) -> String? {
        switch model {
        case .pcc: pcc.unavailabilityMessage
        case .system: system.unavailabilityMessage
        }
    }

    var available: [AgentModel] {
        AgentModel.allCases.filter { unavailabilityMessage($0) == nil }
    }

    /// PCC when it's ready, else the on-device model; `nil` if neither is.
    var preferred: AgentModel? {
        available.first
    }

    func contextSize(_ model: AgentModel) async -> Int {
        switch model {
        case .pcc: (try? await pcc.contextSize) ?? 32_768
        case .system: system.contextSize
        }
    }
}

extension SystemLanguageModel {
    /// `nil` when the on-device model is ready; otherwise a sentence for the user.
    var unavailabilityMessage: String? {
        switch availability {
        case .available:
            nil
        case .unavailable(.deviceNotEligible):
            "This Mac doesn't support Apple Intelligence, which the on-device model needs."
        case .unavailable(.appleIntelligenceNotEnabled):
            "Apple Intelligence is off. Turn it on in System Settings › Apple Intelligence & Siri to use the on-device model."
        case .unavailable(.modelNotReady):
            "The on-device model is still downloading or getting ready. Try again in a few minutes."
        case .unavailable:
            "The on-device model isn't available right now."
        }
    }
}
