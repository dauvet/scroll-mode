import Foundation

/// Lightweight JSON/UserDefaults persistence for Scroll Mode settings and device profiles.
public struct AppPreferences: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var showInMenuBar: Bool
    public var devices: [DeviceProfile]

    public init(
        isEnabled: Bool = true,
        showInMenuBar: Bool = true,
        devices: [DeviceProfile] = []
    ) {
        self.isEnabled = isEnabled
        self.showInMenuBar = showInMenuBar
        self.devices = devices
    }
}

public final class PreferencesStore: @unchecked Sendable {
    private static let storageKey = "com.scrollmode.preferences.v1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppPreferences {
        guard let data = defaults.data(forKey: Self.storageKey) else {
            return AppPreferences()
        }
        do {
            return try JSONDecoder().decode(AppPreferences.self, from: data)
        } catch {
            return AppPreferences()
        }
    }

    public func save(_ preferences: AppPreferences) {
        do {
            let data = try JSONEncoder().encode(preferences)
            defaults.set(data, forKey: Self.storageKey)
        } catch {
            // Silently ignore encoding issues to avoid interrupting scroll engine
        }
    }
}
