import CoreGraphics
import Foundation

/// Reads and sets the built-in screen's brightness through macOS's DisplayServices library.
///
/// That library is private to Apple, so it could change in a future macOS. Everything here fails
/// quietly (returning nil or false), and STARK then says brightness can't be changed rather than
/// guessing. It only ever touches the built-in screen, never an external monitor.
enum DisplayBrightness {
    private typealias GetFunction = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFunction = @convention(c) (UInt32, Float) -> Int32

    nonisolated(unsafe) private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        guard let library, let symbol = dlsym(library, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    /// The built-in display, if this Mac has one that is on.
    static func builtInDisplay() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// From 0 to 1, or nil if it can't be read.
    static func read() -> Double? {
        guard let id = builtInDisplay(), let get = function("DisplayServicesGetBrightness", as: GetFunction.self) else {
            return nil
        }
        var level: Float = -1
        guard get(id, &level) == 0, (0...1).contains(level) else { return nil }
        return Double(level)
    }

    static func write(_ level: Double) -> Bool {
        guard let id = builtInDisplay(), let set = function("DisplayServicesSetBrightness", as: SetFunction.self) else {
            return false
        }
        return set(id, Float(min(max(level, 0), 1))) == 0
    }
}
