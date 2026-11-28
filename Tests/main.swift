import Foundation
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError(label) }
}
var time = 100.0
var watch = Stopwatch(clock: { time })
check(Stopwatch.formatted(0) == "00:00", "zero")
check(Stopwatch.formatted(886) == "14:46", "minutes")
check(Stopwatch.formatted(3599.9) == "59:59", "hour boundary before")
check(Stopwatch.formatted(3600) == "01:00:00", "hour boundary")
check(Stopwatch.formatted(4486) == "01:14:46", "hours")
check(Stopwatch.formatted(360000) == "100:00:00", "long duration")
watch.start(); time += 42
watch.start(); check(watch.elapsed == 42, "start is idempotent")
watch.pause(); time += 20
check(watch.elapsed == 42, "pause")
watch.start(); time += 8
check(watch.elapsed == 50, "resume")
let date = Date(timeIntervalSince1970: 1000)
let data = try JSONEncoder().encode(watch.snapshot(now: date))
let saved = try JSONDecoder().decode(StopwatchSnapshot.self, from: data)
let restored = Stopwatch(snapshot: saved, now: date.addingTimeInterval(120), clock: { time })
check(restored.isRunning && restored.elapsed == 170, "running restore includes closed time")
watch.pause()
let paused = Stopwatch(snapshot: watch.snapshot(now: date), now: date.addingTimeInterval(120), clock: { time })
check(!paused.isRunning && paused.elapsed == 50, "paused restore")
watch.reset(); check(!watch.isRunning && watch.elapsed == 0, "reset stops")
print("PASS: formatting, boundaries, pause/resume, reset, persistence and restart")

let moscow = TimeZone(identifier: "Europe/Moscow")!
let iso = ISO8601DateFormatter()
func instant(_ value: String) -> Date { iso.date(from: value)! }
func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
let monday = instant("2026-11-23T12:00:00+03:00")
let sunday = instant("2026-11-29T23:59:59+03:00")
let weekStart = instant("2026-11-23T00:00:00+03:00")
let weekEnd = instant("2026-11-30T00:00:00+03:00")
for today in [monday, sunday] {
 let range = HistoryPeriod.week.interval(at: today, timeZone: moscow)
 check(range.start == weekStart && range.end == weekEnd, "Monday–Sunday calendar week regardless of current day")
}
let january = instant("2027-01-01T12:00:00+03:00")
check(HistoryPeriod.month.interval(at: january, timeZone: moscow).start == instant("2027-01-01T00:00:00+03:00"), "calendar month")
check(HistoryPeriod.year.interval(at: january, timeZone: moscow).start == instant("2027-01-01T00:00:00+03:00"), "calendar year")
check(HistoryPeriod.month.interval(at: instant("2024-02-29T10:00:00+03:00"), timeZone: moscow).end == instant("2024-03-01T00:00:00+03:00"), "leap month")
var journal = StopwatchHistory()
let beforeMonday = instant("2026-11-22T23:00:00+03:00")
let afterMonday = instant("2026-11-23T00:30:00+03:00")
journal.resume(at: beforeMonday, stopwatchElapsed: 0)
journal.pause(at: afterMonday, stopwatchElapsed: 5400)
let rows = journal.rows(for: .week, at: monday, stopwatchElapsed: 5400, timeZone: moscow)
check(rows.count == 1 && close(rows[0].elapsed, 1800), "session crossing Sunday/Monday contributes only this week's part")
let dayRows = journal.rows(for: .today, at: monday, stopwatchElapsed: 5400, timeZone: moscow)
check(close(dayRows[0].elapsed, 1800), "midnight clips day total")
journal.resume(at: monday, stopwatchElapsed: 5400)
journal.pause(at: monday.addingTimeInterval(60), stopwatchElapsed: 5460)
let resumedRows = journal.rows(for: .week, at: monday.addingTimeInterval(100), stopwatchElapsed: 5460, timeZone: moscow)
check(resumedRows.count == 1 && close(resumedRows[0].elapsed, 1860), "pause time excluded; resume keeps one session")
journal.finish(at: monday.addingTimeInterval(101), stopwatchElapsed: 5460)
journal.resume(at: monday.addingTimeInterval(110), stopwatchElapsed: 0)
var activeRows = journal.rows(for: .week, at: monday.addingTimeInterval(170), stopwatchElapsed: 60, timeZone: moscow)
check(activeRows.count == 2 && close(activeRows.reduce(0) { $0 + $1.elapsed }, 1920), "reset leaves history and starts a new record; live total")
let encodedState = try JSONEncoder().encode(SavedStopwatchState(stopwatch: StopwatchSnapshot(elapsed: 60, startedAt: monday.addingTimeInterval(170)), history: journal))
let decodedState = try JSONDecoder().decode(SavedStopwatchState.self, from: encodedState)
let restartedRows = decodedState.history.rows(for: .week, at: monday.addingTimeInterval(230), stopwatchElapsed: 120, timeZone: moscow)
check(restartedRows.count == 2 && close(restartedRows[0].elapsed, 120), "combined timer/history persistence and closed-app duration")
let liveID = activeRows[0].id
journal.remove(liveID)
check(journal.rows(for: .week, at: monday.addingTimeInterval(180), stopwatchElapsed: 70, timeZone: moscow).count == 1, "delete running record")
journal.pause(at: monday.addingTimeInterval(190), stopwatchElapsed: 80)
journal.resume(at: monday.addingTimeInterval(200), stopwatchElapsed: 80)
check(journal.rows(for: .week, at: monday.addingTimeInterval(210), stopwatchElapsed: 90, timeZone: moscow).count == 1, "deleted live record does not reappear on resume")
journal.finish(at: monday.addingTimeInterval(220), stopwatchElapsed: 100)
journal.resume(at: monday.addingTimeInterval(230), stopwatchElapsed: 0)
check(journal.rows(for: .week, at: monday.addingTimeInterval(240), stopwatchElapsed: 10, timeZone: moscow).count == 2, "recording resumes for new session after reset")
let oldID = rows[0].id
journal.remove(oldID)
check(journal.rows(for: .week, at: monday.addingTimeInterval(240), stopwatchElapsed: 10, timeZone: moscow).count == 1, "delete archived record")
let savedDeleted = try JSONDecoder().decode(StopwatchHistory.self, from: JSONEncoder().encode(journal))
check(savedDeleted.entries.allSatisfy { $0.id != oldID && $0.id != liveID }, "deletions persist")
var newYear = StopwatchHistory()
newYear.resume(at: instant("2026-12-31T23:30:00+03:00"), stopwatchElapsed: 0)
newYear.pause(at: instant("2027-01-01T00:30:00+03:00"), stopwatchElapsed: 3600)
for period in [HistoryPeriod.today, .week, .month, .year] {
 let entries = newYear.rows(for: period, at: january, stopwatchElapsed: 3600, timeZone: moscow)
 let expected = period == .week ? 3600.0 : 1800.0
 check(entries.count == 1 && close(entries[0].elapsed, expected), "calendar period clips at Jan 1, while week can cross years")
}
let berlin = TimeZone(identifier: "Europe/Berlin")!
let dstDay = HistoryPeriod.today.interval(at: instant("2026-03-29T12:00:00+02:00"), timeZone: berlin)
check(dstDay.duration == 23 * 3600, "local calendar handles daylight-saving transition")
check(StopwatchHistory().rows(for: .today, at: monday, stopwatchElapsed: 0).isEmpty, "empty journal")
print("PASS: calendar periods, Monday/Sunday, leap year, DST, midnight/month/year splits, pause exclusion, live totals, resets, restart, deletion")
