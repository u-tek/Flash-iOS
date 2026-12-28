#if canImport(CoreAI)
import Darwin
import Foundation
import os

/// What the engine asks about the phone.
enum PlatformDevice {
    static let osPlatformName = "iOS"
    static var cpuBrandString: String { text("machdep.cpu.brand_string") }
    static var hwModelString: String { text("hw.machine") }

    private static func text(_ key: String) -> String {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return "" }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum PlatformMemory {
    /// Decimal MB the app may still use.
    static func availableMemoryMB() -> Double {
        #if os(iOS)
        Double(os_proc_available_memory()) / 1e6
        #else
        0
        #endif
    }
}

struct SamplingParams: Sendable {
    /// 0: always the likeliest word.
    var temperature: Float = 0
    var topP: Float = 1
    var topK: Int32 = 0
    var seed: UInt64 = 0
}

enum CoreAICacheGuard {
    static let noCacheMutations = false
}

enum CoreAIDebugLog {
    static func log(_ component: String, _ message: String) { ForgeHooks.log("\(message)") }
}
#endif
