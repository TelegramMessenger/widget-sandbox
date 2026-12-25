import Foundation
#if canImport(QuartzCore)
import QuartzCore

/// The layer a side channel's surface draws into: a `CALayer` where there is Core Animation, the client's own object elsewhere.
public typealias WidgetSurfaceLayer = CALayer
#else
public typealias WidgetSurfaceLayer = AnyObject
#endif

public protocol SurfaceHostingRenderer: AnyObject {
    var surfaceLayer: ((String) -> WidgetSurfaceLayer?)? { get set }
    var surfaceLayout: ((String, CGSize, CGFloat, Bool) -> Void)? { get set }
}
