import AppKit
import SwiftUI
import ServiceManagement

@MainActor
final class StopwatchModel: ObservableObject {
    @Published private(set) var text = "00:00"
    @Published private(set) var running = false
    @Published var settings = false { didSet { onLayout?() } }
    @Published var showingHistory = false { didSet { refreshHistory(); onLayout?() } }
    @Published var historyPeriod: HistoryPeriod = .today { didSet { refreshHistory() } }
    @Published private(set) var historyRows: [HistoryRow] = []
    @Published private(set) var historyTotal = "00:00"
    @Published private(set) var historyCaption = ""
    @Published var launchAtLogin = false
    @Published var loginMessage: String?
    @Published var theme: String { didSet { defaults.set(theme, forKey: "theme"); applyTheme() } }
    private var stopwatch: Stopwatch
    private var history: StopwatchHistory
    private var timer: Timer?
    private var lastSave = continuousSeconds()
    var onUpdate: (() -> Void)?
    var onLayout: (() -> Void)?
    private let key = "state.v2"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, startsTimer: Bool = true) {
        self.defaults = defaults
        let state = defaults.data(forKey: "state.v2").flatMap { try? JSONDecoder().decode(SavedStopwatchState.self, from: $0) }
        let legacy = defaults.data(forKey: "stopwatch.v1").flatMap { try? JSONDecoder().decode(StopwatchSnapshot.self, from: $0) }
        stopwatch = Stopwatch(snapshot: state?.stopwatch ?? legacy)
        history = state?.history ?? StopwatchHistory()
        if state == nil && stopwatch.isRunning {
            // Old versions stored no dates for past sessions; log only time from this update onward.
            history.resume(at: Date(), stopwatchElapsed: stopwatch.elapsed)
        }
        theme = defaults.string(forKey: "theme") ?? "system"
        refresh()
        applyTheme()
        if startsTimer {
        timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        refreshLogin()
        }
    }
    func toggle() {
        let now = Date()
        if stopwatch.isRunning {
            stopwatch.pause()
            history.pause(at: now, stopwatchElapsed: stopwatch.elapsed)
        } else {
            history.resume(at: now, stopwatchElapsed: stopwatch.elapsed)
            stopwatch.start()
        }
        save(); refresh()
    }
    func reset() {
        history.finish(at: Date(), stopwatchElapsed: stopwatch.elapsed)
        stopwatch.reset()
        save(); refresh()
    }
    func deleteHistory(_ id: UUID) {
        history.remove(id)
        save(); refreshHistory()
    }
    func isCurrentHistory(_ id: UUID) -> Bool { running && history.currentID == id }
    func refreshHistory() {
        let now = Date()
        let rows = history.rows(for: historyPeriod, at: now, stopwatchElapsed: stopwatch.elapsed)
        if historyRows != rows { historyRows = rows }
        let total = Stopwatch.formatted(rows.reduce(0) { $0 + $1.elapsed })
        if historyTotal != total { historyTotal = total }
        let caption = historyPeriod.caption(at: now)
        if historyCaption != caption { historyCaption = caption }
    }
    func save() {
        let state = SavedStopwatchState(stopwatch: stopwatch.snapshot(), history: history)
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: key) }
        lastSave = continuousSeconds()
    }
    private func tick() { refresh(); if continuousSeconds() - lastSave >= 15 { save() } }
    private func refresh() {
        let next = Stopwatch.formatted(stopwatch.elapsed)
        if text != next { text = next }
        if running != stopwatch.isRunning { running = stopwatch.isRunning }
        if showingHistory { refreshHistory() }
        onUpdate?()
    }
    func applyTheme() {
        NSApp.appearance = theme == "dark" ? NSAppearance(named: .darkAqua) : theme == "light" ? NSAppearance(named: .aqua) : nil
    }
    func refreshLogin() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if SMAppService.mainApp.status == .requiresApproval { loginMessage = "Разрешите автозапуск в настройках macOS." }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginMessage = nil
        } catch { loginMessage = "Не удалось изменить автозапуск: \(error.localizedDescription)" }
        refreshLogin()
    }
}

