#if canImport(OrbitCore)
import Foundation
import OrbitCore

/// The host owns both buffers for the duration of this synchronous call.
enum CoreConfig {
    enum Operation: UInt32 {
        case importMac = 2, exportPortable, uniqueName, readPlugin, encodePlugin, planCommand
    }

    static func transform(_ operation: Operation, _ bytes: Data) throws -> Data {
        let plugin: Bool
        let capacity: Int
        switch operation {
        case .uniqueName: capacity = 512; plugin = false
        case .importMac, .exportPortable: capacity = ProfileArchive.limit; plugin = false
        case .readPlugin, .encodePlugin, .planCommand: capacity = PluginManifest.limit; plugin = true
        }
        if bytes.count > 4 * 1024 * 1024 {
            if plugin { throw PluginManifest.Issue.size }
            throw ProfileArchive.Issue.tooLarge
        }
        var result = Data(count: capacity)
        let length = bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            result.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
                orbit_v1_config(operation.rawValue, source.bindMemory(to: UInt8.self).baseAddress,
                                UInt32(source.count), destination.bindMemory(to: UInt8.self).baseAddress,
                                UInt32(destination.count))
            }
        }
        guard length > 0, Int(length) <= capacity else {
            if plugin {
                switch length {
                case -3: throw PluginManifest.Issue.size
                case -10: throw PluginManifest.Issue.metadata
                case -11: throw PluginManifest.Issue.command
                case -12: throw PluginManifest.Issue.step
                case -13: throw PluginManifest.Issue.duration
                case -14: throw PluginManifest.Issue.unavailable
                default: throw PluginManifest.Issue.malformed
                }
            }
            if length == -2 { throw ProfileArchive.Issue.unsupported }
            if length == -3 { throw ProfileArchive.Issue.tooLarge }
            throw ProfileArchive.Issue.invalid
        }
        result.count = Int(length)
        return result
    }
}
#endif
