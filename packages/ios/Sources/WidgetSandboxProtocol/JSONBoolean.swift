import Foundation

public extension NSNumber {
    /// Whether the number came from JSON's `true` or `false`.
    var isJSONBoolean: Bool {
        #if canImport(Darwin)
        return CFGetTypeID(self) == CFBooleanGetTypeID()
        #else
        return String(cString: objCType) == "c"
        #endif
    }
}
