import Foundation

struct WidgetCommand: Codable, Equatable {
    var id: String
    var name: String
    var enabled: Bool
}

struct WidgetState: Codable, Equatable {
    var online = false
    var level = 0
    var configured = false
    var delayedEnabled = false
    var stripNames: [String] = []
    var stripIDs: [String] = []
    var stripLevels: [Int] = []
    var commands: [WidgetCommand] = []
    var updated = Date.distantPast

    private enum CodingKeys: String, CodingKey {
        case online, level, configured, delayedEnabled, stripNames, stripIDs, stripLevels, commands, updated
    }

    init(online: Bool = false, level: Int = 0, configured: Bool = false, delayedEnabled: Bool = false,
         stripNames: [String] = [], stripIDs: [String] = [], stripLevels: [Int] = [], commands: [WidgetCommand] = [], updated: Date = .distantPast) {
        self.online = online
        self.level = level
        self.configured = configured
        self.delayedEnabled = delayedEnabled
        self.stripNames = stripNames
        self.stripIDs = stripIDs
        self.stripLevels = stripLevels
        self.commands = commands
        self.updated = updated
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        online = try values.decodeIfPresent(Bool.self, forKey: .online) ?? false
        level = try values.decodeIfPresent(Int.self, forKey: .level) ?? 0
        configured = try values.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        delayedEnabled = try values.decodeIfPresent(Bool.self, forKey: .delayedEnabled) ?? false
        stripNames = try values.decodeIfPresent([String].self, forKey: .stripNames) ?? []
        stripIDs = try values.decodeIfPresent([String].self, forKey: .stripIDs) ?? []
        stripLevels = try values.decodeIfPresent([Int].self, forKey: .stripLevels) ?? []
        commands = try values.decodeIfPresent([WidgetCommand].self, forKey: .commands) ?? []
        updated = try values.decodeIfPresent(Date.self, forKey: .updated) ?? .distantPast
    }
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
