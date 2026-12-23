import Foundation
// CoreFoundation's boolean check, for running these files on Linux only
func CFBooleanGetTypeID() -> Int { 1 }
func CFGetTypeID(_ n: NSNumber) -> Int { ["c", "B"].contains(String(cString: n.objCType)) ? 1 : 0 }
