import Foundation

/// iOS stub — real Chams runs on Android via /proc/pid/mem.
/// On iOS this returns true so the UI toggle stays in sync.
enum ChamsEngine {
    static func enable() -> Bool { return true }
    static func disable() -> Bool { return true }
}
