import SwiftUI

@main
struct LedBarApp: App {
    @NSApplicationDelegateAdaptor(LedBarDelegate.self) private var delegate
    private var mqtt: MQTT { delegate.mqtt }


    var body: some Scene {
        MenuBarExtra("LedBar", systemImage: "lightbulb.led") {
            SyncedControls(sync: delegate.sync, mqtt: mqtt)
                .background(MenuWindowAnimation())
        }
        .menuBarExtraStyle(.window)

        Settings {
            SyncedPreferences(sync: delegate.sync, mqtt: mqtt)
        }

        Window("Предпросмотр виджета", id: "widget-preview") {
            WidgetPreviewWindow(sync: delegate.sync, mqtt: mqtt)
        }
    }
}

private struct SyncedControls: View {
    @ObservedObject var sync: ConfigurationSync
    let mqtt: MQTT

    var body: some View {
        Controls(config: sync.config, mqtt: mqtt)
    }
}

private struct SyncedPreferences: View {
    @ObservedObject var sync: ConfigurationSync
    let mqtt: MQTT

    var body: some View {
        Preferences(config: Binding(get: { sync.config }, set: sync.update), mqtt: mqtt, sync: sync)
    }
}

private struct MenuWindowAnimation: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> WindowView { WindowView() }

    func updateNSView(_ view: WindowView, context: Context) {
        view.behavior = reduceMotion ? .none : .utilityWindow
    }

    final class WindowView: NSView {
        var behavior: NSWindow.AnimationBehavior = .utilityWindow {
            didSet { window?.animationBehavior = behavior }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.animationBehavior = behavior
        }
    }
}

@MainActor
final class LedBarDelegate: NSObject, NSApplicationDelegate {
    let mqtt = MQTT()
    let sync = ConfigurationSync()
    private var widgetHost: WidgetHost?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var broker = sync.config.broker
        PasswordStore.migrateLegacy(for: broker)
        mqtt.trackBrightness(in: sync.config)
        if !broker.host.isEmpty { mqtt.connect(broker, password: PasswordStore.read(for: broker)) }
        sync.onChange = { [weak self] config, remote in
            guard let self else { return }
            self.mqtt.trackBrightness(in: config)
            if broker != config.broker {
                self.mqtt.connect(config.broker, password: PasswordStore.read(for: config.broker))
            }
            broker = config.broker
        }
        sync.start()
        let host = WidgetHost(mqtt: mqtt, sync: sync)
        widgetHost = host
        host.start()
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification] {
            notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.mqtt.resumeAfterWake() }
            }
        }
    }
}

struct Controls: View {
    let config: Configuration
    @ObservedObject var mqtt: MQTT
    private var levels: [UUID: Int] { mqtt.levels }

    @GestureState private var masterPreview: CGFloat?

    private var masterLevel: Int {
        let total = config.strips.reduce(0) { $0 + (levels[$1.id] ?? 12) }
        return Int((Double(total) / Double(max(1, config.strips.count))).rounded())
    }

    private func topic(for strip: Strip) -> Topic? {
        config.topics.first { $0.id == strip.topic && $0.isValid }
    }

    private var delayedPublishEnabled: Bool {
        config.broker.delayedPublishEnabled ??
            (config.broker.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "broker.emqx.io")
    }

