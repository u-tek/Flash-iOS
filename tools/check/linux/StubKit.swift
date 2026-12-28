import Foundation
public protocol StubHash { init(); mutating func update(data: Data); func finalize() -> [UInt8]; static func hash(data: Data) -> [UInt8] }
public struct SHA256: StubHash { public init() {}; public mutating func update(data: Data) {}; public func finalize() -> [UInt8] { [] }; public static func hash(data: Data) -> [UInt8] { [] } }
public enum Insecure { public struct SHA1: StubHash { public init() {}; public mutating func update(data: Data) {}; public func finalize() -> [UInt8] { [] }; public static func hash(data: Data) -> [UInt8] { [] } } }
