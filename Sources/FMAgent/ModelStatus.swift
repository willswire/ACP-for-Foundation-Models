import Foundation
import FoundationModels

/// What the app's window shows about the two models, already worded for the user.
public struct ModelStatus: Sendable, Equatable {
    /// `nil` when Private Cloud Compute is ready; otherwise what's wrong and what to do about it.
    public let pccProblem: String?
    /// `nil` when the on-device model is ready; otherwise what's wrong.
    public let onDeviceProblem: String?
    /// One line about the PCC usage quota.
    public let quota: String
    /// Whether the quota line is a warning (close to or at the limit).
    public let quotaIsWarning: Bool

    public static func current() -> ModelStatus {
        let model = PrivateCloudComputeLanguageModel()
        let usage = model.quotaUsage
        let quota: String
        let isWarning: Bool
        if DebugOverrides.simulateQuotaExhausted || usage.isLimitReached {
            quota =
                "Usage limit reached. "
                + (usage.resetDate.map { "It resets \($0.formatted(.relative(presentation: .named)))." } ?? "Try again later.")
            isWarning = true
        } else if case .belowLimit(let below) = usage.status, below.isApproachingLimit {
            quota = "Close to the usage limit."
            isWarning = true
        } else {
            quota = "Within the usage limit."
            isWarning = false
        }
        return ModelStatus(
            pccProblem: model.unavailabilityMessage,
            onDeviceProblem: SystemLanguageModel.default.unavailabilityMessage,
            quota: quota,
            quotaIsWarning: isWarning
        )
    }
}

extension PrivateCloudComputeLanguageModel {
    /// `nil` when PCC is ready; otherwise a sentence for the user.
    var unavailabilityMessage: String? {
        switch availability {
        case .available:
            nil
        case .unavailable(.deviceNotEligible):
            "This Mac doesn't support Apple Intelligence, which Foundation Models ACP needs for Private Cloud Compute."
        case .unavailable(.systemNotReady):
            "Apple Intelligence isn't ready. Turn it on in System Settings › Apple Intelligence & Siri, make sure you're signed in to iCloud, then try again."
        case .unavailable:
            "Private Cloud Compute isn't available right now. Check that Apple Intelligence is on and you're signed in to iCloud."
        }
    }
}
