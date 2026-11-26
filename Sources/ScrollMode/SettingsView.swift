import ScrollModeCore
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case scrolling = "Scrolling"
    case app = "App"

    public var id: String { rawValue }
}

public struct SettingsRootView: View {
    @ObservedObject var appState: AppState
    @State private var selectedTab: SettingsTab = .scrolling

    public var body: some View {
        VStack(spacing: 0) {
            // Top Header Bar with native-style Tab Switcher (Scrolling / App)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scroll Mode")
                        .font(.title3.weight(.semibold))
                    Text("Per-device scroll direction & step control")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    TabPillButton(
                        title: "Scrolling",
                        systemImage: "computermouse",
                        isSelected: selectedTab == .scrolling
                    ) {
                        selectedTab = .scrolling
                    }

                    TabPillButton(
                        title: "App",
                        systemImage: "slider.horizontal.3",
                        isSelected: selectedTab == .app
                    ) {
                        selectedTab = .app
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.bar)

            Divider()

            Group {
                switch selectedTab {
                case .scrolling:
                    ScrollingSettingsView(appState: appState)
                case .app:
                    AppSettingsView(appState: appState)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 680, height: 420)
    }
}

private struct TabPillButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.caption2.weight(isSelected ? .semibold : .regular))
            }
            .frame(width: 74, height: 48)
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

private struct ScrollingSettingsView: View {
    @ObservedObject var appState: AppState
    @State private var selectedDeviceID: String?
    @State private var gearPopoverDeviceID: String?

    var body: some View {
        VStack(spacing: 14) {
            // Enable toggle bar
            HStack {
                Spacer()
                Toggle(isOn: Binding(
                    get: { appState.isEnabled },
                    set: { appState.setEnabled($0) }
                )) {
                    Text("Enable Scroll Mode")
                        .font(.body.weight(.medium))
                }
                .toggleStyle(.checkbox)
                Spacer()
            }
            .padding(.top, 14)

            // Accessibility warning banner if missing permission
            if !appState.permissionManager.isAccessibilityGranted {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility permission is required to intercept scroll events.")
                            .font(.subheadline.weight(.medium))
                        Text("Enable \"Scroll Mode\" in Privacy & Security → Accessibility.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Grant Access") {
                        appState.permissionManager.requestAccessibilityPrompt()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.3), lineWidth: 1)
                )
                .padding(.horizontal, 16)
            }

            // Device Table Card
            VStack(spacing: 0) {
                // Header Row
                HStack(spacing: 10) {
                    Spacer().frame(width: 24)
                    Text("Source")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Scrolling")
                        .frame(width: 122, alignment: .leading)
                    Text("Step size")
                        .frame(width: 112, alignment: .leading)
                    Text("Last used")
                        .frame(width: 90, alignment: .leading)
                    Spacer().frame(width: 28)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()

                if appState.devices.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "computermouse")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                        Text("No scroll devices recorded yet")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("Scroll with your Trackpad or Mouse, or click Scan.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(appState.devices) { device in
                                DeviceTableRow(
                                    appState: appState,
                                    device: device,
                                    isSelected: selectedDeviceID == device.id,
                                    isActive: appState.activeDeviceID == device.id,
                                    gearDeviceID: $gearPopoverDeviceID,
                                    onSelect: { selectedDeviceID = device.id }
                                )
                                Divider()
                            }
                        }
                    }
                    .disabled(!appState.isEnabled)
                    .opacity(appState.isEnabled ? 1.0 : 0.55)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .padding(.horizontal, 16)

            // Bottom Action Bar
            HStack(spacing: 8) {
                Button {
                    if let selectedDeviceID {
                        appState.removeDevice(selectedDeviceID)
                        self.selectedDeviceID = nil
                    }
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 22, height: 18)
                }
                .disabled(selectedDeviceID == nil)
                .help("Remove selected device")

                Button {
                    appState.refreshConnectedDevices()
                } label: {
                    Label("Scan", systemImage: "arrow.clockwise")
                }
                .help("Detect connected mice & trackpads")

                Spacer()

                Text("Tip: Scroll a device to highlight its row")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }
}

