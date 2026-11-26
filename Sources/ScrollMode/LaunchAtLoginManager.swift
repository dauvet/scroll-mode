import AppKit
import Foundation
import ServiceManagement

/// Manages "Start at login" via SMAppService.mainApp (macOS 13+).
@MainActor
public final class LaunchAtLoginManager: ObservableObject {
    public enum StatusState: Equatable {
        case enabled
        case disabled
        case requiresApproval
        case unavailable(String)
    }

    @Published public private(set) var status: StatusState = .disabled

    public var isEnabled: Bool {
        status == .enabled || status == .requiresApproval
    }

    public init() {
        refresh()
    }

    public func refresh() {
        let serviceStatus = SMAppService.mainApp.status
        switch serviceStatus {
        case .enabled:
            status = .enabled
        case .requiresApproval:
            status = .requiresApproval
        case .notRegistered:
            status = .disabled
        case .notFound:
            status = .unavailable("Run from Scroll Mode.app bundle to enable Launch at Login.")
        @unknown default:
            status = .disabled
        }
    }

    public func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Note: When executed as raw CLI binary outside a signed .app bundle, SMAppService may return notFound/error.
            status = .unavailable(error.localizedDescription)
            return
        }
        refresh()
    }

    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
