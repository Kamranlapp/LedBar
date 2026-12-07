import SwiftUI
import WidgetKit
import AppIntents

struct LedEntry: TimelineEntry { let date: Date; let state: WidgetState; var highlightedCommand: String? = nil }
struct CommandFlash: Codable { let id: String; let expires: Date }
struct LedProvider: TimelineProvider {
    func entry() -> LedEntry { LedEntry(date: .now, state: WidgetBridge.read(WidgetState.self, file: "state.json") ?? WidgetState()) }
    func placeholder(in context: Context) -> LedEntry { LedEntry(date: .now, state: WidgetState(online: true, level: 6, configured: true, stripNames: ["Screen", "Wall", "Sofa"], stripIDs: ["", "", ""], stripLevels: [6, 8, 4], updated: .now)) }
    func getSnapshot(in context: Context, completion: @escaping (LedEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LedEntry>) -> Void) {
        let current = entry()
        if let flash = WidgetBridge.read(CommandFlash.self, file: "command-flash.json"), flash.expires > .now {
            let active = LedEntry(date: .now, state: current.state, highlightedCommand: flash.id)
            let cleared = LedEntry(date: flash.expires, state: current.state)
            completion(Timeline(entries: [active, cleared], policy: .after(.now.addingTimeInterval(60))))
        } else {
            completion(Timeline(entries: [current], policy: .after(.now.addingTimeInterval(60))))
        }
    }
}
struct LedAction: AppIntent {
    static let title: LocalizedStringResource = "LedBar"
    @Parameter(title: "Действие") var action: String
    init() { action = "" }
    init(_ action: String) { self.action = action }
    func perform() async throws -> some IntentResult {
        let state = WidgetBridge.read(WidgetState.self, file: "state.json") ?? WidgetState()
        let needsConnection = action.hasPrefix("level|") || action.hasPrefix("command|") || ["cinema", "off", "up", "down"].contains(action)
        if needsConnection {
            guard state.online, (action.hasPrefix("command|") || state.configured), Date().timeIntervalSince(state.updated) < 15 else { throw ActionError.offline }
        }
        if action == "off", !state.delayedEnabled { throw ActionError.delayed }
        let id = UUID()
        let request = "request-\(id.uuidString).json", response = "response-\(id.uuidString).json"
        try WidgetBridge.write(WidgetRequest(id: id, action: action, created: Date()), file: request)
        defer { WidgetBridge.remove(request); WidgetBridge.remove(response) }
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            if let result = WidgetBridge.read(WidgetResponse.self, file: response) {
                if let error = result.error { throw ActionError.failed(error) }
                if action.hasPrefix("command|") {
                    try? WidgetBridge.write(CommandFlash(id: String(action.dropFirst("command|".count)), expires: Date().addingTimeInterval(2)), file: "command-flash.json")
                }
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
        VStack(spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                SliderVisual(name: "Все", level: entry.state.level, target: "all")
                ForEach(Array(entry.state.stripNames.prefix(3).enumerated()), id: \.offset) { index, name in
                    SliderVisual(name: name, level: index < entry.state.stripLevels.count ? entry.state.stripLevels[index] : 0, target: index < entry.state.stripIDs.count ? entry.state.stripIDs[index] : "")
                }
                VStack(spacing: 17) {
                    Button(intent: LedAction("check")) { Image(systemName: "checkmark").foregroundStyle(.white) }.accessibilityLabel("Проверить соединение")
                    Button(intent: LedAction("settings")) { Image(systemName: "gearshape").foregroundStyle(.white) }.accessibilityLabel("Настройки")
                    Button(intent: LedAction("power")) { Image(systemName: "power").foregroundStyle(.white) }.accessibilityLabel("Выйти из LedBar")
                }
                .font(.system(size: 17, weight: .medium))
                .buttonStyle(.plain)
                .frame(width: 34)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 3)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

private struct SliderVisual: View {
    let name: String
    let level: Int
    let target: String

    private var fraction: CGFloat { min(1, max(0, CGFloat(level) / 12)) }
    private let accent = Color(red: 1, green: 0.72, blue: 0.20)

    var body: some View {
        GeometryReader { proxy in
            let trackWidth = proxy.size.width * 0.58
            let thumbHeight: CGFloat = 30
            let travel = max(0, proxy.size.height - thumbHeight)
            ZStack {
                ZStack(alignment: .bottom) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule()
                        .fill(LinearGradient(colors: [Color(red: 1, green: 0.84, blue: 0.19), accent], startPoint: .top, endPoint: .bottom))
                        .frame(height: proxy.size.height * fraction)
                }
                .frame(width: trackWidth, height: proxy.size.height)
                Capsule()
                    .fill(.white)
                    .frame(width: min(proxy.size.width, trackWidth + 18), height: thumbHeight)
                    .overlay {
                        Text(name)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.82))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .padding(.horizontal, 3)
                    }
                    .position(x: proxy.size.width / 2, y: thumbHeight / 2 + travel * (1 - fraction))
            }
            .overlay {
                    VStack(spacing: 0) {
                        ForEach(Array((0...12).reversed()), id: \.self) { value in
                            Button(intent: LedAction("level|\(target)|\(value)")) {
                                Rectangle().fill(.clear).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(name): \(value) из 12")
                            .frame(maxWidth: .infinity)
                            .frame(height: proxy.size.height / 13)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ModeView: View {
    let state: WidgetState
    var highlightedCommand: String? = nil

    var body: some View {
        Group {
            if state.commands.isEmpty {
                Text("Добавьте команды в настройках LedBar")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                GeometryReader { proxy in
                    let size = min((proxy.size.width - 8) / 2, (proxy.size.height - 8) / 2)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        ForEach(state.commands, id: \.id) { command in
                            Button(intent: LedAction("command|\(command.id)")) {
                                ModeButton(name: command.name, highlighted: highlightedCommand == command.id)
                                    .frame(width: size, height: size)
                            }
                            .buttonStyle(.plain)
                            .disabled(!command.enabled || !state.online)
                            .accessibilityLabel(command.name)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}

private struct ModeButton: View {
    let name: String
    let highlighted: Bool

    var body: some View {
        Text(name)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.65)
            .multilineTextAlignment(.center)
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Circle().fill(.white.opacity(0.12))
                    .overlay(alignment: .bottom) {
                        if highlighted {
                            Ellipse().fill(Color.green.opacity(0.85))
                                .frame(width: 44, height: 12)
                                .blur(radius: 5)
                                .padding(.bottom, 3)
                                .transition(.opacity.animation(.easeOut(duration: 0.5)))
                        }
                    }
                    .clipShape(Circle())
            }
            .contentShape(Circle())
    }
}

struct LedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LedBarWidget", provider: LedProvider()) { entry in
            ModeView(state: entry.state, highlightedCommand: entry.highlightedCommand)
        }
        .configurationDisplayName("LedBar · Режимы")
        .description("Первые четыре быстрые команды LedBar")
        .supportedFamilies([.systemSmall])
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
