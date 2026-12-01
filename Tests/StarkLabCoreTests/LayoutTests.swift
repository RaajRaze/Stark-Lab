import CoreGraphics
import Foundation
import Testing

@testable import StarkLabCore

private func display(_ id: UInt32, _ width: CGFloat, _ height: CGFloat, builtIn: Bool = false) -> DisplayDescriptor {
    let frame = CGRect(x: 0, y: 0, width: width, height: height)
    return DisplayDescriptor(id: id, name: "Display \(id)", frame: frame, visibleFrame: frame, isBuiltIn: builtIn)
}

@Suite struct DisplayPlanTests {
    private let laptop = display(1, 1204, 753, builtIn: true)
    private let monitor = display(2, 1920, 1080)
    private let smaller = display(3, 1280, 720)

    @Test func noDisplaysMeansNoPlan() {
        #expect(DisplayPlan.make(displays: []) == nil)
    }

    @Test func laptopAloneHostsBothWindows() throws {
        let plan = try #require(DisplayPlan.make(displays: [laptop]))
        #expect(plan.stage == laptop && plan.control == laptop)
        #expect(!plan.isMultiDisplay)
    }

    @Test func largestExternalGetsTheStageAndLaptopGetsControls() throws {
        let plan = try #require(DisplayPlan.make(displays: [laptop, smaller, monitor]))
        #expect(plan.stage == monitor)
        #expect(plan.control == laptop)
    }

    @Test func choosingTheLaptopForTheStageMovesControlsAway() throws {
        let plan = try #require(DisplayPlan.make(displays: [laptop, monitor], preferredStageID: 1))
        #expect(plan.stage == laptop)
        #expect(plan.control == monitor)
    }

    @Test func aDisconnectedPreferenceFallsBack() throws {
        let plan = try #require(DisplayPlan.make(displays: [laptop, monitor], preferredStageID: 99))
        #expect(plan.stage == monitor)
    }

    @Test func clamshellModeSharesOneExternalDisplay() throws {
        let plan = try #require(DisplayPlan.make(displays: [monitor]))
        #expect(plan.stage == monitor && plan.control == monitor)
    }
}

@Suite struct StageLayoutTests {
    @Test(arguments: [(1920.0, 1080.0), (2560.0, 1440.0), (1680.0, 1050.0)])
    func monitorsUseTheWideLayout(width: Double, height: Double) {
        let layout = StageLayout(size: CGSize(width: width, height: height))
        #expect(layout.mode == .wide)
        // The centre column must keep more room than either side.
        #expect(width - 2 * layout.sidebarWidth - 4 * layout.margin > layout.sidebarWidth)
    }

    @Test func typeScalesWithTheMonitor() {
        #expect(StageLayout(size: CGSize(width: 1920, height: 1080)).scale == 1)
        #expect(StageLayout(size: CGSize(width: 2560, height: 1440)).scale > 1.3)
        #expect(StageLayout(size: CGSize(width: 800, height: 600)).scale == 0.78)
        #expect(StageLayout(size: CGSize(width: 7680, height: 4320)).scale == 1.4)
    }

    @Test func smallerWindowsDropColumns() {
        #expect(StageLayout(size: CGSize(width: 1000, height: 700)).mode == .compact)
        #expect(StageLayout(size: CGSize(width: 720, height: 900)).mode == .stacked)
    }
}
