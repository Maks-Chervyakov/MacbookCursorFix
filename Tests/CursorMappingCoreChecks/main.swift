import CoreGraphics
import CursorMappingCore
import Foundation

private let external = DisplayBounds(
    id: 3,
    name: "DELL S2725QC",
    isBuiltIn: false,
    frame: CGRect(x: 0, y: 0, width: 2560, height: 1440)
)

private let builtIn = DisplayBounds(
    id: 1,
    name: "Built-in Retina Display",
    isBuiltIn: true,
    frame: CGRect(x: 2560, y: 214, width: 1710, height: 1107)
)

private let pair = DisplayPair(external: external, builtIn: builtIn)
private let exactMapper = CursorPercentageMapper(
    pair: pair,
    configuration: CursorMappingConfiguration(mode: .exactPercent)
)
private let comfortMapper = CursorPercentageMapper(
    pair: pair,
    configuration: CursorMappingConfiguration(mode: .comfort)
)
private let deadZonesMapper = CursorPercentageMapper(
    pair: pair,
    configuration: CursorMappingConfiguration(mode: .deadZonesOnly)
)

check("exact external top maps to built-in top") {
    let warp = exactMapper.warpTarget(for: CGPoint(x: 2556, y: 0), deltaX: 4)
    try expect(warp?.direction == .externalToBuiltIn)
    try expectClose(warp?.destination.x, 2566)
    try expectClose(warp?.destination.y, 214)
    try expectClose(warp?.sourcePercentY, 0)
}

check("exact external middle maps to built-in middle") {
    let warp = exactMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4)
    try expect(warp?.direction == .externalToBuiltIn)
    try expectClose(warp?.destination.x, 2566)
    try expectClose(warp?.destination.y, 767.5)
    try expectClose(warp?.sourcePercentY, 0.5)
}

check("exact external bottom maps to built-in bottom") {
    let warp = exactMapper.warpTarget(for: CGPoint(x: 2556, y: 1440), deltaX: 4)
    try expect(warp?.direction == .externalToBuiltIn)
    try expectClose(warp?.destination.x, 2566)
    try expectClose(warp?.destination.y, 1321)
    try expectClose(warp?.sourcePercentY, 1)
}

check("exact built-in maps back to external") {
    let warp = exactMapper.warpTarget(for: CGPoint(x: 2562, y: 767.5), deltaX: -4)
    try expect(warp?.direction == .builtInToExternal)
    try expectClose(warp?.destination.x, 2554)
    try expectClose(warp?.destination.y, 720)
    try expectClose(warp?.sourcePercentY, 0.5)
}

check("mapped y clamps outside source frame") {
    try expectClose(exactMapper.mappedY(from: external.frame, to: builtIn.frame, y: -100), 214)
    try expectClose(exactMapper.mappedY(from: external.frame, to: builtIn.frame, y: 2000), 1321)
}

check("moving away from edge does not warp") {
    try expect(exactMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: -4) == nil)
    try expect(exactMapper.warpTarget(for: CGPoint(x: 2562, y: 767.5), deltaX: 4) == nil)
}

check("resolver selects built-in right of external") {
    let pair = DisplayPairResolver.chooseBuiltInRightOfExternal(from: [builtIn, external])
    try expect(pair?.external == external)
    try expect(pair?.builtIn == builtIn)
}

check("comfort lands deeper than exact percent") {
    let exactWarp = exactMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4)
    let comfortWarp = comfortMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4)

    try expect((comfortWarp?.destination.x ?? 0) > (exactWarp?.destination.x ?? 0))
    try expect((comfortWarp?.landingInset ?? 0) > (exactWarp?.landingInset ?? 0))
}

check("comfort carries horizontal motion and clamps landing") {
    let slowWarp = comfortMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 2)
    let fastWarp = comfortMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 60)

    try expect((fastWarp?.destination.x ?? 0) > (slowWarp?.destination.x ?? 0))
    try expectClose(fastWarp?.landingInset, 90)
    try expect((fastWarp?.destination.x ?? 0) < builtIn.frame.maxX)
}