    private func setLevel(_ level: Int, for strips: [Strip]) {
        for strip in strips {
            guard let topic = topic(for: strip) else { continue }
            mqtt.publish(topic: topic.path, payload: String(level))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("LedBar").font(.headline)
                Spacer()
                HStack(spacing: 9) {
                    ConnectionStatus(mqtt: mqtt) {
                        mqtt.checkConnection()
                    }
                    .help(mqtt.status == .online ? "Подключён" : "Подключиться")
                    SettingsLink {
                        Label("Настройки", systemImage: "gearshape")
                    }
                    .simultaneousGesture(TapGesture().onEnded { NSApp.activate(ignoringOtherApps: true) })
                    .help("Настройки")
                    Button {
                        NSApp.terminate(nil)
                    } label: {
                        Label("Выйти", systemImage: "power")
                    }
                    .help("Выйти")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 4) {
                    BrightnessControl(level: masterLevel, name: "Все", sharedGesture: $masterPreview) { level in
                        setLevel(level, for: config.strips)
                    }
                    .disabled(mqtt.status != .online || !config.strips.contains { topic(for: $0) != nil })
                }
                .frame(maxWidth: .infinity)
                Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 116).padding(.top, 18)
                ForEach(config.strips) { strip in
                    let topic = topic(for: strip)
                    let saved = levels[strip.id] ?? 12
                    VStack(spacing: 4) {
                        BrightnessControl(level: saved, name: strip.name, linkedPreview: topic == nil ? nil : masterPreview) { level in
                            setLevel(level, for: [strip])
                        }
                        .disabled(topic == nil || mqtt.status != .online)

                        if topic == nil {
                            Text("Без топика").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            if !config.commands.isEmpty {
                Divider().opacity(0.35)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.fixed(1), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(config.commands) { command in
                            if let index = config.commands.firstIndex(where: { $0.id == command.id }), index % 4 == 1 {
                                Color.clear.frame(width: 1, height: 26)
                            }
                            let selected = command.publications.filter { $0.topic != nil && !$0.payload.isEmpty }
                            let messages = selected.compactMap { publication -> (topic: String, payload: String)? in
                                guard let selectedTopic = publication.topic else { return nil }
                                guard let topic = config.topics.first(where: { $0.id == selectedTopic && $0.isValid }),
                                      publication.payload.utf8.count <= 1_048_576 else { return nil }
                                return (topic.path, publication.payload)
                            }
                            let name = command.name.isEmpty ? "Команда" : command.name
                            QuickCommandButton(
                                name: name,
                                commandID: command.id,
                                messages: messages,
                                mqtt: mqtt,
                                delaySeconds: command.delaySeconds,
                                delayedPublishEnabled: delayedPublishEnabled
                            )
                            .opacity(messages.isEmpty || messages.count != selected.count || mqtt.status != .online || (command.delaySeconds > 0 && !delayedPublishEnabled) ? 0.55 : 1)
                            .disabled(messages.isEmpty || messages.count != selected.count || mqtt.status != .online || (command.delaySeconds > 0 && !delayedPublishEnabled))
                        }
                    }
                }
                .frame(height: CGFloat(min((config.commands.count + 3) / 4, 4) * 32 - 6))
            }

        }
        .padding(14)
        .frame(width: 264)
        .background {
            ZStack {
                GlassBackground()
                Color.black.opacity(0.35)
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct GlassBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct WidgetPreviewWindow: View {
    @ObservedObject var sync: ConfigurationSync
    @ObservedObject var mqtt: MQTT

    private var config: Configuration { sync.config }
    private var average: Int {
        guard !config.strips.isEmpty else { return 0 }
        return Int((Double(config.strips.reduce(0) { $0 + (mqtt.levels[$1.id] ?? 12) }) / Double(config.strips.count)).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("LedBar").font(.title2.bold())
                Spacer()
                Label(mqtt.status == .online ? "Подключено" : "Нет связи", systemImage: mqtt.status == .online ? "circle.fill" : "circle.slash")
                    .font(.caption).foregroundStyle(mqtt.status == .online ? .green : .secondary)
            }
            HStack(spacing: 12) {
                PreviewLevelCard(name: "Все", level: average, symbol: "sparkles")
                ForEach(Array(config.strips.prefix(3))) { strip in
                    PreviewLevelCard(name: strip.name, level: mqtt.levels[strip.id] ?? 12, symbol: "lightbulb.led")
                }
            }
            Text("Предпросмотр отображает актуальные уровни. Для изменения яркости используйте ползунки в основном окне LedBar.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(width: 520)
        .background(.regularMaterial)
    }
}

private struct PreviewLevelCard: View {
    let name: String
    let level: Int
    let symbol: String
    private var fraction: CGFloat { min(1, max(0, CGFloat(level) / 12)) }
    private let accent = Color(red: 1, green: 0.72, blue: 0.20)

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(accent)
            GeometryReader { proxy in
                let width = max(0, proxy.size.width - 14)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12)).frame(height: 8)
                    Capsule().fill(LinearGradient(colors: [.yellow, accent], startPoint: .leading, endPoint: .trailing)).frame(width: width * fraction, height: 8)
                    HStack(spacing: 0) {
                        ForEach(0..<13, id: \.self) { index in
                            Circle().fill(.white.opacity(CGFloat(index) / 12 <= fraction ? 0.72 : 0.22)).frame(width: 2, height: 2)
                            if index < 12 { Spacer(minLength: 0) }
                        }
                    }.frame(width: width)
                    Circle().fill(.white).frame(width: 14, height: 14).overlay(Circle().stroke(accent, lineWidth: 2))
                        .position(x: 7 + width * fraction, y: proxy.size.height / 2)
                }.frame(maxHeight: .infinity)
            }.frame(height: 26)
            Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Text("\(Int((fraction * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct QuickCommandButton: View {
    let name: String
    let commandID: UUID
    let messages: [(topic: String, payload: String)]
    @ObservedObject var mqtt: MQTT
    let delaySeconds: Int
    let delayedPublishEnabled: Bool

    var body: some View {
        Button(action: runCommand) {
        Text(name)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 3)
            .frame(width: 38, height: 26)
            .background {
                ZStack {
                    TimelineView(.animation(minimumInterval: 1, paused: false)) { timeline in
                        let remaining = mqtt.scheduleRemainingFraction(for: commandID, at: timeline.date)
                        if remaining > 0 {
                            CountdownBorder()
                                .trim(from: 0, to: remaining)
                                .stroke(Color(red: 0.56, green: 0.16, blue: 0.24).opacity(0.65),
                                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                                .padding(1)
                        }
                    }
                    Capsule().fill(.white.opacity(0.075))
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
            }
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(delaySeconds > 0 ? (delayedPublishEnabled ? "Выполнить через \(delaySeconds) сек." : "Включите отложенную публикацию EMQX в настройках MQTT") : name)
    }

    private func runCommand() {
        if delaySeconds > 0 {
            guard delayedPublishEnabled else { return }
            mqtt.schedule(commandID: commandID, messages: messages, delaySeconds: delaySeconds)
        } else {
            for message in messages {
                mqtt.publish(topic: message.topic, payload: message.payload)
            }
        }
    }
}

private struct CountdownBorder: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(13, rect.height / 2, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + radius),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: rect.maxY),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - radius),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.minY),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        return path
    }
}

