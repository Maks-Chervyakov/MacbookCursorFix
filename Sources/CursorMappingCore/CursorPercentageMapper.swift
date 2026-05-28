import CoreGraphics
import Foundation

public enum CursorBridgeMode: String, CaseIterable, Sendable {
    case comfort
    case exactPercent
    case deadZonesOnly

    public var displayName: String {
        switch self {
        case .comfort:
            "Comfort"
        case .exactPercent:
            "Exact Percent"
        case .deadZonesOnly:
            "Dead Zones Only"
        }
    }
}

public struct DisplayBounds: Equatable {
    public let id: UInt32
    public let name: String
    public let isBuiltIn: Bool
    public let frame: CGRect

    public init(id: UInt32, name: String, isBuiltIn: Bool, frame: CGRect) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.frame = frame
    }
}

public struct DisplayPair: Equatable {
    public let external: DisplayBounds
    public let builtIn: DisplayBounds

    public init(external: DisplayBounds, builtIn: DisplayBounds) {
        self.external = external
        self.builtIn = builtIn
    }
}

public struct CursorMappingConfiguration: Equatable {
    public var mode: CursorBridgeMode
    public var triggerWidth: CGFloat
    public var landingInset: CGFloat
    public var maxLandingInset: CGFloat
    public var horizontalCarryMultiplier: CGFloat
    public var cooldown: TimeInterval
    public var rearmDistance: CGFloat

    public init(
        mode: CursorBridgeMode = .comfort,
        triggerWidth: CGFloat? = nil,
        landingInset: CGFloat? = nil,
        maxLandingInset: CGFloat? = nil,
        horizontalCarryMultiplier: CGFloat? = nil,
        cooldown: TimeInterval? = nil,
        rearmDistance: CGFloat? = nil
    ) {
        let defaults = Self.defaults(for: mode)
        self.mode = mode
        self.triggerWidth = triggerWidth ?? defaults.triggerWidth
        self.landingInset = landingInset ?? defaults.landingInset
        self.maxLandingInset = maxLandingInset ?? defaults.maxLandingInset
        self.horizontalCarryMultiplier = horizontalCarryMultiplier ?? defaults.horizontalCarryMultiplier
        self.cooldown = cooldown ?? defaults.cooldown
        self.rearmDistance = rearmDistance ?? defaults.rearmDistance
    }

    private init(
        mode: CursorBridgeMode,
        triggerWidth: CGFloat,
        landingInset: CGFloat,
        maxLandingInset: CGFloat,
        horizontalCarryMultiplier: CGFloat,
        cooldown: TimeInterval,
        rearmDistance: CGFloat
    ) {
        self.mode = mode
        self.triggerWidth = triggerWidth
        self.landingInset = landingInset
        self.maxLandingInset = maxLandingInset
        self.horizontalCarryMultiplier = horizontalCarryMultiplier
        self.cooldown = cooldown
        self.rearmDistance = rearmDistance
    }

    private static func defaults(for mode: CursorBridgeMode) -> CursorMappingConfiguration {
        switch mode {
        case .comfort:
            CursorMappingConfiguration(
                mode: mode,
                triggerWidth: 10,
                landingInset: 28,
                maxLandingInset: 90,
                horizontalCarryMultiplier: 2,
                cooldown: 0.050,
                rearmDistance: 34
            )
        case .exactPercent:
            CursorMappingConfiguration(
                mode: mode,
                triggerWidth: 8,
                landingInset: 6,
                maxLandingInset: 6,
                horizontalCarryMultiplier: 0,
                cooldown: 0.150,
                rearmDistance: 0
            )
        case .deadZonesOnly:
            CursorMappingConfiguration(
                mode: mode,
                triggerWidth: 10,
                landingInset: 28,
                maxLandingInset: 72,
                horizontalCarryMultiplier: 1.5,
                cooldown: 0.060,
                rearmDistance: 34
            )
        }
    }
}

public enum CursorTransitionDirection: Equatable {
    case externalToBuiltIn
    case builtInToExternal

    public var opposite: CursorTransitionDirection {
        switch self {
        case .externalToBuiltIn:
            .builtInToExternal
        case .builtInToExternal:
            .externalToBuiltIn
        }
    }
}

public struct CursorWarp: Equatable {
    public let direction: CursorTransitionDirection
    public let destination: CGPoint
    public let sourcePercentY: CGFloat
    public let landingInset: CGFloat

    public init(
        direction: CursorTransitionDirection,
        destination: CGPoint,
        sourcePercentY: CGFloat,
        landingInset: CGFloat
    ) {
        self.direction = direction
        self.destination = destination
        self.sourcePercentY = sourcePercentY
        self.landingInset = landingInset
    }
}

public struct CursorPercentageMapper {
    public let pair: DisplayPair
    public let configuration: CursorMappingConfiguration

    public init(pair: DisplayPair, configuration: CursorMappingConfiguration = CursorMappingConfiguration()) {
        self.pair = pair
        self.configuration = configuration
    }

