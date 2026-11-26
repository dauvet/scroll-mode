import AppKit
import ApplicationServices
import Foundation

/// Checks and requests macOS Accessibility permission required for CGEventTap.
@MainActor
public final class PermissionManager: ObservableObject {
    @Published public private(set) var isAccessibilityGranted: Bool
    private var pollTask: Task<Void, Never>?
    private var onGrantedHandler: (@MainActor () -> Void)?

    public init() {
        self.isAccessibilityGranted = AXIsProcessTrusted()
    }

    public func refresh() -> Bool {
        let trusted = AXIsProcessTrusted()
        if trusted != isAccessibilityGranted {
            isAccessibilityGranted = trusted
        }
        return trusted
    }

    /// Prompts macOS Accessibility sheet and opens System Settings Privacy pane.
    public func requestAccessibilityPrompt() {
        let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
        startPollingUntilGranted()
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func startPollingUntilGranted(onGranted: (@MainActor () -> Void)? = nil) {
        if let onGranted {
            onGrantedHandler = onGranted
        }
        pollTask?.cancel()
        guard !refresh() else {
            onGrantedHandler?()
            return
        }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.refresh() {
                    self.pollTask = nil
                    self.onGrantedHandler?()
                    return
                }
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