check("dead zones only skips normal overlap") {
    let warp = deadZonesMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4)
    try expect(warp == nil)
}

check("dead zones only warps outside target vertical range") {
    let warp = deadZonesMapper.warpTarget(for: CGPoint(x: 2556, y: 100), deltaX: 4)
    try expect(warp?.direction == .externalToBuiltIn)
}

check("lower right dead zone warps even when screen delta is zero") {
    let location = CGPoint(x: external.frame.maxX - 2, y: external.frame.maxY - 20)

    try expect(comfortMapper.warpTarget(for: location, deltaX: 0)?.direction == .externalToBuiltIn)
    try expect(exactMapper.warpTarget(for: location, deltaX: 0)?.direction == .externalToBuiltIn)
    try expect(deadZonesMapper.warpTarget(for: location, deltaX: 0)?.direction == .externalToBuiltIn)
}

check("zero delta inside normal overlap does not warp") {
    let location = CGPoint(x: external.frame.maxX - 2, y: 720)

    try expect(comfortMapper.warpTarget(for: location, deltaX: 0) == nil)
    try expect(exactMapper.warpTarget(for: location, deltaX: 0) == nil)
    try expect(deadZonesMapper.warpTarget(for: location, deltaX: 0) == nil)
}

check("re-arm blocks immediate reverse at seam") {
    var gate = CursorRearmGate()
    guard let warp = comfortMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4) else {
        throw CheckError.missingValue
    }

    gate.record(warp)

    try expect(
        gate.allows(
            .builtInToExternal,
            at: CGPoint(x: builtIn.frame.minX + 2, y: 767.5),
            pair: pair,
            configuration: comfortMapper.configuration
        ) == false
    )
    try expect(
        gate.allows(
            .builtInToExternal,
            at: CGPoint(x: builtIn.frame.minX + 40, y: 767.5),
            pair: pair,
            configuration: comfortMapper.configuration
        )
    )
}

check("re-arm observes safe distance before next seam event") {
    var gate = CursorRearmGate()
    guard let warp = comfortMapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4) else {
        throw CheckError.missingValue
    }

    gate.record(warp)
    gate.observe(
        at: CGPoint(x: builtIn.frame.minX + 40, y: 767.5),
        pair: pair,
        configuration: comfortMapper.configuration
    )

    try expect(
        gate.allows(
            .builtInToExternal,
            at: CGPoint(x: builtIn.frame.minX + 2, y: 767.5),
            pair: pair,
            configuration: comfortMapper.configuration
        )
    )
}

print("CursorMappingCoreChecks passed")

private func check(_ name: String, _ body: () throws -> Void) {
    do {
        try body()
    } catch {
        fputs("Check failed: \(name): \(error)\n", stderr)
        exit(1)
    }
}

private func expect(_ condition: Bool) throws {
    if !condition {
        throw CheckError.expectationFailed
    }
}

private func expectClose(_ actual: CGFloat?, _ expected: CGFloat, accuracy: CGFloat = 0.001) throws {
    guard let actual else {
        throw CheckError.missingValue
    }

    try expectClose(actual, expected, accuracy: accuracy)
}

private func expectClose(_ actual: CGFloat, _ expected: CGFloat, accuracy: CGFloat = 0.001) throws {
    if abs(actual - expected) > accuracy {
        throw CheckError.notClose(actual: Double(actual), expected: Double(expected))
    }
}

private enum CheckError: Error, CustomStringConvertible {
    case expectationFailed
    case missingValue
    case notClose(actual: Double, expected: Double)

    var description: String {
        switch self {
        case .expectationFailed:
            "expectation failed"
        case .missingValue:
            "missing value"
        case let .notClose(actual, expected):
            "actual \(actual) is not close to expected \(expected)"
        }
    }
}
