import AppKit
import Combine
import Foundation
import ScrollModeCore

@MainActor
public final class AppState: ObservableObject {
    @Published public var isEnabled: Bool
    @Published public var showInMenuBar: Bool
    @Published public var devices: [DeviceProfile]
    @Published public var activeDeviceID: String?
    @Published public var isTapActive: Bool = false

    public let permissionManager = PermissionManager()
    public let loginManager = LaunchAtLoginManager()

    private let store = PreferencesStore()
    private let resolver = DeviceResolver()
    private let engine: ScrollTapEngine
    private var activeClearTask: Task<Void, Never>?
    private var saveWorkItem: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    public var onShowInMenuBarChanged: ((Bool) -> Void)?
    public var onOpenSettings: (() -> Void)?

    public init() {
        let loaded = store.load()
        self.isEnabled = loaded.isEnabled
        self.showInMenuBar = loaded.showInMenuBar
        self.devices = loaded.devices
        self.engine = ScrollTapEngine(resolver: resolver)

        permissionManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        loginManager.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        wireEngineCallbacks()
        observeSystemWake()
    }

    public func start() {
        refreshConnectedDevices()
        syncEngineConfig()

        if permissionManager.refresh() {
            _ = engine.start()
            isTapActive = engine.isTapActive
        } else {
            permissionManager.startPollingUntilGranted { [weak self] in
                guard let self else { return }
                _ = self.engine.start()
                self.isTapActive = self.engine.isTapActive
            }
        }
    }

    public func shutdown() {
        saveNow()
        engine.stop()
        permissionManager.stopPolling()
        if let wakeObserver {
            NotificationCenter.default.removeObserver(wakeObserver)
        }
    }

    public func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        if enabled && permissionManager.refresh() && !engine.isTapActive {
            _ = engine.start()
        }
        syncEngineConfig()
        isTapActive = enabled && engine.isTapActive
        scheduleSave()
    }

    public func setShowInMenuBar(_ show: Bool) {
        guard showInMenuBar != show else { return }
        showInMenuBar = show
        onShowInMenuBarChanged?(show)
        scheduleSave()
    }

    public func updateMode(for deviceID: String, mode: ScrollDirectionMode) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].mode = mode
        syncEngineConfig()
        scheduleSave()
    }

    public func updateStepSizeEnabled(for deviceID: String, enabled: Bool) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].stepSizeEnabled = enabled
        syncEngineConfig()
        scheduleSave()
    }

    public func updateStepSize(for deviceID: String, stepSize: Int) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].stepSize = min(max(stepSize, 1), 20)
        syncEngineConfig()
        scheduleSave()
    }

    public func updateAxes(for deviceID: String, vertical: Bool, horizontal: Bool) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].reverseVertical = vertical
        devices[idx].reverseHorizontal = horizontal
        syncEngineConfig()
        scheduleSave()
    }

    public func renameDevice(_ deviceID: String, customName: String?) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        devices[idx].customName = (trimmed?.isEmpty ?? true) ? nil : trimmed
        scheduleSave()
    }

    public func removeDevice(_ deviceID: String) {
        devices.removeAll { $0.id == deviceID }
        syncEngineConfig()
        scheduleSave()
    }

    public func refreshConnectedDevices() {
        let resolver = self.resolver
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let discovered = resolver.discoverConnectedDevices()
            Task { @MainActor [weak self] in
                guard let self else { return }
                var changed = false
                for meta in discovered {
                    if !self.devices.contains(where: { $0.id == meta.key }) {
                        let profile = DeviceProfile(
                            id: meta.key,
                            name: meta.name,
                            kind: meta.kind,
                            isContinuous: meta.isContinuous,
                            mode: .unchanged,
                            stepSizeEnabled: false,
                            stepSize: 3,
                            lastUsed: Date(),
                            vendorID: meta.vendorID,
                            productID: meta.productID,
                            transport: meta.transport
                        )
                        self.devices.append(profile)
                        changed = true
                    }
                }
                if changed {
                    self.sortDevices()
                    self.syncEngineConfig()
                    self.scheduleSave()
                }
            }
        }
    }

    public func retryTapIfPermitted() {
        if permissionManager.refresh() {
            _ = engine.start()
            syncEngineConfig()
            isTapActive = isEnabled && engine.isTapActive
        }
    }

    private func wireEngineCallbacks() {
        engine.onDeviceDiscovered = { [weak self] metadata in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let idx = self.devices.firstIndex(where: { $0.id == metadata.key }) {
                    self.devices[idx].lastUsed = Date()
                    if self.devices[idx].name != metadata.name {
                        self.devices[idx].name = metadata.name
                    }
                } else {
                    let profile = DeviceProfile(
                        id: metadata.key,
                        name: metadata.name,
                        kind: metadata.kind,
                        isContinuous: metadata.isContinuous,
                        mode: .unchanged,
                        stepSizeEnabled: false,
                        stepSize: 3,
                        lastUsed: Date(),
                        vendorID: metadata.vendorID,
                        productID: metadata.productID,
                        transport: metadata.transport
                    )
                    self.devices.append(profile)
                    self.sortDevices()
                    self.syncEngineConfig()
                }
                self.scheduleSave()
            }
        }

        engine.onDeviceActivity = { [weak self] deviceKey in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let idx = self.devices.firstIndex(where: { $0.id == deviceKey }) {
                    self.devices[idx].lastUsed = Date()
                }
                self.markDeviceActive(deviceKey)
            }
        }

        engine.onTapStatusChanged = { [weak self] active in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isTapActive = active && self.isEnabled
            }
        }
    }

    private func markDeviceActive(_ deviceID: String) {
        activeDeviceID = deviceID
        activeClearTask?.cancel()
        activeClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            if self?.activeDeviceID == deviceID {
                self?.activeDeviceID = nil
            }
        }
    }

    private func sortDevices() {
        devices.sort { lhs, rhs in
            if lhs.kind != rhs.kind {
                if lhs.kind == .trackpad { return true }
                if rhs.kind == .trackpad { return false }
            }
            return lhs.lastUsed > rhs.lastUsed
        }
    }

    private func syncEngineConfig() {
        engine.updateConfiguration(isEnabled: isEnabled, profiles: devices)
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.saveNow()
            }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func saveNow() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        store.save(AppPreferences(
            isEnabled: isEnabled,
            showInMenuBar: showInMenuBar,
            devices: devices
        ))
    }

    private func observeSystemWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshConnectedDevices()
                if self.isEnabled && self.permissionManager.refresh() {
                    _ = self.engine.start()
                    self.syncEngineConfig()
                }
            }
        }
    }
}
