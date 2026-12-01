/// Encodes whether an Open Image request may replace the current document.
enum OpenImageReplacementPolicy {
    enum Choice: Equatable {
        case save
        case discard
        case cancel
    }

    enum SaveOutcome: Equatable {
        case succeeded
        case cancelled
        case failed
    }

    /// Allows replacement for clean documents, explicit discard, or successful save.
    static func shouldReplace(
        hasUnsavedChanges: Bool,
        choice: Choice?,
        saveOutcome: SaveOutcome? = nil
    ) -> Bool {
        guard hasUnsavedChanges else {
            return true
        }

        switch choice {
        case .discard:
            return true
        case .save:
            return saveOutcome == .succeeded
        case .cancel, .none:
            return false
        }
    }
}
