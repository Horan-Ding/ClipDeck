// Fixed-fixture, local-file protocol for the remote paste latency benchmark.
import Foundation

struct PasteLatencyCommand: Codable {
    let run: String
    let index: Int
    let kind: String
    let fixture: String
}

struct PasteLatencyReady: Codable {
    let index: Int
    let fixture: String
    let pid: Int32
}

struct PasteLatencyObservation: Codable {
    let index: Int
    let fixture: String
    let observedUptimeNanoseconds: UInt64
    let expectedContentReceived: Bool
    let textLength: Int
    let attachmentCount: Int
}

struct PasteLatencyHeartbeat: Codable {
    let index: Int
    let fixture: String
    let uptimeNanoseconds: UInt64
    let empty: Bool
}

enum PasteLatencyFiles {
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    static func write<T: Encodable>(_ value: T, in directory: URL, name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    static func read<T: Decodable>(_ type: T.Type, in directory: URL, name: String) -> T? {
        let file = directory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: file), data.count <= 64 * 1_024 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func option(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
}
