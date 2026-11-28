import Foundation

enum HistoryPeriod: String, CaseIterable, Identifiable, Codable {
    case today, week, month, year
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return "Сегодня"
        case .week: return "За неделю"
        case .month: return "За месяц"
        case .year: return "За год"
        }
    }
    func interval(at now: Date, timeZone: TimeZone = .autoupdatingCurrent) -> DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2 // Always Monday, regardless of regional week settings.
        calendar.minimumDaysInFirstWeek = 4
        let component: Calendar.Component
        switch self {
        case .today: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        return calendar.dateInterval(of: component, for: now)!
    }
    func caption(at now: Date) -> String {
        let range = interval(at: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = .autoupdatingCurrent
        switch self {
        case .today: formatter.dateFormat = "d MMMM yyyy"
        case .week:
            formatter.dateFormat = "d MMM"
            let first = formatter.string(from: range.start)
            formatter.dateFormat = "d MMM yyyy"
            return first + " — " + formatter.string(from: range.end.addingTimeInterval(-1))
        case .month: formatter.dateFormat = "LLLL yyyy"
        case .year: formatter.dateFormat = "yyyy"
        }
        return formatter.string(from: range.start)
    }
}

struct HistorySpan: Codable {
    var start: Date
    var end: Date
    var elapsed: TimeInterval

    func contribution(to interval: DateInterval, until now: Date) -> TimeInterval {
        guard elapsed > 0, elapsed.isFinite else { return 0 }
        // Wall-clock changes cannot change the measured duration. If clocks moved
        // backwards, assign this span to its start rather than producing negative time.
        guard end > start else {
            return start >= interval.start && start < interval.end && start <= now ? elapsed : 0
        }
        let lower = max(start, interval.start)
        let upper = min(end, interval.end, now)
        guard upper > lower else { return 0 }
        return elapsed * upper.timeIntervalSince(lower) / end.timeIntervalSince(start)
    }
}

struct HistoryEntry: Codable, Identifiable {
    var id = UUID()
    var startedAt: Date
    var spans: [HistorySpan] = []
}

struct HistoryRow: Identifiable, Equatable {
    var id: UUID
    var startedAt: Date
    var elapsed: TimeInterval
}

/// Pauses stay within a session; Reset ends it. Deletion never resets the stopwatch.
struct StopwatchHistory: Codable {
    private(set) var entries: [HistoryEntry] = []
    private(set) var currentID: UUID?
    private var activeStartedAt: Date?
    private var activeBaseline: TimeInterval?
    private var suppressCurrent = false

    mutating func resume(at now: Date, stopwatchElapsed: TimeInterval) {
        guard !suppressCurrent, activeStartedAt == nil else { return }
        if currentID == nil {
            let entry = HistoryEntry(startedAt: now)
            entries.append(entry)
            currentID = entry.id
        }
        activeStartedAt = now
        activeBaseline = stopwatchElapsed
    }
    mutating func pause(at now: Date, stopwatchElapsed: TimeInterval) {
        if let start = activeStartedAt, let baseline = activeBaseline,
           let index = entries.firstIndex(where: { $0.id == currentID }) {
            entries[index].spans.append(HistorySpan(start: start, end: now, elapsed: max(0, stopwatchElapsed - baseline)))
        }
        activeStartedAt = nil
        activeBaseline = nil
    }
    mutating func finish(at now: Date, stopwatchElapsed: TimeInterval) {
        pause(at: now, stopwatchElapsed: stopwatchElapsed)
        currentID = nil
        suppressCurrent = false
    }
    mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        if currentID == id {
            currentID = nil
            activeStartedAt = nil
            activeBaseline = nil
            suppressCurrent = true // Do not recreate a deleted live entry on the next tick/resume.
        }
    }
    func rows(for period: HistoryPeriod, at now: Date, stopwatchElapsed: TimeInterval,
              timeZone: TimeZone = .autoupdatingCurrent) -> [HistoryRow] {
        let range = period.interval(at: now, timeZone: timeZone)
        return entries.compactMap { entry in
            var spans = entry.spans
            if entry.id == currentID, let start = activeStartedAt, let baseline = activeBaseline {
                spans.append(HistorySpan(start: start, end: now, elapsed: max(0, stopwatchElapsed - baseline)))
            }
            let elapsed = spans.reduce(0) { $0 + $1.contribution(to: range, until: now) }
            let newCurrent = entry.id == currentID && entry.startedAt >= range.start && entry.startedAt < range.end && entry.startedAt <= now
            guard elapsed > 0 || newCurrent else { return nil }
            return HistoryRow(id: entry.id, startedAt: entry.startedAt, elapsed: elapsed)
        }.sorted { $0.startedAt > $1.startedAt }
    }
}

/// A single persisted document keeps the timer and the journal in sync on restart.
struct SavedStopwatchState: Codable {
    var stopwatch: StopwatchSnapshot
    var history: StopwatchHistory
}