/// Fixed sRGB fill matches the reference, independent of the macOS accent color.
struct PacificPrimaryButtonStyle: ButtonStyle {
    private let graphite = Color(.sRGB, red: 52.0 / 255, green: 52.0 / 255, blue: 52.0 / 255, opacity: 1) // #343434

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(graphite)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(configuration.isPressed ? 0.14 : 0))
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct StopwatchView: View {
    @ObservedObject var model: StopwatchModel
    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Label("Pacific", systemImage: "stopwatch").font(.headline)
                Spacer()
                Button { model.showingHistory.toggle() } label: { Image(systemName: "clock.arrow.circlepath") }
                    .buttonStyle(.plain).help("Журнал").accessibilityLabel("Журнал")
                    .accessibilityValue(model.showingHistory ? "Открыт" : "Закрыт")
                    .padding(.trailing, 4)
                Button { model.settings.toggle(); model.showingHistory = false; model.refreshLogin() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).help("Настройки").accessibilityLabel("Настройки")
            }.foregroundStyle(.secondary)
            if model.showingHistory {
                historyContent
            } else {
                Text(model.text)
                    .font(.system(size: model.text.count > 5 ? 44 : 56, weight: .light, design: .monospaced))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel("Прошло \(model.text)")
                    .padding(.vertical, 4)
                HStack(spacing: 12) {
                    Button(action: model.toggle) {
                        Label(model.running ? "Пауза" : "Старт", systemImage: model.running ? "pause.fill" : "play.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                    }
                    .buttonStyle(PacificPrimaryButtonStyle())
                    .keyboardShortcut(.space, modifiers: [])
                    Button(action: model.reset) { Image(systemName: "arrow.counterclockwise").padding(.vertical, 9) }
                        .buttonStyle(.bordered).help("Сбросить и остановить").accessibilityLabel("Сбросить и остановить")
                }
            }
            if model.settings && !model.showingHistory {
                Divider()
                Picker("Оформление", selection: $model.theme) {
                    Text("Системное").tag("system")
                    Text("Светлое").tag("light")
                    Text("Тёмное").tag("dark")
                }
                Toggle("Запускать при входе", isOn: Binding(get: { model.launchAtLogin }, set: model.setLogin))
                if let message = model.loginMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                    Button("Настройки входа macOS") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            HStack {
                if model.showingHistory {
                    Button { model.showingHistory = false } label: {
                        Label("К секундомеру", systemImage: "chevron.left").font(.caption)
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                } else {
                    Text(model.running ? "Идёт отсчёт" : "Готов к старту").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Выход") { model.save(); NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(24).frame(width: 320)
    }

    private var historyContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Период журнала", selection: $model.historyPeriod) {
                ForEach(HistoryPeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            Text(model.historyCaption).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text("Общее время").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(model.historyTotal)
                    .font(.system(size: 26, weight: .light, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Divider()
            if model.historyRows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock").font(.title2)
                    Text("За этот период записей нет").font(.caption)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).frame(height: 210)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.historyRows) { row in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(row.startedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                    if model.isCurrentHistory(row.id) {
                                        Text("Идёт отсчёт").font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text(Stopwatch.formatted(row.elapsed))
                                    .font(.system(size: 14, weight: .regular, design: .monospaced))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                Button { model.deleteHistory(row.id) } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .regular))
                                        .foregroundStyle(Color(.sRGB, red: 52.0 / 255, green: 52.0 / 255, blue: 52.0 / 255, opacity: 1))
                                        .frame(width: 22, height: 28).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help("Удалить запись")
                                .accessibilityLabel("Удалить запись за \(row.startedAt.formatted())")
                            }
                            .padding(.vertical, 10)
                            Divider()
                        }
                    }
                }.frame(height: 210)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var item: NSStatusItem!
    private var popover: NSPopover!
    private var model: StopwatchModel!
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model = StopwatchModel()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "stopwatch", accessibilityDescription: "Pacific Stopwatch")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            button.target = self
            button.action = #selector(togglePopover)
        }
        model.onUpdate = { [weak self] in self?.updateStatus() }
        updateStatus()
        popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        let host = NSHostingView(rootView: StopwatchView(model: model))
        let controller = NSViewController()
        let background: NSView
        #if HAS_LIQUID_GLASS
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 24
            glass.contentView = host
            background = glass
        } else { background = classicBackground(host) }
        #else
        background = classicBackground(host)
        #endif
        host.translatesAutoresizingMaskIntoConstraints = false
        controller.view = background
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            host.topAnchor.constraint(equalTo: background.topAnchor),
            host.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])
        popover.contentViewController = controller
        let resize: @MainActor @Sendable () -> Void = { [weak self, weak host] in
            guard let self, let host else { return }
            host.invalidateIntrinsicContentSize()
            let size = host.fittingSize
            self.popover.contentSize = NSSize(width: 320, height: max(260, size.height))
        }
        model.onLayout = { DispatchQueue.main.async(execute: resize) }
        resize()
        NotificationCenter.default.addObserver(self, selector: #selector(save), name: NSApplication.willResignActiveNotification, object: nil)
    }
    private func classicBackground(_ content: NSView) -> NSView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.addSubview(content)
        return view
    }
    private func updateStatus() { item?.button?.title = " " + model.text; item?.button?.toolTip = "Pacific Stopwatch — \(model.running ? "идёт отсчёт" : "пауза")" }
    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil) } else {
            model.refreshLogin()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
    @objc private func save() { model.save() }
    func popoverDidClose(_ notification: Notification) { model.save() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { model.save(); return .terminateNow }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
