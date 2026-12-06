import Foundation

struct WidgetState: Codable, Equatable {
    var online = false
    var level = 0
    var configured = false
    var delayedEnabled = false
    var updated = Date.distantPast
}
struct WidgetRequest: Codable { let id: UUID; let action: String; let created: Date }
struct WidgetResponse: Codable { let error: String? }

enum WidgetBridge {
    static let group = "YLAH9S8V4W.com.kam.ledbar"
    static var directory: URL? {
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        let dir = root.appendingPathComponent("LedBarWidget", isDirectory: true)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); return dir } catch { return nil }
    }
    static func read<T: Decodable>(_ type: T.Type, file: String) -> T? {
        guard let url = directory?.appendingPathComponent(file), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func write<T: Encodable>(_ value: T, file: String) throws {
        guard let url = directory?.appendingPathComponent(file) else { throw BridgeError.unavailable }
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
    static func remove(_ file: String) { if let url = directory?.appendingPathComponent(file) { try? FileManager.default.removeItem(at: url) } }
    enum BridgeError: LocalizedError {
        case unavailable
        var errorDescription: String? { "Нет доступа к данным LedBar. Проверьте подпись приложения." }
    }
}
