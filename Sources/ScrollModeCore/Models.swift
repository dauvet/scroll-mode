import Foundation

/// Scroll direction behavior for a specific input source.
public enum ScrollDirectionMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case natural = "Natural"
    case classic = "Classic"
    case unchanged = "Unchanged"

    public var id: String { rawValue }
}

/// Classification of the scroll event origin.
public enum DeviceKind: String, Codable, Sendable {
    case trackpad
    case mouse
    case app
    case unknown
}

/// Persistent per-device configuration and metadata.
public struct DeviceProfile: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var customName: String?
    public var kind: DeviceKind
    public var isContinuous: Bool
    public var mode: ScrollDirectionMode
    public var stepSizeEnabled: Bool
    public var stepSize: Int
    public var reverseVertical: Bool
    public var reverseHorizontal: Bool
    public var lastUsed: Date
    public var vendorID: Int?
    public var productID: Int?
    public var transport: String?

    public var displayName: String {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customName
        }
        return name
    }

    public init(
        id: String,
        name: String,
        customName: String? = nil,
        kind: DeviceKind,
        isContinuous: Bool,
        mode: ScrollDirectionMode = .unchanged,
        stepSizeEnabled: Bool = false,
        stepSize: Int = 3,
        reverseVertical: Bool = true,
        reverseHorizontal: Bool = true,
        lastUsed: Date = Date(),
        vendorID: Int? = nil,
        productID: Int? = nil,
        transport: String? = nil
    ) {
        self.id = id
        self.name = name
        self.customName = customName
        self.kind = kind
        self.isContinuous = isContinuous
        self.mode = mode
        self.stepSizeEnabled = stepSizeEnabled
        self.stepSize = min(max(stepSize, 1), 20)
        self.reverseVertical = reverseVertical
        self.reverseHorizontal = reverseHorizontal
        self.lastUsed = lastUsed
        self.vendorID = vendorID
        self.productID = productID
        self.transport = transport
    }

    public var resolvedRule: ResolvedRule {
        ResolvedRule(
            deviceKey: id,
            mode: mode,
            stepSizeEnabled: !isContinuous && stepSizeEnabled,
            stepSize: min(max(stepSize, 1), 20),
            reverseVertical: reverseVertical,
            reverseHorizontal: reverseHorizontal
        )
    }
}

/// Compact value-type rule evaluated on the CGEventTap hot path (zero heap allocation).
public struct ResolvedRule: Sendable, Equatable {
    public let deviceKey: String
    public let mode: ScrollDirectionMode
    public let stepSizeEnabled: Bool
    public let stepSize: Int
    public let reverseVertical: Bool
    public let reverseHorizontal: Bool

    public init(
        deviceKey: String,
        mode: ScrollDirectionMode,
        stepSizeEnabled: Bool,
        stepSize: Int,
        reverseVertical: Bool = true,
        reverseHorizontal: Bool = true
    ) {
        self.deviceKey = deviceKey
        self.mode = mode
        self.stepSizeEnabled = stepSizeEnabled
        self.stepSize = stepSize
        self.reverseVertical = reverseVertical
        self.reverseHorizontal = reverseHorizontal
    }

    public static let passthrough = ResolvedRule(
        deviceKey: "passthrough",
        mode: .unchanged,
        stepSizeEnabled: false,
        stepSize: 3,
        reverseVertical: true,
        reverseHorizontal: true
    )
}

/// Metadata resolved from IOKit or process info for an input source.
public struct ResolvedDeviceMetadata: Sendable, Equatable {
    public let key: String
    public let name: String
    public let kind: DeviceKind
    public let isContinuous: Bool
    public let vendorID: Int?
    public let productID: Int?
    public let transport: String?

    public init(
        key: String,
        name: String,
        kind: DeviceKind,
        isContinuous: Bool,
        vendorID: Int? = nil,
        productID: Int? = nil,
        transport: String? = nil
    ) {
        self.key = key
        self.name = name
        self.kind = kind
        self.isContinuous = isContinuous
        self.vendorID = vendorID
        self.productID = productID
        self.transport = transport
    }
}
