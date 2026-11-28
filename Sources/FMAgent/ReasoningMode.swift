import ACPWire
import Foundation
import FoundationModels

/// The session modes fm-acp offers, each mapped to a reasoning level (PCC only; the
/// on-device model doesn't reason).
enum ReasoningMode: String, CaseIterable, Sendable {
    case light
    case deep

    static let `default` = ReasoningMode.light

    var reasoningLevel: ContextOptions.ReasoningLevel {
        switch self {
        case .light: .light
        case .deep: .deep
        }
    }

    var sessionMode: SessionMode {
        switch self {
        case .light: SessionMode(id: rawValue, name: "Light", description: "Quick answers with light reasoning")
        case .deep: SessionMode(id: rawValue, name: "Deep", description: "More reasoning for harder problems; can think for a minute or more per step")
        }
    }

    static func modeState(current: ReasoningMode) -> SessionModeState {
        SessionModeState(currentModeId: current.rawValue, availableModes: allCases.map(\.sessionMode))
    }
}

/// Environment switches for exercising rare paths by hand (set them in the Xcode
/// scheme, or in Zed's `env` for the agent).
enum DebugOverrides {
    private static let environment = ProcessInfo.processInfo.environment

    /// `FM_ACP_SIMULATE_QUOTA_EXHAUSTED=1` makes every prompt behave as if the PCC quota ran out.
    static let simulateQuotaExhausted = environment["FM_ACP_SIMULATE_QUOTA_EXHAUSTED"] == "1"

    /// `FM_ACP_CONTEXT_SIZE=<tokens>` pretends the model's context is this small, so
    /// compaction triggers after a few turns.
    static let contextSize = environment["FM_ACP_CONTEXT_SIZE"].flatMap(Int.init)
}