struct BrightnessControl: View {
    let level: Int
    let name: String
    var sharedGesture: GestureState<CGFloat?>?
    var linkedPreview: CGFloat?
    let commit: (Int) -> Void
    @GestureState private var preview: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = linkedPreview ?? sharedGesture?.wrappedValue ?? preview ?? CGFloat(level) / 12
        VStack(spacing: 6) {
            Text("\(Int((shown * 100).rounded()))%")
                .font(.system(size: 10, weight: .regular).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: level)
            GeometryReader { geometry in
                let height = geometry.size.height
                ZStack(alignment: .bottom) {
                    Capsule().fill(.white.opacity(0.09))
                    Rectangle()
                        .fill(.linearGradient(colors: [Color(red: 1, green: 0.83, blue: 0.36).opacity(0.7), Color(red: 1, green: 0.67, blue: 0.30).opacity(0.7)], startPoint: .top, endPoint: .bottom))
                        .frame(height: height * shown)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: level)
                }
                .clipShape(Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .contentShape(Capsule())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating(sharedGesture ?? $preview) { value, state, _ in
                        state = fraction(at: value.location.y, height: height)
                    }
                    .onEnded { value in
                        commit(Int((fraction(at: value.location.y, height: height) * 12).rounded()))
                    })
            }
            .frame(width: 38, height: 116)
            VStack(spacing: 2) {
                Text(name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(Int((Double(level) / 12 * 100).rounded())) процентов")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if level < 12 { commit(level + 1) }
            case .decrement: if level > 0 { commit(level - 1) }
            @unknown default: break
            }
        }
    }

    private func fraction(at y: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        return min(1, max(0, 1 - y / height))
    }
}

