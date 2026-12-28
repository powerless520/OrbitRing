#if canImport(OrbitCore)
import Foundation
import OrbitCore

/// The host owns both buffers for the duration of this synchronous call.
enum CoreConfig {
    enum Operation: UInt32 {
        case importMac = 2, exportPortable, uniqueName, readPlugin, encodePlugin, planCommand
        case readScene = 8, encodeScene, sceneName
        case matches = 11, deliver, failurePolicy, parallelEnd
    }

    // Probe the workflow limits as well as the new decisions before reading user data.
    static var supportsAutomation: Bool {
        let state = OrbitWorkflow(count: 32, index: 3, phase: 0, waited_ms: 90_000)
        let next = orbit_v1_workflow(state, 0, 3, 30_000)
        return next.phase == 2 && next.waited_ms == 120_000 &&
            (try? decision(.matches, [2, false, "", ""])) == 1 &&
            (try? decision(.deliver, [1, 1])) == 0 &&
            (try? decision(.failurePolicy, [3, 0])) == 2 &&
            (try? decision(.parallelEnd, [2, false, 32])) == 31
    }

    static func decision(_ op: Operation, _ args: [Any]) throws -> Int {
        let bytes = try transform(op, JSONSerialization.data(withJSONObject: args))
        guard let n = Int(String(decoding: bytes, as: UTF8.self)) else { throw PluginManifest.Issue.step }
        return n
    }

    static let supportsScenes = GestureEngine.rust &&
        (try? transform(.sceneName, Data(#"["A","a"]"#.utf8))) == Data("A (2)".utf8)

    static func transform(_ operation: Operation, _ bytes: Data, validateOnly: Bool = false) throws -> Data {
        let scene = operation == .readScene || operation == .encodeScene || operation == .sceneName
        let plugin: Bool
        let capacity: Int
        switch operation {
        case .matches, .deliver, .failurePolicy, .parallelEnd: capacity = 2; plugin = false
        case .uniqueName, .sceneName: capacity = 512; plugin = false
        case .readScene, .encodeScene: capacity = PluginManifest.limit; plugin = false
        case .importMac, .exportPortable: capacity = ProfileArchive.limit; plugin = false
        case .readPlugin, .encodePlugin, .planCommand: capacity = PluginManifest.limit; plugin = true
        }
        if bytes.count > 4 * 1024 * 1024 {
            if scene { throw SceneRecipe.Issue.size }
            if plugin { throw PluginManifest.Issue.size }
            throw ProfileArchive.Issue.tooLarge
        }
        // Saving settings may validate many scenes. A zero capacity only asks for the length.
        var result = Data(count: validateOnly ? 0 : capacity)
        let length = bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            result.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
                orbit_v1_config(operation.rawValue, source.bindMemory(to: UInt8.self).baseAddress,
                                UInt32(source.count), destination.bindMemory(to: UInt8.self).baseAddress,
                                UInt32(destination.count))
            }
        }
        guard length > 0, Int(length) <= capacity else {
            if scene {
                switch length {
                case -3: throw SceneRecipe.Issue.size
                case -20: throw SceneRecipe.Issue.name
                case -21: throw SceneRecipe.Issue.text
                case -22: throw SceneRecipe.Issue.steps
                case -23: throw SceneRecipe.Issue.wait
                case -62 ... -31: throw SceneRecipe.Issue.step(-30 - Int(length))
                default: throw SceneRecipe.Issue.format
                }
            }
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
        if !validateOnly { result.count = Int(length) }
        return result
    }
}
#endif
