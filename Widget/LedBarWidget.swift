import SwiftUI
import WidgetKit
import AppIntents

struct LedEntry: TimelineEntry { let date: Date; let state: WidgetState }
struct LedProvider: TimelineProvider {
    func entry() -> LedEntry { LedEntry(date: .now, state: WidgetBridge.read(WidgetState.self, file: "state.json") ?? WidgetState()) }
    func placeholder(in context: Context) -> LedEntry { LedEntry(date: .now, state: WidgetState(online: true, level: 6, configured: true)) }
    func getSnapshot(in context: Context, completion: @escaping (LedEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LedEntry>) -> Void) { completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(60)))) }
}
struct LedAction: AppIntent {
    static let title: LocalizedStringResource = "LedBar"
    @Parameter(title: "Действие") var action: String
    init() { action = "" }
    init(_ action: String) { self.action = action }
    func perform() async throws -> some IntentResult {
        let state = WidgetBridge.read(WidgetState.self, file: "state.json") ?? WidgetState()
        guard state.online, state.configured, Date().timeIntervalSince(state.updated) < 15 else { throw ActionError.offline }
        if action == "off", !state.delayedEnabled { throw ActionError.delayed }
        let id = UUID()
        let request = "request-\(id.uuidString).json", response = "response-\(id.uuidString).json"
        try WidgetBridge.write(WidgetRequest(id: id, action: action, created: Date()), file: request)
        defer { WidgetBridge.remove(request); WidgetBridge.remove(response) }
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            if let result = WidgetBridge.read(WidgetResponse.self, file: response) {
                if let error = result.error { throw ActionError.failed(error) }
                return .result()
            }
        }
        throw ActionError.timeout
    }
    enum ActionError: LocalizedError {
        case offline, delayed, timeout, failed(String)
        var errorDescription: String? {
            switch self { case .offline: return "Откройте LedBar и подключитесь к брокеру."; case .delayed: return "Включите отложенную отправку EMQX в настройках LedBar."; case .timeout: return "LedBar не ответил."; case .failed(let message): return message }
        }
    }
}
struct LedView: View {
    let entry: LedEntry
    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 8) {
                Button(intent: LedAction("cinema")) { Label("Кино", systemImage: "film").font(.caption).frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.bordered)
                Button(intent: LedAction("off")) { VStack(spacing: 0) { Text("Выкл"); Text("через 5 мин").font(.caption2) }.font(.caption).frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.bordered)
            }.frame(maxWidth: .infinity)
            VStack(spacing: 4) {
                Button(intent: LedAction("up")) { Image(systemName: "plus") }.buttonStyle(.bordered)
                Text("\(entry.state.level) / 12").font(.caption.monospacedDigit())
                Button(intent: LedAction("down")) { Image(systemName: "minus") }.buttonStyle(.bordered)
            }.frame(maxWidth: .infinity)
        }
        .disabled(!entry.state.online || !entry.state.configured || Date().timeIntervalSince(entry.state.updated) > 15)
        .overlay(alignment: .bottom) { if !entry.state.online { Text("Нет подключения").font(.caption2).foregroundStyle(.secondary).offset(y: 15) } }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}
struct LedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LedBarWidget", provider: LedProvider()) { LedView(entry: $0) }
            .configurationDisplayName("LedBar").description("Управление подсветкой").supportedFamilies([.systemSmall])
    }
}
@available(macOS 26.0, *) struct CinemaControl: ControlWidget {
    var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "com.kam.ledbar.cinema") { ControlWidgetButton(action: LedAction("cinema")) { Label("Кино", systemImage: "film") } }.displayName("Кино").description("Режим кино") }
}
@available(macOS 26.0, *) struct OffControl: ControlWidget {
    var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "com.kam.ledbar.off") { ControlWidgetButton(action: LedAction("off")) { Label("Выкл через 5 минут", systemImage: "timer") } }.displayName("Выкл через 5 минут").description("Отложенное выключение") }
}
@available(macOS 26.0, *) struct UpControl: ControlWidget {
    var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "com.kam.ledbar.up") { ControlWidgetButton(action: LedAction("up")) { Label("Ярче", systemImage: "plus") } }.displayName("Ярче").description("Увеличить яркость") }
}
@available(macOS 26.0, *) struct DownControl: ControlWidget {
    var body: some ControlWidgetConfiguration { StaticControlConfiguration(kind: "com.kam.ledbar.down") { ControlWidgetButton(action: LedAction("down")) { Label("Темнее", systemImage: "minus") } }.displayName("Темнее").description("Уменьшить яркость") }
}
@main struct LedBundle: WidgetBundle {
    @WidgetBundleBuilder var body: some Widget {
        LedWidget()
        if #available(macOS 26.0, *) { CinemaControl(); OffControl(); UpControl(); DownControl() }
    }
}
