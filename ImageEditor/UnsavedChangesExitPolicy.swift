/// Decides whether a dirty image may close or the app may quit.
enum UnsavedChangesExitPolicy {
    /// Allows a clean window to close, or a dirty window after discard or successful save.
    static func shouldCloseWindow(
        hasUnsavedChanges: Bool,
        choice: OpenImageReplacementPolicy.Choice?,
        saveOutcome: OpenImageReplacementPolicy.SaveOutcome? = nil
    ) -> Bool {
        OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: hasUnsavedChanges,
            choice: choice,
            saveOutcome: saveOutcome
        )
    }

    /// Allows termination only after every dirty window has been discarded or saved successfully.
    static func shouldQuitApplication(
        hasUnsavedChanges: Bool,
        choice: OpenImageReplacementPolicy.Choice?,
        saveOutcome: OpenImageReplacementPolicy.SaveOutcome? = nil
    ) -> Bool {
        OpenImageReplacementPolicy.shouldReplace(
            hasUnsavedChanges: hasUnsavedChanges,
            choice: choice,
            saveOutcome: saveOutcome
        )
    }
}
