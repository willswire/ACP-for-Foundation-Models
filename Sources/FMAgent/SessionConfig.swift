import ACPWire
import Foundation

/// The session config options fm-acp offers: the model picker, and the reasoning
/// picker for models that can reason. The reasoning option mirrors the legacy
/// `modes` (same IDs), for clients that only know those.
enum SessionConfig {
    static let modelID = "model"
    static let modeID = "mode"

    static func options(model: AgentModel, mode: ReasoningMode, models: Models) -> [SessionConfigOption] {
        // Offer what's ready now, plus the current model even if it isn't, so the
        // picker never shows a value that's not in its list.
        let choices = AgentModel.allCases.filter { $0 == model || models.unavailabilityMessage($0) == nil }
        var options = [
            SessionConfigOption(
                id: modelID,
                name: "Model",
                category: "model",
                currentValue: model.rawValue,
                options: choices.map { SessionConfigSelectOption(value: $0.rawValue, name: $0.name, description: $0.description) }
            )
        ]
        if models.supportsReasoning(model) {
            options.append(
                SessionConfigOption(
                    id: modeID,
                    name: "Reasoning",
                    category: "mode",
                    currentValue: mode.rawValue,
                    options: ReasoningMode.allCases.map {
                        SessionConfigSelectOption(value: $0.rawValue, name: $0.sessionMode.name, description: $0.sessionMode.description)
                    }
                ))
        }
        return options
    }
}
