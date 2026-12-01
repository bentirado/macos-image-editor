import AppKit
import SwiftUI

/// Installs a forwarding window-delegate proxy for close confirmation and registers exit actions.
struct UnsavedChangesExitGuard: NSViewRepresentable {
    let hasUnsavedChanges: () -> Bool
    let requestWindowClose: () -> Bool
    let requestApplicationQuit: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WindowExitProtectionView {
        let view = WindowExitProtectionView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        context.coordinator.update(
            hasUnsavedChanges: hasUnsavedChanges,
            requestWindowClose: requestWindowClose,
            requestApplicationQuit: requestApplicationQuit
        )
        return view
    }

    func updateNSView(_ nsView: WindowExitProtectionView, context: Context) {
        context.coordinator.update(
            hasUnsavedChanges: hasUnsavedChanges,
            requestWindowClose: requestWindowClose,
            requestApplicationQuit: requestApplicationQuit
        )
        nsView.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        context.coordinator.attach(to: nsView.window)
    }

    static func dismantleNSView(_ nsView: WindowExitProtectionView, coordinator: Coordinator) {
        coordinator.detach()
        nsView.onWindowChange = nil
    }

    final class Coordinator {
        private weak var guardedWindow: NSWindow?
        private var delegateProxy: ForwardingWindowDelegate?
        private var hasUnsavedChanges: () -> Bool = { false }
        private var requestWindowClose: () -> Bool = { true }
        private var requestApplicationQuit: () -> Bool = { true }

        func update(
            hasUnsavedChanges: @escaping () -> Bool,
            requestWindowClose: @escaping () -> Bool,
            requestApplicationQuit: @escaping () -> Bool
        ) {
            self.hasUnsavedChanges = hasUnsavedChanges
            self.requestWindowClose = requestWindowClose
            self.requestApplicationQuit = requestApplicationQuit
            if let guardedWindow {
                registerActions(for: guardedWindow)
            }
        }

        func attach(to window: NSWindow?) {
            guard let window else {
                detach()
                return
            }

            if guardedWindow === window,
               let delegateProxy,
               window.delegate === delegateProxy {
                registerActions(for: window)
                return
            }

            detach()
            let proxy = ForwardingWindowDelegate(originalDelegate: window.delegate) { [weak self] in
                guard let self else {
                    return true
                }
                return UnsavedChangesExitRegistry.shared.shouldClose(window: window) {
                    self.requestWindowClose()
                }
            }
            delegateProxy = proxy
            guardedWindow = window
            window.delegate = proxy
            registerActions(for: window)
        }

        func detach() {
            guard let window = guardedWindow else {
                return
            }

            UnsavedChangesExitRegistry.shared.unregister(window: window)
            if let delegateProxy, window.delegate === delegateProxy {
                window.delegate = delegateProxy.originalDelegate
            }
            guardedWindow = nil
            delegateProxy = nil
        }

        private func registerActions(for window: NSWindow) {
            UnsavedChangesExitRegistry.shared.register(
                window: window,
                hasUnsavedChanges: hasUnsavedChanges,
                requestWindowClose: requestWindowClose,
                requestApplicationQuit: requestApplicationQuit
            )
        }
    }
}

final class WindowExitProtectionView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}

/// Preserves the window's existing delegate behavior while adding close confirmation.
private final class ForwardingWindowDelegate: NSObject, NSWindowDelegate {
    let originalDelegate: NSWindowDelegate?
    private let shouldClose: () -> Bool

    init(originalDelegate: NSWindowDelegate?, shouldClose: @escaping () -> Bool) {
        self.originalDelegate = originalDelegate
        self.shouldClose = shouldClose
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldClose() else {
            return false
        }
        return originalDelegate?.windowShouldClose?(sender) ?? true
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || originalDelegate?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if let originalDelegate, originalDelegate.responds(to: selector) {
            return originalDelegate
        }
        return super.forwardingTarget(for: selector)
    }
}

@MainActor
private final class UnsavedChangesExitRegistry {
    static let shared = UnsavedChangesExitRegistry()

    private final class Entry {
        weak var window: NSWindow?
        let hasUnsavedChanges: () -> Bool
        let requestWindowClose: () -> Bool
        let requestApplicationQuit: () -> Bool

        init(
            window: NSWindow,
            hasUnsavedChanges: @escaping () -> Bool,
            requestWindowClose: @escaping () -> Bool,
            requestApplicationQuit: @escaping () -> Bool
        ) {
            self.window = window
            self.hasUnsavedChanges = hasUnsavedChanges
            self.requestWindowClose = requestWindowClose
            self.requestApplicationQuit = requestApplicationQuit
        }
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var terminationApproved = false

    func register(
        window: NSWindow,
        hasUnsavedChanges: @escaping () -> Bool,
        requestWindowClose: @escaping () -> Bool,
        requestApplicationQuit: @escaping () -> Bool
    ) {
        entries[ObjectIdentifier(window)] = Entry(
            window: window,
            hasUnsavedChanges: hasUnsavedChanges,
            requestWindowClose: requestWindowClose,
            requestApplicationQuit: requestApplicationQuit
        )
    }

    func unregister(window: NSWindow) {
        entries.removeValue(forKey: ObjectIdentifier(window))
    }

    func shouldClose(window: NSWindow, requestWindowClose: () -> Bool) -> Bool {
        if terminationApproved {
            return true
        }
        guard entries[ObjectIdentifier(window)] != nil else {
            return true
        }
        return requestWindowClose()
    }

    func prepareForApplicationTermination() -> Bool {
        terminationApproved = false
        let currentEntries = entries.values.compactMap { entry -> Entry? in
            guard entry.window != nil else {
                return nil
            }
            return entry
        }

        for entry in currentEntries where entry.hasUnsavedChanges() {
            guard entry.requestApplicationQuit() else {
                return false
            }
        }

        terminationApproved = true
        return true
    }
}

/// Supplies the SwiftUI app delegate callback for user initiated termination.
@MainActor
final class UnsavedChangesApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        UnsavedChangesExitRegistry.shared.prepareForApplicationTermination()
            ? .terminateNow
            : .terminateCancel
    }
}
