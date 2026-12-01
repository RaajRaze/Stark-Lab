import CoreGraphics
import Foundation

/// A screen, described without depending on AppKit.
public struct DisplayDescriptor: Equatable, Sendable, Identifiable {
    public let id: UInt32
    public let name: String
    /// Full screen rectangle in global screen coordinates.
    public let frame: CGRect
    /// Area not covered by the menu bar or Dock.
    public let visibleFrame: CGRect
    public let isBuiltIn: Bool

    public init(id: UInt32, name: String, frame: CGRect, visibleFrame: CGRect, isBuiltIn: Bool) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isBuiltIn = isBuiltIn
    }

    var area: CGFloat { frame.width * frame.height }
}

/// Which screen hosts the cinematic stage and which hosts the control window.
public struct DisplayPlan: Equatable, Sendable {
    public let stage: DisplayDescriptor
    public let control: DisplayDescriptor

    /// True when the two windows can live on different screens.
    public var isMultiDisplay: Bool { stage.id != control.id }

    /// - The stage takes `preferredStageID` if connected, otherwise the largest
    ///   external screen, otherwise the only screen there is.
    /// - The control window prefers the MacBook's built-in screen, but never
    ///   shares a screen with the stage if another one is available.
    public static func make(
        displays: [DisplayDescriptor], preferredStageID: UInt32? = nil
    ) -> DisplayPlan? {
        guard let first = displays.first else { return nil }

        let preferred = displays.first { $0.id == preferredStageID }
        let largestExternal = displays.filter { !$0.isBuiltIn }.max { $0.area < $1.area }
        let stage = preferred ?? largestExternal ?? first

        let others = displays.filter { $0.id != stage.id }
        let control = others.first { $0.isBuiltIn } ?? others.first ?? stage

        return DisplayPlan(stage: stage, control: control)
    }
}