    public func warpTarget(for location: CGPoint, deltaX: CGFloat) -> CursorWarp? {
        let needsExternalBridge = isOutsideVerticalRange(location.y, of: pair.builtIn.frame)

        if shouldMoveFromExternalToBuiltIn(deltaX: deltaX, needsBridge: needsExternalBridge),
           isNearRightEdge(location, of: pair.external.frame, allowOvershoot: needsExternalBridge),
           shouldWarp(from: pair.external.frame, to: pair.builtIn.frame, y: location.y) {
            let percent = percentY(location.y, in: pair.external.frame)
            let landingInset = landingInset(for: deltaX, targetFrame: pair.builtIn.frame)
            return CursorWarp(
                direction: .externalToBuiltIn,
                destination: CGPoint(
                    x: pair.builtIn.frame.minX + landingInset,
                    y: y(percent: percent, in: pair.builtIn.frame)
                ),
                sourcePercentY: percent,
                landingInset: landingInset
            )
        }

        if deltaX < 0,
           isNearLeftEdge(location, of: pair.builtIn.frame),
           shouldWarp(from: pair.builtIn.frame, to: pair.external.frame, y: location.y) {
            let percent = percentY(location.y, in: pair.builtIn.frame)
            let landingInset = landingInset(for: deltaX, targetFrame: pair.external.frame)
            return CursorWarp(
                direction: .builtInToExternal,
                destination: CGPoint(
                    x: pair.external.frame.maxX - landingInset,
                    y: y(percent: percent, in: pair.external.frame)
                ),
                sourcePercentY: percent,
                landingInset: landingInset
            )
        }

        return nil
    }

    public func mappedY(from source: CGRect, to target: CGRect, y sourceY: CGFloat) -> CGFloat {
        y(percent: percentY(sourceY, in: source), in: target)
    }

    public func percentY(_ y: CGFloat, in frame: CGRect) -> CGFloat {
        guard frame.height > 0 else { return 0 }
        return clamp((y - frame.minY) / frame.height, lower: 0, upper: 1)
    }

    private func y(percent: CGFloat, in frame: CGRect) -> CGFloat {
        frame.minY + clamp(percent, lower: 0, upper: 1) * frame.height
    }

    private func landingInset(for deltaX: CGFloat, targetFrame: CGRect) -> CGFloat {
        let carry = abs(deltaX) * configuration.horizontalCarryMultiplier
        let requestedInset = configuration.landingInset + carry
        let maxInset = min(configuration.maxLandingInset, max(targetFrame.width - 1, 0))
        return clamp(requestedInset, lower: configuration.landingInset, upper: maxInset)
    }

    private func shouldWarp(from sourceFrame: CGRect, to targetFrame: CGRect, y: CGFloat) -> Bool {
        guard configuration.mode == .deadZonesOnly else { return true }
        guard sourceFrame.minY <= y && y <= sourceFrame.maxY else { return false }
        return isOutsideVerticalRange(y, of: targetFrame)
    }

    private func shouldMoveFromExternalToBuiltIn(deltaX: CGFloat, needsBridge: Bool) -> Bool {
        deltaX > 0 || (needsBridge && deltaX >= 0)
    }

    private func isOutsideVerticalRange(_ y: CGFloat, of frame: CGRect) -> Bool {
        y < frame.minY || y > frame.maxY
    }

    private func isNearRightEdge(_ location: CGPoint, of frame: CGRect, allowOvershoot: Bool) -> Bool {
        let xUpperBound = frame.maxX + (allowOvershoot ? configuration.triggerWidth : 0)

        return location.y >= frame.minY
            && location.y <= frame.maxY
            && location.x >= frame.maxX - configuration.triggerWidth
            && location.x <= xUpperBound
    }

    private func isNearLeftEdge(_ location: CGPoint, of frame: CGRect) -> Bool {
        location.y >= frame.minY
            && location.y <= frame.maxY
            && location.x >= frame.minX
            && location.x <= frame.minX + configuration.triggerWidth
    }
}

public struct CursorRearmGate: Equatable {
    public private(set) var blockedDirection: CursorTransitionDirection?

    public init(blockedDirection: CursorTransitionDirection? = nil) {
        self.blockedDirection = blockedDirection
    }

    public mutating func allows(
        _ direction: CursorTransitionDirection,
        at location: CGPoint,
        pair: DisplayPair,
        configuration: CursorMappingConfiguration
    ) -> Bool {
        updateRearm(at: location, pair: pair, configuration: configuration)
        return blockedDirection != direction
    }

    public mutating func observe(
        at location: CGPoint,
        pair: DisplayPair,
        configuration: CursorMappingConfiguration
    ) {
        updateRearm(at: location, pair: pair, configuration: configuration)
    }

    public mutating func record(_ warp: CursorWarp) {
        blockedDirection = warp.direction.opposite
    }

    public mutating func reset() {
        blockedDirection = nil
    }

    private mutating func updateRearm(
        at location: CGPoint,
        pair: DisplayPair,
        configuration: CursorMappingConfiguration
    ) {
        guard configuration.rearmDistance > 0, let blockedDirection else {
            if configuration.rearmDistance <= 0 {
                self.blockedDirection = nil
            }
            return
        }

        switch blockedDirection {
        case .builtInToExternal:
            if location.x >= pair.builtIn.frame.minX + configuration.rearmDistance {
                self.blockedDirection = nil
            }
        case .externalToBuiltIn:
            if location.x <= pair.external.frame.maxX - configuration.rearmDistance {
                self.blockedDirection = nil
            }
        }
    }
}

public enum DisplayPairResolver {
    public static func chooseBuiltInRightOfExternal(from displays: [DisplayBounds]) -> DisplayPair? {
        let builtIns = displays
            .filter(\.isBuiltIn)
            .sorted { $0.frame.minX < $1.frame.minX }

        for builtIn in builtIns {
            let external = displays
                .filter { !$0.isBuiltIn && $0.frame.maxX <= builtIn.frame.minX + 1 }
                .max { $0.frame.maxX < $1.frame.maxX }

            if let external {
                return DisplayPair(external: external, builtIn: builtIn)
            }
        }

        return nil
    }
}

private func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
    min(max(value, lower), upper)
}
