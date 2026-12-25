// UIKit / AppKit seam. The sandbox (QuickJS, validator) is pure Foundation;
// only the renderer's container view and the screen scale differ per platform.

import Foundation
#if canImport(QuartzCore)
import QuartzCore
#endif
#if canImport(Security)
import Security
#endif
#if canImport(UIKit)
import UIKit

/// `UIView` on iOS, `NSView` on macOS — the type of `WidgetHost.view`.
public typealias PlatformView = UIView
/// `UIImage` on iOS, `NSImage` on macOS — a renderer snapshot.
public typealias PlatformImage = UIImage

enum PlatformScreen {
    static var scale: Double { Double(UIScreen.main.scale) }
}
#elseif canImport(AppKit)
import AppKit

/// `UIView` on iOS, `NSView` on macOS — the type of `WidgetHost.view`.
public typealias PlatformView = NSView
/// `UIImage` on iOS, `NSImage` on macOS — a renderer snapshot.
public typealias PlatformImage = NSImage

enum PlatformScreen {
    /// The widget is created before it is in a window; the main screen's scale
    /// is the best guess and the renderer reports the real `devicePixelRatio`
    /// with its first `size` message anyway.
    private static let lock = NSLock()
    private static var cached: Double = 2

    /// NSScreen is main-thread only; other threads get the last scale the main thread saw.
    static var scale: Double {
        if Thread.isMainThread {
            let scale = Double(NSScreen.main?.backingScaleFactor ?? 2)
            lock.lock()
            cached = scale
            lock.unlock()
            return scale
        }
        lock.lock()
        defer { lock.unlock() }
        return cached
    }
}
#else
/// The view of a widget where the system has no view toolkit: the client's renderer draws, and the client says
/// where the view is and whether it is on screen.
open class PlatformView {
    open var frame: CGRect
    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public private(set) weak var superview: PlatformView?
    public private(set) var subviews: [PlatformView] = []
    /// Whether the client shows the view; the widget sleeps while it does not.
    public var isOnScreen = false { didSet { if isOnScreen != oldValue { onScreenChanged() } } }

    public init(frame: CGRect = .zero) { self.frame = frame }

    open func onScreenChanged() {}

    public func addSubview(_ view: PlatformView) {
        view.removeFromSuperview()
        view.superview = self
        subviews.append(view)
    }

    public func removeFromSuperview() {
        superview?.subviews.removeAll { $0 === self }
        superview = nil
    }
}

/// A renderer snapshot: premultiplied BGRA rows without padding.
public struct PlatformImage {
    public let width: Int, height: Int
    public let pixels: Data

    public init(width: Int, height: Int, pixels: Data) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

enum PlatformScreen {
    /// The renderer reports the real `devicePixelRatio` with its first `size` message.
    static let scale: Double = 2
}

func autoreleasepool<Result>(_ block: () throws -> Result) rethrows -> Result { try block() }

/// The monotonic clock Core Animation gives on Apple systems, in seconds.
func CACurrentMediaTime() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
#endif

enum PlatformRandom {
    static func bytes(_ count: Int) -> [UInt8] {
        #if canImport(Security)
        var bytes = [UInt8](repeating: 0, count: count)
        if SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess { return bytes }
        #endif
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }
}

enum PlatformLayers {
    /// Runs the block in one layer transaction, where there are layers.
    static func transaction<Result>(animated: Bool = true, _ block: () throws -> Result) rethrows -> Result {
        #if canImport(QuartzCore)
        CATransaction.begin()
        if !animated { CATransaction.setDisableActions(true) }
        defer { CATransaction.commit() }
        #endif
        return try block()
    }
}
