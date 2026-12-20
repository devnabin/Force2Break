import Foundation

/// Standalone tests; compile with Source/DailyRounds.swift and Source/SessionEngine.swift.
@main
enum DailyRoundsTests {
    static var assertions = 0

    static func expect(_ condition: @autoclosure () -> Bool,
                       _ message: String,
                       file: StaticString = #filePath,
                       line: UInt = #line) {
        assertions += 1
        if !condition() {
            fatalError("\(message) (\(file):\(line))")
        }
    }

    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }

        // Day keys follow the local calendar day.
        expect(DailyRounds.dayKey(for: date(2026, 11, 2, 0, 0), calendar: calendar) == "2026-11-02",
               "Midnight belongs to the new day")
        expect(DailyRounds.dayKey(for: date(2026, 11, 2, 23, 59), calendar: calendar) == "2026-11-02",
               "Late evening belongs to the same day")
        expect(DailyRounds.dayKey(for: date(2026, 12, 31, 23, 59), calendar: calendar) == "2026-12-31"
               && DailyRounds.dayKey(for: date(2027, 1, 1, 0, 1), calendar: calendar) == "2027-01-01",
               "The year boundary is a new day")

        // Same day: counting keeps going, including after a "relaunch".
        var log = DailyRounds(day: "2026-11-02")
        for round in 1...3 {
            expect(!log.recordRound(today: "2026-11-02") && log.rounds == round,
                   "Rounds on the same day keep counting")
        }
        let saved = (log.day, log.rounds)
        var relaunched = DailyRounds(day: saved.0, rounds: saved.1)
        expect(!relaunched.roll(to: "2026-11-02") && relaunched.rounds == 3,
               "Reopening the app on the same day keeps the count")

        // New day: back to zero.
        expect(relaunched.roll(to: "2026-11-03") && relaunched.rounds == 0 && relaunched.day == "2026-11-03",
               "Reopening the app on a new day starts at zero")
        expect(!relaunched.roll(to: "2026-11-03"), "Rolling to the same day twice does nothing")

        // A round finishing just after midnight is the new day's first round.
        var lateNight = DailyRounds(day: "2026-11-02", rounds: 7)
        expect(lateNight.recordRound(today: "2026-11-03") && lateNight.rounds == 1,
               "A round finishing after midnight counts as round 1 of the new day")

        // Bad saved values are made safe.
        expect(DailyRounds(day: "2026-11-02", rounds: -4).rounds == 0, "Negative saved counts become zero")

        // The engine can be restored from a saved count, only while ready.
        var engine = SessionEngine()
        expect(engine.restoreCompletedRounds(3) && engine.completedRounds == 3 && engine.currentRound == 3,
               "A saved count restores the round number")
        expect(engine.start(now: Date()) && engine.isLongBreak,
               "After 3 saved rounds, the next round gets the 10-minute break")
        expect(!engine.restoreCompletedRounds(0) && engine.completedRounds == 3,
               "The count cannot change during a round")
        engine.reset()
        expect(!engine.restoreCompletedRounds(-1) && engine.completedRounds == 3,
               "A negative count is rejected")
        expect(engine.restoreCompletedRounds(0) && engine.upcomingRound == 1 && engine.activeBreakMinutes == nil,
               "A new day restores to zero")

        // Daily summary: rounds and focus time of completed rounds.
        var summary = DailyRounds(day: "2026-11-02")
        expect(summary.summary == "Today: no rounds yet", "An empty day says no rounds yet")
        summary.recordRound(today: "2026-11-02", focusMinutes: 20)
        expect(summary.summary == "Today: 1 round · 20m focused", "One round uses the singular")
        summary.recordRound(today: "2026-11-02", focusMinutes: 25)
        summary.recordRound(today: "2026-11-02", focusMinutes: 15)
        expect(summary.focusMinutes == 60 && summary.summary == "Today: 3 rounds · 1h 0m focused",
               "Mixed focus times add up, shown in hours and minutes")
        for _ in 1...3 { summary.recordRound(today: "2026-11-02", focusMinutes: 20) }
        expect(summary.summary == "Today: 6 rounds · 2h 0m focused", "Six 20-minute rounds are 2 hours")
        summary.recordRound(today: "2026-11-02", focusMinutes: 10)
        expect(summary.summary == "Today: 7 rounds · 2h 10m focused", "Minutes past the hour are shown")

        let reopened = DailyRounds(day: summary.day, rounds: summary.rounds, focusMinutes: summary.focusMinutes)
        expect(reopened == summary, "Saved rounds and focus time come back after reopening")
        var nextDay = reopened
        expect(nextDay.roll(to: "2026-11-03") && nextDay.summary == "Today: no rounds yet",
               "A new day clears both rounds and focus time")
        expect(nextDay.recordRound(today: "2026-11-04", focusMinutes: 25) == true
               && nextDay.summary == "Today: 1 round · 25m focused",
               "A round finishing on a new day starts that day's summary")
        expect(DailyRounds(day: "2026-11-02", rounds: 1, focusMinutes: -5).focusMinutes == 0,
               "Negative saved focus time becomes zero")

        checkMidnightTiming()
        checkMidnightMidRound()

        print("DailyRounds: \(assertions) assertions passed.")
    }

    // UPDATE 2026-12-20: Tests for the exact moment of midnight and unusual clock days (DST, time zones, leap day).
    static func checkMidnightTiming() {
        func calendar(_ zone: String) -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            return calendar
        }
        let chicago = calendar("America/Chicago")
        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ s: Int = 0, in cal: Calendar = chicago) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
        }

        let lastSecond = date(2026, 12, 20, 23, 59, 59)
        expect(DailyRounds.dayKey(for: lastSecond, calendar: chicago) == "2026-12-20",
               "11:59:59 p.m. is still today")
        expect(DailyRounds.dayKey(for: lastSecond.addingTimeInterval(1), calendar: chicago) == "2026-12-21",
               "Exactly 12:00:00 a.m. is the new day")
        expect(DailyRounds.dayKey(for: lastSecond.addingTimeInterval(0.999), calendar: chicago) == "2026-12-20",
               "A fraction of a second before midnight is still today")

        // Daylight saving days are 23 or 25 hours long; midnight must still be found.
        expect(DailyRounds.dayKey(for: date(2026, 3, 8, 23, 59), calendar: chicago) == "2026-03-08"
               && DailyRounds.dayKey(for: date(2026, 3, 9, 0, 0), calendar: chicago) == "2026-03-09",
               "Spring-forward day still changes at midnight")
        expect(DailyRounds.dayKey(for: date(2026, 11, 1, 23, 59), calendar: chicago) == "2026-11-01"
               && DailyRounds.dayKey(for: date(2026, 11, 2, 0, 0), calendar: chicago) == "2026-11-02",
               "Fall-back day still changes at midnight")
        let afterRepeat = date(2026, 11, 1, 1, 30).addingTimeInterval(3_600)
        expect(DailyRounds.dayKey(for: afterRepeat, calendar: chicago) == "2026-11-01",
               "The repeated 1 a.m. hour on fall-back day is not a new day")

        // Leap day and month ends.
        expect(DailyRounds.dayKey(for: date(2028, 2, 29, 12, 0), calendar: chicago) == "2028-02-29"
               && DailyRounds.dayKey(for: date(2028, 3, 1, 0, 0), calendar: chicago) == "2028-03-01",
               "Leap day is its own day")

        // The same moment can be a different day in another time zone.
        let instant = date(2026, 12, 20, 23, 30)
        expect(DailyRounds.dayKey(for: instant, calendar: chicago) == "2026-12-20"
               && DailyRounds.dayKey(for: instant, calendar: calendar("Asia/Kathmandu")) == "2026-12-21",
               "Midnight follows the Mac's own time zone")

        // A minute-by-minute walk across midnight changes day exactly once.
        var log = DailyRounds(day: "2026-12-20", rounds: 5)
        var engine = SessionEngine()
        engine.restoreCompletedRounds(5)
        var resets = 0
        var moment = date(2026, 12, 20, 23, 0)
        while moment < date(2026, 12, 21, 1, 0) {
            if log.startNewDayIfNeeded(today: DailyRounds.dayKey(for: moment, calendar: chicago), engine: &engine) {
                resets += 1
                expect(DailyRounds.dayKey(for: moment, calendar: chicago) == "2026-12-21",
                       "The reset happens on the new day")
            }
            moment = moment.addingTimeInterval(1)
        }
        expect(resets == 1 && log.rounds == 0 && engine.completedRounds == 0,
               "Walking second by second across midnight resets exactly once")
    }

    // UPDATE 2026-12-20: Midnight must reset right away even while a round is running.
    static func checkMidnightMidRound() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        // During focus.
        var log = DailyRounds(day: "2026-12-20", rounds: 6, focusMinutes: 120)
        var engine = SessionEngine()
        engine.restoreCompletedRounds(6)
        engine.start(now: start)
        expect(engine.currentRound == 7, "Setup: round 7 is running")
        expect(log.startNewDayIfNeeded(today: "2026-12-21", engine: &engine),
               "Midnight during focus starts a new day")
        expect(log.rounds == 0 && log.focusMinutes == 0 && engine.completedRounds == 0 && engine.currentRound == 1,
               "Midnight during focus resets the count and makes this round 1")
        expect(engine.phase == .focusing && engine.deadline == start.addingTimeInterval(1_200),
               "Midnight does not change the focus timer")
        expect(!log.startNewDayIfNeeded(today: "2026-12-21", engine: &engine),
               "A second check on the same day does nothing")
        engine.tick(now: start.addingTimeInterval(1_200))
        expect(engine.tick(now: start.addingTimeInterval(1_380)) == .breakEnded, "Break ends normally")
        expect(!log.recordRound(today: "2026-12-21", focusMinutes: 20)
               && log.rounds == 1 && engine.completedRounds == 1 && log.focusMinutes == 20,
               "The round crossing midnight counts once, as the new day's round 1")

        // During a long break: the earned 10 minutes stay.
        var long = SessionEngine(focusMinutes: 10, breakMinutes: 3)
        long.restoreCompletedRounds(3)
        long.start(now: start)
        long.tick(now: start.addingTimeInterval(600))
        var longLog = DailyRounds(day: "2026-12-20", rounds: 3)
        expect(long.isLongBreak && long.phaseDuration == 600, "Setup: round 4 long break")
        longLog.startNewDayIfNeeded(today: "2026-12-21", engine: &long)
        expect(long.currentRound == 1 && long.isLongBreak && long.phaseDuration == 600
               && long.deadline == start.addingTimeInterval(1_200),
               "Midnight during a long break keeps it long and on time")
        long.tick(now: start.addingTimeInterval(1_200))
        longLog.recordRound(today: "2026-12-21")
        expect(long.completedRounds == 1 && longLog.rounds == 1, "The long break counts as today's round 1")
        long.start(now: start.addingTimeInterval(1_201))
        expect(!long.isLongBreak && long.activeBreakMinutes == 3, "Round 2 of the new day has a short break")

        // During a snooze.
        var snoozed = SessionEngine()
        snoozed.restoreCompletedRounds(2)
        snoozed.start(now: start)
        snoozed.tick(now: start.addingTimeInterval(1_200))
        snoozed.snooze(now: start.addingTimeInterval(1_210))
        var snoozeLog = DailyRounds(day: "2026-12-20", rounds: 2)
        snoozeLog.startNewDayIfNeeded(today: "2026-12-21", engine: &snoozed)
        expect(snoozed.isSnoozed && snoozed.completedRounds == 0 && snoozed.currentRound == 1,
               "Midnight during a snooze resets the count and keeps the snooze")

        // Several days skipped (Mac closed over a weekend).
        var weekend = DailyRounds(day: "2026-12-18", rounds: 9, focusMinutes: 180)
        var idle = SessionEngine()
        idle.restoreCompletedRounds(9)
        expect(weekend.startNewDayIfNeeded(today: "2026-12-21", engine: &idle)
               && weekend.rounds == 0 && idle.completedRounds == 0 && idle.upcomingRound == 1,
               "Coming back days later starts at zero")
    }
}
