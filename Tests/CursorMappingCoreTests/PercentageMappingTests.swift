import CoreGraphics
@testable import CursorMappingCore
import Testing

@Suite
struct PercentageMappingTests {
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

    @Test
    func testMapsExternalTopToBuiltInTop() {
        let mapper = makeMapper()
        let warp = mapper.warpTarget(for: CGPoint(x: 2556, y: 0), deltaX: 4)

        #expect(warp?.direction == .externalToBuiltIn)
        #expect(isClose(warp?.destination.x, 2566))
        #expect(isClose(warp?.destination.y, 214))
        #expect(isClose(warp?.sourcePercentY, 0))
    }

    @Test
    func testMapsExternalMiddleToBuiltInMiddle() {
        let mapper = makeMapper()
        let warp = mapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: 4)

        #expect(warp?.direction == .externalToBuiltIn)
        #expect(isClose(warp?.destination.x, 2566))
        #expect(isClose(warp?.destination.y, 767.5))
        #expect(isClose(warp?.sourcePercentY, 0.5))
    }

    @Test
    func testMapsExternalBottomToBuiltInBottom() {
        let mapper = makeMapper()
        let warp = mapper.warpTarget(for: CGPoint(x: 2556, y: 1440), deltaX: 4)

        #expect(warp?.direction == .externalToBuiltIn)
        #expect(isClose(warp?.destination.x, 2566))
        #expect(isClose(warp?.destination.y, 1321))
        #expect(isClose(warp?.sourcePercentY, 1))
    }

    @Test
    func testMapsBuiltInBackToExternal() {
        let mapper = makeMapper()
        let warp = mapper.warpTarget(for: CGPoint(x: 2562, y: 767.5), deltaX: -4)

        #expect(warp?.direction == .builtInToExternal)
        #expect(isClose(warp?.destination.x, 2554))
        #expect(isClose(warp?.destination.y, 720))
        #expect(isClose(warp?.sourcePercentY, 0.5))
    }

    @Test
    func testClampsMappedYOutsideSourceFrame() {
        let mapper = makeMapper()

        #expect(isClose(mapper.mappedY(from: external.frame, to: builtIn.frame, y: -100), 214))
        #expect(isClose(mapper.mappedY(from: external.frame, to: builtIn.frame, y: 2000), 1321))
    }

    @Test
    func testDoesNotWarpWhenMovingAwayFromEdge() {
        let mapper = makeMapper()

        #expect(mapper.warpTarget(for: CGPoint(x: 2556, y: 720), deltaX: -4) == nil)
        #expect(mapper.warpTarget(for: CGPoint(x: 2562, y: 767.5), deltaX: 4) == nil)
    }

    @Test
    func testResolvesBuiltInDisplayToRightOfExternal() {
        let pair = DisplayPairResolver.chooseBuiltInRightOfExternal(from: [builtIn, external])

        #expect(pair?.external == external)
        #expect(pair?.builtIn == builtIn)
    }

    private func makeMapper() -> CursorPercentageMapper {
        CursorPercentageMapper(
            pair: DisplayPair(external: external, builtIn: builtIn),
            configuration: CursorMappingConfiguration(mode: .exactPercent)
        )
    }

    private func isClose(_ actual: CGFloat?, _ expected: CGFloat, accuracy: CGFloat = 0.001) -> Bool {
        guard let actual else { return false }
        return abs(actual - expected) <= accuracy
    }

    private func isClose(_ actual: CGFloat, _ expected: CGFloat, accuracy: CGFloat = 0.001) -> Bool {
        abs(actual - expected) <= accuracy
    }
}