private struct DeviceTableRow: View {
    @ObservedObject var appState: AppState
    let device: DeviceProfile
    let isSelected: Bool
    let isActive: Bool
    @Binding var gearDeviceID: String?
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            // Device icon + live activity indicator
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: deviceIconName(for: device.kind))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)

                if isActive {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color(nsColor: .textBackgroundColor), lineWidth: 1))
                }
            }

            // Source Name
            VStack(alignment: .leading, spacing: 1) {
                Text(device.displayName)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let transport = device.transport, !transport.isEmpty {
                    Text(transport)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Scrolling Mode Picker
            Picker("", selection: Binding(
                get: { device.mode },
                set: { appState.updateMode(for: device.id, mode: $0) }
            )) {
                ForEach(ScrollDirectionMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 122)

            // Step Size Control
            Group {
                if device.isContinuous {
                    Text("Continuous")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 5) {
                        Toggle("", isOn: Binding(
                            get: { device.stepSizeEnabled },
                            set: { appState.updateStepSizeEnabled(for: device.id, enabled: $0) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        TextField(
                            "",
                            value: Binding(
                                get: { device.stepSize },
                                set: { appState.updateStepSize(for: device.id, stepSize: $0) }
                            ),
                            format: .number
                        )
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 36)
                        .disabled(!device.stepSizeEnabled)

                        Stepper(
                            "",
                            value: Binding(
                                get: { device.stepSize },
                                set: { appState.updateStepSize(for: device.id, stepSize: $0) }
                            ),
                            in: 1...20
                        )
                        .labelsHidden()
                        .disabled(!device.stepSizeEnabled)
                    }
                }
            }
            .frame(width: 112, alignment: .leading)

            // Last used
            Text(isActive ? "Active now" : relativeTime(from: device.lastUsed))
                .font(.caption)
                .foregroundStyle(isActive ? Color.green : Color.secondary)
                .frame(width: 90, alignment: .leading)

            // Gear Options Popover
            Button {
                gearDeviceID = (gearDeviceID == device.id) ? nil : device.id
            } label: {
                Image(systemName: "gearshape")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 28)
            .popover(isPresented: Binding(
                get: { gearDeviceID == device.id },
                set: { if !$0 { gearDeviceID = nil } }
            )) {
                DeviceOptionsPopover(appState: appState, device: device)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            isActive
                ? Color.green.opacity(0.08)
                : (isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
    }

    private func relativeTime(from date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 45 {
            return "Just now"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct DeviceOptionsPopover: View {
    @ObservedObject var appState: AppState
    let device: DeviceProfile
    @State private var nameDraft: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(device.name)
                .font(.headline)
                .lineLimit(1)

            TextField("Custom label (optional)", text: $nameDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    appState.renameDevice(device.id, customName: nameDraft)
                }

            Divider()

            Text("Axes affected when reversing:")
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Reverse Vertical (Axis 1)", isOn: Binding(
                get: { device.reverseVertical },
                set: { appState.updateAxes(for: device.id, vertical: $0, horizontal: device.reverseHorizontal) }
            ))

            Toggle("Reverse Horizontal (Axis 2)", isOn: Binding(
                get: { device.reverseHorizontal },
                set: { appState.updateAxes(for: device.id, vertical: device.reverseVertical, horizontal: $0) }
            ))

            HStack {
                Spacer()
                Button("Save Label") {
                    appState.renameDevice(device.id, customName: nameDraft)
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 240)
        .onAppear {
            nameDraft = device.customName ?? ""
        }
    }
}

private struct AppSettingsView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            VStack(alignment: .leading, spacing: 14) {
                Toggle("Start at login", isOn: Binding(
                    get: { appState.loginManager.isEnabled },
                    set: { appState.loginManager.setEnabled($0) }
                ))
                .toggleStyle(.checkbox)

                switch appState.loginManager.status {
                case .requiresApproval:
                    HStack(spacing: 8) {
                        Text("Approval needed in System Settings → Login Items.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Button("Open") {
                            appState.loginManager.openLoginItemsSettings()
                        }
                        .controlSize(.mini)
                    }
                    .padding(.leading, 20)
                case .unavailable(let reason):
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                case .enabled, .disabled:
                    EmptyView()
                }

                Toggle("Show in menu bar", isOn: Binding(
                    get: { appState.showInMenuBar },
                    set: { appState.setShowInMenuBar($0) }
                ))
                .toggleStyle(.checkbox)

                if !appState.showInMenuBar {
                    Text("When hidden, reopen Scroll Mode from Applications or Spotlight to adjust settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                        .frame(maxWidth: 340, alignment: .leading)
                }
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )

            // Status & Footer Card
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(appState.permissionManager.isAccessibilityGranted ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(
                        appState.permissionManager.isAccessibilityGranted
                            ? "Accessibility: Granted"
                            : "Accessibility: Not Granted"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if !appState.permissionManager.isAccessibilityGranted {
                    Button("Grant Access") {
                        appState.permissionManager.requestAccessibilityPrompt()
                    }
                    .controlSize(.small)
                } else {
                    Button("Recheck") {
                        appState.retryTapIfPermitted()
                    }
                    .controlSize(.small)
                }

                Spacer()

                Button("Quit Scroll Mode") {
                    NSApp.terminate(nil)
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 28)

            Spacer()

            Text("Scroll Mode v1.0 • Lightweight Native macOS Utility")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 12)
        }
        .onAppear {
            appState.loginManager.refresh()
            _ = appState.permissionManager.refresh()
        }
    }
}
