import Foundation
import Darwin

struct StopwatchSnapshot: Codable {
    var elapsed: TimeInterval
    var startedAt: Date?
}

/// Continuous hardware time includes sleep and ignores wall-clock adjustments while running.
func continuousSeconds() -> TimeInterval {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom) / 1e9
}

struct Stopwatch {
    private(set) var accumulated: TimeInterval
    private var anchor: TimeInterval?
    private let clock: () -> TimeInterval

    init(snapshot: StopwatchSnapshot? = nil, now: Date = Date(), clock: @escaping () -> TimeInterval = continuousSeconds) {
        self.clock = clock
        accumulated = max(0, snapshot?.elapsed ?? 0)
        if let started = snapshot?.startedAt {
            accumulated += max(0, now.timeIntervalSince(started))
            anchor = clock()
        }
    }
    var isRunning: Bool { anchor != nil }
    var elapsed: TimeInterval { accumulated + (anchor.map { max(0, clock() - $0) } ?? 0) }
    mutating func start() { if anchor == nil { anchor = clock() } }
    mutating func pause() { accumulated = elapsed; anchor = nil }
    mutating func reset() { accumulated = 0; anchor = nil }
    func snapshot(now: Date = Date()) -> StopwatchSnapshot {
        StopwatchSnapshot(elapsed: elapsed, startedAt: isRunning ? now : nil)
    }
    static func formatted(_ elapsed: TimeInterval) -> String {
        let total = Int(min(max(0, elapsed.isFinite ? elapsed : 0), Double(Int.max / 2)))
        let hours = total / 3600, minutes = (total / 60) % 60, seconds = total % 60
        return hours > 0 ? String(format: "%02d:%02d:%02d", hours, minutes, seconds) : String(format: "%02d:%02d", minutes, seconds)
    }
}
