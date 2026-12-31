import Foundation

/// A deterministic focus/break state machine with no timers or UI dependencies.
///
/// The caller owns the clock and invokes `tick(now:)` when its timer fires and
/// immediately after wake. Supply a logical Date derived from ContinuousClock
/// elapsed time so sleep counts, while wall-clock corrections cannot shorten a
/// session. Dates supplied to this engine must all use the same clock origin.
struct SessionEngine {
    enum Phase: String, Equatable {
        case ready
        case focusing
        case breaking
    }

    enum Transition: Equatable {
        case focusEnded
        case breakEnded
    }

    static let focusOptions = [10, 15, 20, 25]
    static let breakOptions = [2, 3, 4, 5]
    static let defaultFocusMinutes = 20
    static let defaultBreakMinutes = 3
    // UPDATE 2026-12-20: Long break is now any typed number from 5 to 60 minutes — the popup uses a number field instead of fixed buttons.
    // UPDATE 2026-12-20: Long break length is now a setting with these choices — users asked to change the fixed 10 minutes.
    static let longBreakRange = 5...60
    static let defaultLongBreakMinutes = 10
    static let longBreakCadence = 4
    // UPDATE 2026-12-20: Emergency snooze is now any typed number from 1 to 30 minutes — the popup uses a number field instead of fixed buttons.
    // UPDATE 2026-12-20: Emergency snooze length is now a setting with these choices — instead of a fixed 5 minutes.
    // UPDATE 2026-12-20: How long an emergency exit pauses a break before it comes back — 5 minutes to finish up.
    static let snoozeRange = 1...30
    static let defaultSnoozeMinutes = 5

    // UPDATE 2026-12-20: Pulls a typed number into the allowed range — so 0 or 200 becomes the nearest allowed value.
    static func clamp(_ minutes: Int, to range: ClosedRange<Int>) -> Int {
        min(max(minutes, range.lowerBound), range.upperBound)
    }

    private(set) var focusMinutes: Int
    private(set) var breakMinutes: Int
    // UPDATE 2026-12-20: Saved long break and emergency snooze lengths — chosen in the settings popup.
    private(set) var longBreakMinutes: Int
    private(set) var snoozeMinutes: Int
    private(set) var phase: Phase = .ready
    private(set) var deadline: Date?
    private(set) var phaseStartedAt: Date?
    private(set) var phaseDuration: TimeInterval?
    private(set) var completedRounds = 0
    // UPDATE 2026-12-20: True while a break is paused by an emergency exit — so the menu can say "Snoozed".
    private(set) var isSnoozed = false
    // UPDATE 2026-12-28: Time left on a paused focus timer — the countdown is frozen at this value until resume.
    private(set) var pausedRemaining: TimeInterval?
    var isPaused: Bool { pausedRemaining != nil }
    /// Only a running focus timer can pause. Breaks can't, and neither can an
    /// emergency snooze, because that would push the returning break away for good.
    var canPause: Bool { phase == .focusing && !isSnoozed }

    /// A round consists of focus followed by a naturally completed break.
    /// Ready displays the completed round; an active phase displays its round.
    var currentRound: Int { phase == .ready ? completedRounds : upcomingRound }
    var upcomingRound: Int { completedRounds + 1 }
    // UPDATE 2026-12-20: Long break is now remembered per round — its length is a setting, so the length alone can't tell us.
    // UPDATE 2026-12-20: Long break now follows the round's saved break length — so a long break stays long even if a new day restarts the count mid-round.
    var isLongBreak: Bool {
        phase != .ready && activeIsLongBreak
    }

    // A cycle keeps its break length even if the saved settings change.
    private(set) var activeBreakMinutes: Int?
    private(set) var activeIsLongBreak = false

    // UPDATE 2026-12-20: Also accepts the long break and snooze lengths — bad saved values fall back to the defaults.
    /// Invalid persisted settings safely fall back to the respective defaults.
    init(focusMinutes: Int = 20, breakMinutes: Int = 3,
         longBreakMinutes: Int = SessionEngine.defaultLongBreakMinutes,
         snoozeMinutes: Int = SessionEngine.defaultSnoozeMinutes) {
        self.focusMinutes = Self.focusOptions.contains(focusMinutes)
            ? focusMinutes : Self.defaultFocusMinutes
        self.breakMinutes = Self.breakOptions.contains(breakMinutes)
            ? breakMinutes : Self.defaultBreakMinutes
        self.longBreakMinutes = Self.longBreakRange.contains(longBreakMinutes)
            ? longBreakMinutes : Self.defaultLongBreakMinutes
        self.snoozeMinutes = Self.snoozeRange.contains(snoozeMinutes)
            ? snoozeMinutes : Self.defaultSnoozeMinutes
    }

    /// Restores a saved completed-round count, such as today's rounds after the
    /// app is reopened. Only allowed while ready, so a running round is untouched.
    @discardableResult
    mutating func restoreCompletedRounds(_ count: Int) -> Bool {
        guard phase == .ready, count >= 0 else { return false }
        completedRounds = count
        return true
    }

    // UPDATE 2026-12-30: A timer left paused into a new day now starts over — before, it stayed frozen on yesterday's time.
    // UPDATE 2026-12-20: Lets midnight reset the count at any time, even mid-round — before, the reset waited until the round ended.
    /// The round in progress becomes round 1 of the new day and keeps its break length.
    /// A paused round is dropped instead: it was left overnight, so the new day starts fresh.
    /// Returns true when a paused round was dropped.
    @discardableResult
    mutating func startNewDay() -> Bool {
        completedRounds = 0
        guard isPaused else { return false }
        reset()
        return true
    }

