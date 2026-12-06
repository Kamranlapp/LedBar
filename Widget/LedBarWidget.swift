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
        let needsConnection = action.hasPrefix("level|") || ["cinema", "off", "up", "down"].contains(action)
        if needsConnection {
            guard state.online, state.configured, Date().timeIntervalSince(state.updated) < 15 else { throw ActionError.offline }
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
                    Button(intent: LedAction("check")) { Image(systemName: "checkmark").foregroundStyle(.white) }
                    Button(intent: LedAction("settings")) { Image(systemName: "gearshape").foregroundStyle(.white) }
                    Button(intent: LedAction("power")) { Image(systemName: "power").foregroundStyle(.white) }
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
        VStack(spacing: 7) {
            GeometryReader { proxy in
                let trackWidth = max(0, proxy.size.width * 0.78)
                let width = max(0, trackWidth - 12)
                let knobX = 6 + width * fraction
                ZStack {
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
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12)).frame(height: 7)
                        Capsule().fill(LinearGradient(colors: [Color(red: 1, green: 0.84, blue: 0.39), accent], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(0, width * fraction), height: 7)
                        HStack(spacing: 0) {
                            ForEach(0..<13, id: \.self) { index in
                                Circle()
                                    .fill(.white.opacity(CGFloat(index) / 12 <= fraction ? 0.72 : 0.22))
                                    .frame(width: 2, height: 2)
                                if index < 12 { Spacer(minLength: 0) }
                            }
                        }
                        .frame(width: width)
                        Capsule()
                            .fill(.white)
                            .frame(width: trackWidth + 12, height: 36)
                            .overlay {
                                Text(name)
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(Color.black.opacity(0.82))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.65)
                                    .padding(.horizontal, 3)
                            }
                            .shadow(color: accent.opacity(0.24), radius: 4)
                            .position(x: knobX, y: proxy.size.height / 2)
                    }
                }
                    .allowsHitTesting(false)
                    .frame(width: trackWidth)
                    .frame(maxHeight: .infinity)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 228)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ModePreview: View {
    private let modes = ["Кино", "Чтение", "Вкл", "Выкл"]

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("LedBar").font(.headline.weight(.bold))
                Spacer()
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(Color.green)
            }
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(modes, id: \.self) { mode in
                    Text(mode)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct LedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LedBarWidget", provider: LedProvider()) { entry in LedView(entry: entry) }
        .configurationDisplayName("LedBar · Яркость")
        .description("Макет панели с четырьмя уровнями яркости")
        .supportedFamilies([.systemMedium])
    }
}

struct LedModesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LedBarModesWidget", provider: LedProvider()) { _ in
            ModePreview()
        }
        .configurationDisplayName("LedBar · Режимы")
        .description("Макет панели с четырьмя режимами")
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
        LedModesWidget()
        if #available(macOS 26.0, *) { CinemaControl(); OffControl(); UpControl(); DownControl() }
    }
}
