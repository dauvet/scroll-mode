import AppKit
import Combine
import ScrollModeCore
import SwiftUI

@MainActor
public final class MenuBarController: NSObject, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let appState: AppState
    private var cancellables = Set<AnyCancellable>()

    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    public init(
        appState: AppState,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.appState = appState
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        super.init()

        appState.$isEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIconAppearance()
            }
            .store(in: &cancellables)

        setVisible(appState.showInMenuBar)
    }

    public func setVisible(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                if let button = item.button {
                    button.image = makeStatusIcon()
                    button.toolTip = "Scroll Mode"
                    button.target = self
                    button.action = #selector(handleStatusButtonClick(_:))
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                }
                self.statusItem = item
            }
            updateStatusIconAppearance()
        } else {
            closePopover()
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    private func updateStatusIconAppearance() {
        statusItem?.button?.alphaValue = appState.isEnabled ? 1.0 : 0.45
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(relativeTo: sender)
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            closePopover()
            showContextMenu(from: sender)
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        let toggleTitle = appState.isEnabled ? "Disable Scroll Mode" : "Enable Scroll Mode"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleEnabledFromMenu), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Scroll Mode", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func toggleEnabledFromMenu() {
        appState.setEnabled(!appState.isEnabled)
    }

    @objc private func openSettingsFromMenu() {
        onOpenSettings()
    }

    @objc private func quitFromMenu() {
        onQuit()
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if let popover, popover.isShown {
            closePopover()
            return
        }

        appState.retryTapIfPermitted()

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self

        let rootView = MenuBarPopoverView(
            appState: appState,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings()
            },
            onQuit: { [weak self] in
                self?.closePopover()
                self?.onQuit()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = .preferredContentSize
        let fittingSize = hosting.sizeThatFits(in: CGSize(width: 330, height: 600))
        pop.contentSize = fittingSize
        pop.contentViewController = hosting

        self.popover = pop
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func closePopover() {
        popover?.performClose(nil)
        popover?.contentViewController = nil
        popover = nil
    }

    public func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
    }

    /// Draws a crisp 18x18 monochrome template icon representing bidirectional scroll control.
    private func makeStatusIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // Rounded mouse/trackpad outline
            let bodyRect = NSRect(x: 3.5, y: 2.0, width: 11.0, height: 14.0)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 4.5, yRadius: 4.5)
            bodyPath.lineWidth = 1.4
            bodyPath.stroke()

            // Center vertical stem + bidirectional arrowheads
            let stem = NSBezierPath()
            stem.lineWidth = 1.4
            stem.lineCapStyle = .round
            stem.lineJoinStyle = .round

            // Vertical line
            stem.move(to: NSPoint(x: 9.0, y: 5.2))
            stem.line(to: NSPoint(x: 9.0, y: 12.8))

            // Top chevron
            stem.move(to: NSPoint(x: 6.7, y: 10.6))
            stem.line(to: NSPoint(x: 9.0, y: 13.0))
            stem.line(to: NSPoint(x: 11.3, y: 10.6))

            // Bottom chevron
            stem.move(to: NSPoint(x: 6.7, y: 7.4))
            stem.line(to: NSPoint(x: 9.0, y: 5.0))
            stem.line(to: NSPoint(x: 11.3, y: 7.4))

            stem.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var appState: AppState
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header + Master Toggle
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scroll Mode")
                        .font(.headline)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(statusLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { appState.isEnabled },
                    set: { appState.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            if !appState.permissionManager.isAccessibilityGranted {
                Button {
                    appState.permissionManager.requestAccessibilityPrompt()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Accessibility Permission Needed")
                                .font(.caption.weight(.semibold))
                            Text("Click to allow Scroll Mode in System Settings")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            Divider()

            // Quick device controls
            if appState.devices.isEmpty {
                Text("Scroll with any mouse or trackpad to detect it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(appState.devices.prefix(5)) { device in
                        QuickDeviceRow(appState: appState, device: device)
                    }
                }
            }

            Divider()

            // Footer actions
            HStack {
                Button {
                    onOpenSettings()
                } label: {
                    Label("Settings...", systemImage: "gearshape")
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.subheadline)

                Spacer()

                Button {
                    onQuit()
                } label: {
                    Text("Quit")
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 330)
    }

    private var statusColor: Color {
        if !appState.permissionManager.isAccessibilityGranted {
            return .orange
        }
        return appState.isEnabled ? .green : .secondary
    }

    private var statusLabel: String {
        if !appState.permissionManager.isAccessibilityGranted {
            return "Needs Accessibility"
        }
        return appState.isEnabled ? "Active" : "Disabled"
    }
}

private struct QuickDeviceRow: View {
    @ObservedObject var appState: AppState
    let device: DeviceProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: deviceIconName(for: device.kind))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(device.displayName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if appState.activeDeviceID == device.id {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                }
                Spacer()
                Picker("", selection: Binding(
                    get: { device.mode },
                    set: { appState.updateMode(for: device.id, mode: $0) }
                )) {
                    ForEach(ScrollDirectionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 108)
                .controlSize(.small)
            }

            if !device.isContinuous {
                HStack(spacing: 6) {
                    Spacer().frame(width: 16)
                    Toggle("Step size", isOn: Binding(
                        get: { device.stepSizeEnabled },
                        set: { appState.updateStepSizeEnabled(for: device.id, enabled: $0) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Spacer()

                    Stepper(
                        value: Binding(
                            get: { device.stepSize },
                            set: { appState.updateStepSize(for: device.id, stepSize: $0) }
                        ),
                        in: 1...20
                    ) {
                        Text("\(device.stepSize) lines")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(device.stepSizeEnabled ? .primary : .secondary)
                    }
                    .controlSize(.small)
                    .disabled(!device.stepSizeEnabled)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

func deviceIconName(for kind: DeviceKind) -> String {
    switch kind {
    case .trackpad:
        return "rectangle.and.hand.point.up.left"
    case .mouse:
        return "computermouse"
    case .app:
        return "terminal"
    case .unknown:
        return "questionmark.square"
    }
}