    // UPDATE 2026-12-20: Can also change the long break and snooze lengths; leaving them out keeps the current ones.
    /// Updates the next cycle's settings atomically without changing this cycle.
    @discardableResult
    mutating func updateSettings(focusMinutes: Int, breakMinutes: Int,
                                 longBreakMinutes: Int? = nil, snoozeMinutes: Int? = nil) -> Bool {
        let longBreak = longBreakMinutes ?? self.longBreakMinutes
        let snooze = snoozeMinutes ?? self.snoozeMinutes
        guard Self.focusOptions.contains(focusMinutes),
              Self.breakOptions.contains(breakMinutes),
              Self.longBreakRange.contains(longBreak),
              Self.snoozeRange.contains(snooze) else {
            return false
        }
        self.focusMinutes = focusMinutes
        self.breakMinutes = breakMinutes
        self.longBreakMinutes = longBreak
        self.snoozeMinutes = snooze
        return true
    }

    // UPDATE 2026-12-20: The 4th round uses the saved long break length instead of a fixed 10 minutes.
    /// Starts only from ready. Repeated clicks cannot extend an active session.
    @discardableResult
    mutating func start(now: Date) -> Bool {
        guard phase == .ready else { return false }
        activeIsLongBreak = upcomingRound.isMultiple(of: Self.longBreakCadence)
        activeBreakMinutes = activeIsLongBreak ? longBreakMinutes : breakMinutes
        begin(.focusing, duration: TimeInterval(focusMinutes * 60), now: now)
        return true
    }

    /// Advances at most one phase and emits each transition exactly once.
    ///
    /// If a focus timer is detected late (for example after system sleep), a
    /// complete break begins at detection time. Time spent asleep cannot silently
    /// consume the break. When a break ends, the engine waits for another click.
    @discardableResult
    mutating func tick(now: Date) -> Transition? {
        guard let deadline, now >= deadline else { return nil }

        switch phase {
        case .ready:
            return nil
        case .focusing:
            // UPDATE 2026-12-20: A snoozed break comes back at its full length — snoozing must not shorten it.
            let duration = TimeInterval((activeBreakMinutes ?? breakMinutes) * 60)
            isSnoozed = false
            begin(.breaking, duration: duration, now: now)
            return .focusEnded
        case .breaking:
            completedRounds += 1
            reset()
            return .breakEnded
        }
    }

    // UPDATE 2026-12-28: A paused timer shows the frozen time left.
    /// Countdown for display: a positive fraction of a second displays as 1.
    func remainingSeconds(now: Date) -> Int {
        Int(ceil(remainingTime(now: now)))
    }

    // UPDATE 2026-12-28: Exact time left (not rounded), also correct while paused — the menu bar ring uses it.
    func remainingTime(now: Date) -> TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        guard let deadline else { return 0 }
        return max(0, deadline.timeIntervalSince(now))
    }

    // UPDATE 2026-12-28: Pause freezes a running focus timer at its exact time left.
    /// While paused there is no deadline, so `tick` never ends the focus.
    @discardableResult
    mutating func pause(now: Date) -> Bool {
        guard canPause, !isPaused, let deadline else { return false }
        pausedRemaining = max(0, deadline.timeIntervalSince(now))
        self.deadline = nil
        return true
    }

    // UPDATE 2026-12-28: Resume continues from the exact time left when paused.
    /// The start time moves forward by the paused time, so progress stays right.
    @discardableResult
    mutating func resume(now: Date) -> Bool {
        guard phase == .focusing, let remaining = pausedRemaining else { return false }
        pausedRemaining = nil
        let newDeadline = now.addingTimeInterval(remaining)
        deadline = newDeadline
        if let phaseDuration { phaseStartedAt = newDeadline.addingTimeInterval(-phaseDuration) }
        return true
    }

    /// Explicitly abandons the current cycle, preserving settings and completed
    /// rounds. An abandoned fourth round therefore retries its long break.
    /// The normal break UI should not expose this as a skip action.
    // UPDATE 2026-12-20: Reset also clears the snooze flag — an abandoned cycle has nothing left to snooze.
    // UPDATE 2026-12-28: Reset also clears a pause.
    mutating func reset() {
        pausedRemaining = nil
        isSnoozed = false
        phase = .ready
        deadline = nil
        phaseStartedAt = nil
        phaseDuration = nil
        activeBreakMinutes = nil
        activeIsLongBreak = false
    }

    // UPDATE 2026-12-20: Snooze length now comes from the settings instead of a fixed 5 minutes.
    // UPDATE 2026-12-20: Emergency exit now pauses the break for 5 minutes instead of stopping the timer — before, the timer just stopped and no break came back.
    /// Only works during a break. The round stays unfinished and keeps its break
    /// length, so the same full break starts again when the 5 minutes are up.
    @discardableResult
    mutating func snooze(now: Date) -> Bool {
        guard phase == .breaking else { return false }
        isSnoozed = true
        begin(.focusing, duration: TimeInterval(snoozeMinutes * 60), now: now)
        return true
    }

    private mutating func begin(_ phase: Phase, duration: TimeInterval, now: Date) {
        self.phase = phase
        phaseStartedAt = now
        phaseDuration = duration
        deadline = now.addingTimeInterval(duration)
    }
}
