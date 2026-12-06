import Foundation
import WidgetKit
import AppKit

@MainActor
final class WidgetHost {
    private let mqtt: MQTT
    private let sync: ConfigurationSync
    private var timer: Timer?
    private var lastVisual: WidgetState?
    private var processing = Set<UUID>()
    private let offID = UUID(uuidString: "C648E6C7-41A7-490D-A8A6-ED7F49E3EB91")!

    init(mqtt: MQTT, sync: ConfigurationSync) { self.mqtt = mqtt; self.sync = sync }
    func start() {
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    private func tick() {
        let config = sync.config
        let strips = config.strips
        let topics = strips.compactMap { strip in config.topics.first { $0.id == strip.topic && $0.isValid }?.path }
        let level = strips.isEmpty ? 0 : Int((Double(strips.reduce(0) { $0 + (mqtt.levels[$1.id] ?? 12) }) / Double(strips.count)).rounded())
        let delayed = config.broker.delayedPublishEnabled ?? (config.broker.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "broker.emqx.io")
        var state = WidgetState(online: mqtt.status == .online, level: level, configured: !strips.isEmpty && topics.count == strips.count, delayedEnabled: delayed, stripNames: strips.map(\.name), stripIDs: strips.map { $0.id.uuidString }, stripLevels: strips.map { mqtt.levels[$0.id] ?? 12 }, updated: Date())
        try? WidgetBridge.write(state, file: "state.json")
        state.updated = .distantPast
        if lastVisual != state {
            lastVisual = state
            WidgetCenter.shared.reloadTimelines(ofKind: "LedBarWidget")
        }
        guard let directory = WidgetBridge.directory, let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for file in files where file.hasPrefix("request-") && file.hasSuffix(".json") {
            guard let request = WidgetBridge.read(WidgetRequest.self, file: file), file == "request-\(request.id.uuidString).json" else { WidgetBridge.remove(file); continue }
            guard Date().timeIntervalSince(request.created) < 8, Date().timeIntervalSince(request.created) > -2 else { WidgetBridge.remove(file); continue }
            guard !processing.contains(request.id) else { continue }
            processing.insert(request.id)
            WidgetBridge.remove(file)
            Task { [weak self] in
                guard let self else { return }
                let error = await self.perform(request.action)
                try? WidgetBridge.write(WidgetResponse(error: error), file: "response-\(request.id.uuidString).json")
                self.processing.remove(request.id)
                if request.action == "power" {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }
    private func perform(_ action: String) async -> String? {
        let config = sync.config
        let topics = config.strips.compactMap { strip in config.topics.first { $0.id == strip.topic && $0.isValid }?.path }
        if action.hasPrefix("level|") {
            let parts = action.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 3, let level = Int(parts[2]), (0...12).contains(level) else { return "Некорректный уровень яркости." }
            if parts[1] == "all" {
                guard !topics.isEmpty, topics.count == config.strips.count else { return "Проверьте настройки топиков LedBar." }
                for topic in Set(topics) where !mqtt.publish(topic: topic, payload: String(level)) { return "Не удалось отправить яркость." }
                return nil
            }
            guard let id = UUID(uuidString: String(parts[1])), let strip = config.strips.first(where: { $0.id == id }),
                  let topic = config.topics.first(where: { $0.id == strip.topic && $0.isValid })?.path else { return "Для этой ленты не настроен топик." }
            return mqtt.publish(topic: topic, payload: String(level)) ? nil : "Не удалось отправить яркость."
        }
        switch action {
        case "check":
            mqtt.checkConnection()
            return nil
        case "settings":
            NSApp.activate(ignoringOtherApps: true)
            NSApp.sendAction(NSSelectorFromString("showSettingsWindow:"), to: nil, from: nil)
            return nil
        case "power":
            return nil
        default:
            break
        }
        guard mqtt.status == .online, !topics.isEmpty, topics.count == config.strips.count else { return "Нет подключения или не настроены топики лент." }
        switch action {
        case "cinema":
            let values = ["scrn": "0", "wall": "1", "sofa": "2"]
            guard Set(values.keys).isSubset(of: Set(topics)) else { return "Для режима кино нужны топики scrn, wall и sofa." }
            for (topic, value) in values { guard mqtt.publish(topic: topic, payload: value) else { return "Не удалось отправить команду." } }
        case "up", "down":
            let average = Int((Double(config.strips.reduce(0) { $0 + (mqtt.levels[$1.id] ?? 12) }) / Double(config.strips.count)).rounded())
            let value = String(min(12, max(0, average + (action == "up" ? 1 : -1))))
            for topic in Set(topics) { guard mqtt.publish(topic: topic, payload: value) else { return "Не удалось изменить яркость." } }
        case "off":
            let enabled = config.broker.delayedPublishEnabled ?? (config.broker.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "broker.emqx.io")
            guard enabled, !mqtt.isScheduling else { return "Отложенная отправка недоступна или уже выполняется." }
            mqtt.scheduleInFiveMinutes(commandID: offID, messages: Set(topics).map { (topic: $0, payload: "0") })
            for _ in 0..<55 {
                try? await Task.sleep(for: .milliseconds(100))
                if let deadline = mqtt.scheduleDeadlines[offID], deadline.timeIntervalSinceNow > 290 { return nil }
                if !mqtt.isScheduling { return "Брокер не подтвердил отложенное выключение." }
            }
            return "Брокер не подтвердил отложенное выключение."
        default: return "Неизвестная команда."
        }
        return nil
    }
}
