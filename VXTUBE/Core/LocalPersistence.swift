import Foundation

struct LocalPersistence {
    static func data<T: Encodable>(forKey key: String, value: T) {
        guard let data = try? JSONEncoder.app.encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func load<T: Decodable>(_ type: T.Type, forKey key: String, default defaultValue: T) -> T {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder.app.decode(type, from: data) else { return defaultValue }
        return value
    }

    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var cachesDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
}

extension JSONEncoder {
    static var app: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var app: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

actor TTLCache<Value: Sendable> {
    private struct Entry: Sendable { let value: Value; let expiresAt: Date }
    private var entries: [String: Entry] = [:]
    private var pending: [String: Task<Value, Error>] = [:]
    private let ttl: TimeInterval
    private let limit: Int

    init(ttl: TimeInterval = 8 * 60, limit: Int = 128) {
        self.ttl = ttl; self.limit = limit
    }

    func value(for key: String, loader: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let cached = entries[key], cached.expiresAt > Date() { return cached.value }
        if let task = pending[key] { return try await task.value }
        let task = Task { try await loader() }
        pending[key] = task
        do {
            let result = try await task.value
            entries[key] = Entry(value: result, expiresAt: Date().addingTimeInterval(ttl))
            pending[key] = nil
            if entries.count > limit, let oldest = entries.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
                entries[oldest] = nil
            }
            return result
        } catch {
            pending[key] = nil
            throw error
        }
    }

    func removeAll() { entries.removeAll(); pending.values.forEach { $0.cancel() }; pending.removeAll() }
}

struct OfflineCache<Value: Codable> {
    private let folder: URL
    init(folderName: String) {
        folder = LocalPersistence.cachesDirectory.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    func read(_ key: String, as type: Value.Type = Value.self) -> Value? {
        let url = folder.appendingPathComponent(Self.fileName(key))
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.app.decode(Value.self, from: data)
    }
    func write(_ value: Value, key: String) {
        let url = folder.appendingPathComponent(Self.fileName(key))
        guard let data = try? JSONEncoder.app.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
    private static func fileName(_ value: String) -> String {
        let bytes = Data(value.utf8)
        let hash = bytes.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return String(hash, radix: 16) + ".json"
    }
}