struct ConnectionStatus: View {
    @ObservedObject var mqtt: MQTT
    let retry: () -> Void

    var body: some View {
        Button(action: retry) {
            Group {
                switch mqtt.status {
                case .offline:
                    Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                case .connecting:
                    ProgressView().controlSize(.small)
                case .online:
                    Image(systemName: "checkmark")
                        .font(.system(size: 12.6, weight: .black))
                        .foregroundStyle(Color(red: 0.05, green: 0.68, blue: 0.27))
                        .scaleEffect(x: 1.18, y: 1.05)
                        .symbolEffect(.pulse, options: .speed(0.7), value: mqtt.connectionCheck)
                case .failed:
                    Image(systemName: "arrow.clockwise").foregroundStyle(.red)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(statusHelp)
    }

    private var statusHelp: String {
        switch mqtt.status {
        case .offline: "Отключён · нажмите для подключения"
        case .connecting: "Подключение…"
        case .online: "Подключён · нажмите для проверки"
        case .failed(let message): "\(message) · нажмите для повтора"
        }
    }
}

struct Preferences: View {
    @Binding var config: Configuration
    @ObservedObject var mqtt: MQTT
    @ObservedObject var sync: ConfigurationSync
    @State private var broker = Broker()
    @State private var password = ""
    @State private var error = ""

    var body: some View {
        TabView {
            Form {
                TextField("Адрес", text: $broker.host, prompt: Text("mqtt.example.com"))
                TextField("Порт", text: $broker.port)
                Toggle("Отложенная публикация EMQX", isOn: Binding(
                    get: {
                        broker.delayedPublishEnabled ??
                            (broker.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "broker.emqx.io")
                    },
                    set: { broker.delayedPublishEnabled = $0 }
                ))
                Toggle("TLS", isOn: $broker.tls)
                TextField("Пользователь", text: $broker.username)
                SecureField("Пароль", text: $password)
                HStack {
                    Button("Сохранить и подключить", action: connect).buttonStyle(.borderedProminent)
                    Button("Отключить") { mqtt.disconnect() }
                        .disabled(mqtt.status == .offline)
                }
                ConnectionStatus(mqtt: mqtt) { mqtt.retryConnection() }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if case .failed(let message) = mqtt.status { Text(message).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .tabItem { Label("MQTT", systemImage: "network") }

            Form {
                Section("Ленты") {
                    Text("Изменение топика применяется ко всем лентам и командам, которые его используют.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach($config.strips) { $strip in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                TextField("Название ленты", text: $strip.name)
                                    .labelsHidden().frame(width: 130)
                                topicPicker(selection: $strip.topic)
                                    .labelsHidden()
                            }
                            if let id = strip.topic, let index = config.topics.firstIndex(where: { $0.id == id }) {
                                HStack {
                                    Text("Адрес топика").foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                                    TextField("Адрес топика", text: $config.topics[index].path, prompt: Text("home/led/brightness"))
                                        .labelsHidden()
                                    if !config.topics[index].isValid && !config.topics[index].path.isEmpty {
                                        Image(systemName: "exclamationmark.circle")
                                            .foregroundStyle(.red).help("Укажите конкретный MQTT-топик без + и #.")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    DisclosureGroup("Управление топиками") {
                        ForEach($config.topics) { $topic in
                            HStack {
                                TextField("Топик", text: $topic.path, prompt: Text("home/led/brightness"))
                                    .labelsHidden()
                                if !topic.isValid && !topic.path.isEmpty {
                                    Image(systemName: "exclamationmark.circle")
                                        .foregroundStyle(.red).help("Укажите конкретный MQTT-топик без + и #.")
                                }
                                Button(role: .destructive) { removeTopic(topic.id) } label: {
                                    Image(systemName: "trash")
                                }
                                .help("Удалить топик")
                            }
                        }
                        Button("Добавить топик", systemImage: "plus") { config.topics.append(Topic()) }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Топики и ленты", systemImage: "lightbulb.led") }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach($config.commands) { $command in
                        CommandSettingsCard(command: $command, topics: config.topics) {
                            config.commands.removeAll { $0.id == command.id }
                        }
                    }
                    Button("Добавить команду", systemImage: "plus") {
                        let command = Command()
                        config.commands.append(command)
                    }
                }
                .padding(20)
            }
            .tabItem { Label("Команды", systemImage: "bolt") }
            Form {
                Text("Выберите одну и ту же папку в iCloud Drive на обоих Mac. Настройки подключения, топики и команды будут общими.")
                if let folder = sync.folder {
                    LabeledContent("Папка", value: folder.path)
                    Text(sync.status)
                    Button("Отключить синхронизацию") { sync.stop() }
                }
                Button("Выбрать папку в iCloud Drive…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
                    if panel.runModal() == .OK, let url = panel.url { sync.select(url) }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Синхронизация", systemImage: "icloud") }
        }
        .frame(width: 550, height: 440)
        .onChange(of: config.broker) { _, updated in
            broker = updated
            password = PasswordStore.read(for: updated)
        }
        .onAppear {
            broker = config.broker
            password = PasswordStore.read(for: broker)
        }
    }

    private func topicPicker(selection: Binding<UUID?>) -> some View {
        Picker("Топик", selection: selection) {
            Text("Выбрать топик").tag(nil as UUID?)
            ForEach(config.topics) { topic in
                Text(topic.path.isEmpty ? "Пустой топик" : topic.path).tag(Optional(topic.id))
            }
        }
    }

    private func removeTopic(_ id: UUID) {
        config.topics.removeAll { $0.id == id }
        for index in config.strips.indices where config.strips[index].topic == id { config.strips[index].topic = nil }
        for index in config.commands.indices {
            for row in config.commands[index].publications.indices
                where config.commands[index].publications[row].topic == id {
                config.commands[index].publications[row].topic = nil
            }
        }
    }

    private func connect() {
        guard PasswordStore.write(password, for: broker) else {
            error = "Не удалось сохранить пароль в Keychain."
            return
        }
        error = ""
        config.broker = broker
        sync.update(config)
        mqtt.connect(broker, password: password)
    }
}

private struct CommandSettingsCard: View {
    @Binding var command: Command
    let topics: [Topic]
    let remove: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .frame(width: 16)
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "Свернуть команду" : "Развернуть команду")
                TextField("Название кнопки", text: $command.name)
                Text("Задержка, сек.").font(.caption).foregroundStyle(.secondary)
                TextField("Задержка, сек.", value: $command.delaySeconds, format: .number)
                    .labelsHidden().frame(width: 65)
                    .onChange(of: command.delaySeconds) { _, value in
                        if !(0...86400).contains(value) { command.delaySeconds = min(86400, max(0, value)) }
                    }
            }
            if expanded {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(topics) { topic in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(topic.path.isEmpty ? "Пустой топик" : topic.path)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .help(topic.path)
                                TextField("Значение", text: payload(for: topic.id))
                                    .font(.system(.body, design: .monospaced))
                                    .accessibilityLabel("Значение для \(topic.path)")
                            }.frame(minWidth: 100, maxWidth: .infinity)
                        }
                    }.frame(minWidth: 440, alignment: .leading)
                }
                if topics.isEmpty {
                    Text("Добавьте топики во вкладке «Топики и ленты».")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Удалить команду", role: .destructive, action: remove)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    private func payload(for topicID: UUID) -> Binding<String> {
        Binding(
            get: { command.publications.first(where: { $0.topic == topicID })?.payload ?? "" },
            set: { value in
                if let index = command.publications.firstIndex(where: { $0.topic == topicID }) {
                    command.publications[index].payload = value
                } else if !value.isEmpty {
                    command.publications.append(Command.Publication(topic: topicID, payload: value))
                }
            }
        )
    }
}
