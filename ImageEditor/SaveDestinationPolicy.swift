import Foundation

/// Chooses where Save writes and when a successful output destination is remembered.
enum SaveDestinationPolicy {
    enum Action: Equatable {
        case presentSaveAs
        case writeTo(URL)
    }

    /// Routes Save to Save As until a destination has been written successfully.
    static func action(isSaveAs: Bool, rememberedDestination: URL?) -> Action {
        guard !isSaveAs, let rememberedDestination else {
            return .presentSaveAs
        }
        return .writeTo(rememberedDestination)
    }

    /// Preserves the prior destination on cancellation or failure.
    static func destinationAfterWrite(
        to destination: URL,
        outcome: OpenImageReplacementPolicy.SaveOutcome,
        previousDestination: URL?
    ) -> URL? {
        outcome == .succeeded ? destination : previousDestination
    }

    /// A newly opened document starts with no prior Save destination.
    static func destinationAfterOpeningNewImage() -> URL? {
        nil
    }
}
