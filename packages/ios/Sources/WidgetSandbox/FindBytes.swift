import Foundation

/// Where `needle` first lies in `haystack`, like C's `memmem`, which Windows does not have. Looks at no byte outside
/// the two ranges and allocates nothing; an empty needle is found at the start.
func findBytes(_ haystack: UnsafeRawPointer, _ count: Int, _ needle: UnsafeRawPointer, _ length: Int) -> UnsafeRawPointer? {
    #if os(Windows)
    return scanBytes(haystack, count, needle, length)
    #else
    return memmem(haystack, count, needle, length).map { UnsafeRawPointer($0) }
    #endif
}

/// The search of `findBytes` on its own (compiled everywhere so that the tests check it on every system).
func scanBytes(_ haystack: UnsafeRawPointer, _ count: Int, _ needle: UnsafeRawPointer, _ length: Int) -> UnsafeRawPointer? {
    guard length > 0 else { return haystack }
    guard count >= length else { return nil }
    let first = Int32(needle.load(as: UInt8.self))
    var start = haystack, left = count - length + 1
    while left > 0, let found = memchr(start, first, left) {
        let hit = UnsafeRawPointer(found)
        if memcmp(hit, needle, length) == 0 { return hit }
        left -= hit - start + 1
        start = hit + 1
    }
    return nil
}
