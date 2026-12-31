import AppKit
import ServiceManagement
import SwiftUI

@main
enum Fore2BreakApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class BreakWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) {}
    override func performClose(_ sender: Any?) {}
}

final class CirclePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CircleControl: NSView {
    var start: (() -> Void)?
    var didMove: (() -> Void)?
    private var downPoint = NSPoint.zero
    private var windowOrigin = NSPoint.zero
    private var dragged = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func accessibilityPerformPress() -> Bool { start?(); return true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.10, green: 0.23, blue: 0.20, alpha: 1).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 8, dy: 8)).fill()
        NSColor.white.withAlphaComponent(0.15).setStroke()
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 14, dy: 14))
        ring.lineWidth = 1
        ring.stroke()
        NSColor(calibratedRed: 0.94, green: 0.58, blue: 0.36, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 60, y: 56, width: 9, height: 9)).fill()
        let triangle = NSBezierPath()
        triangle.move(to: NSPoint(x: 36, y: 30))
        triangle.line(to: NSPoint(x: 36, y: 50))
        triangle.line(to: NSPoint(x: 51, y: 40))
        triangle.close()
        NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.90, alpha: 1).setFill()
        triangle.fill()
    }
    override func mouseDown(with event: NSEvent) {
        downPoint = NSEvent.mouseLocation
        windowOrigin = window?.frame.origin ?? .zero
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let delta = NSPoint(x: current.x - downPoint.x, y: current.y - downPoint.y)
        if hypot(delta.x, delta.y) > 4 { dragged = true }
        guard dragged, let window else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(current, $0.frame, false) } ?? NSScreen.main
        var origin = NSPoint(x: windowOrigin.x + delta.x, y: windowOrigin.y + delta.y)
        if let frame = screen?.visibleFrame {
            origin.x = min(max(origin.x, frame.minX), frame.maxX - window.frame.width)
            origin.y = min(max(origin.y, frame.minY), frame.maxY - window.frame.height)
        }
        window.setFrameOrigin(origin)
    }
    override func mouseUp(with event: NSEvent) {
        if dragged { didMove?() } else if bounds.insetBy(dx: 7, dy: 7).contains(convert(event.locationInWindow, from: nil)) { start?() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let model = AppModel()
    private var engine = SessionEngine()
    private var resumeGate = AutoResumeGate()
    private var loopEnabled = false
    private var breakSound: BreakSound = .defaultSound
    private var activityCount: () -> UInt64? = { ActivitySource.interactionCount() }
    private var awayDetector = AwayDetector()
    /// Set when focus was abandoned because the user stepped away; the next
    /// interaction restarts focus even with Loop off.
    private var awayResumePending = false
    private var callHold = CallHold()
    private var todayKey: () -> String = { DailyRounds.dayKey(for: Date()) }
    private lazy var dailyRounds = DailyRounds(day: todayKey())
    /// Focus length of the round in progress, counted toward today when it completes.
    private var currentFocusMinutes = 0
    private var todayItem: NSMenuItem!
    private var lastCallCheck: Date?
    private var cachedCallInProgress = false
    private let breakCompletionSound = BreakCompletionSound()
    private lazy var playBreakCompletionSound: (BreakSound) -> Void = { [weak self] sound in
        _ = self?.breakCompletionSound.play(sound)
    }
    private let continuousClock = ContinuousClock()
    private let clockOrigin = ContinuousClock.now
    private let dateOrigin = Date()
    private var testAdvance: TimeInterval = 0
    private let testing = CommandLine.arguments.contains("--integration-test")
    private lazy var preferences: UserDefaults = testing
        ? UserDefaults(suiteName: "com.circlebreak.tests.\(UUID().uuidString)")! : .standard
    private var statusItem: NSStatusItem!
    // UPDATE 2026-12-20: The menu is kept here and shown only on right-click — a left-click on the indicator now opens the popup.
    private var statusMenu: NSMenu!
    private var stateItem: NSMenuItem!
    private var settingsItem: NSMenuItem!
    private var quitItem: NSMenuItem!
    private var setupWindow: NSWindow?
    private var circlePanel: CirclePanel?
    private var breakWindows: [BreakWindow] = []
    private var timer: Timer?
    private var keyMonitor: Any?
    private var previousPresentation: NSApplication.PresentationOptions = []
    private var emergencyStarted: ContinuousClock.Instant?
    private var previousApplication: NSRunningApplication?
    private var isExiting = false

    private var now: Date {
        let elapsed = clockOrigin.duration(to: continuousClock.now).components
        return dateOrigin.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18 + testAdvance)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let focus = preferences.object(forKey: "focusMinutes") as? Int ?? 20
        let pause = preferences.object(forKey: "breakMinutes") as? Int ?? 3
        // UPDATE 2026-12-20: Load the saved long break and emergency snooze lengths — new settings in the popup.
        let longBreak = preferences.object(forKey: "longBreakMinutes") as? Int ?? SessionEngine.defaultLongBreakMinutes
        let snooze = preferences.object(forKey: "snoozeMinutes") as? Int ?? SessionEngine.defaultSnoozeMinutes
        engine = SessionEngine(focusMinutes: focus, breakMinutes: pause, longBreakMinutes: longBreak, snoozeMinutes: snooze)
        // Keep today's rounds across relaunches; a new day starts at zero.
        dailyRounds = DailyRounds(day: preferences.string(forKey: "roundsDay") ?? todayKey(),
                                  rounds: preferences.integer(forKey: "roundsToday"),
                                  focusMinutes: preferences.integer(forKey: "focusMinutesToday"))
        dailyRounds.roll(to: todayKey())
        engine.restoreCompletedRounds(dailyRounds.rounds)
        saveDailyRounds()
        model.focusMinutes = engine.focusMinutes
        model.breakMinutes = engine.breakMinutes
        model.longBreakMinutes = engine.longBreakMinutes
        model.snoozeMinutes = engine.snoozeMinutes
        synchronizeModel(at: now)
        loopEnabled = preferences.bool(forKey: "loopEnabled")
        model.loopEnabled = loopEnabled
        breakSound = BreakSound(preference: preferences.string(forKey: "breakSound"))
        model.breakSound = breakSound
        configureMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wokeUp), name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wokeUp), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        if testing {
            DispatchQueue.main.async { self.runIntegrationTests() }
            return
        }
        if CommandLine.arguments.contains("--test-break-sound") {
            testBreakSound()
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-previews"), CommandLine.arguments.count > index + 1 {
            renderPreviews(at: CommandLine.arguments[index + 1])
            return
        }
        if CommandLine.arguments.contains("--preview-break") {
            model.remaining = 132
            model.breakDuration = 180
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 750), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Fore2Break · Break preview"
            window.contentView = NSHostingView(rootView: BreakView(model: model))
            window.isReleasedWhenClosed = false
            window.center()
            window.makeKeyAndOrderFront(nil)
            setupWindow = window
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let pulse = Timer(timeInterval: 0.2, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(pulse, forMode: .common)
        timer = pulse
        // UPDATE 2026-12-22: Show the popup when the user opens the app; stay quiet when it opens at login.
        // UPDATE 2026-12-20: Start quietly in the menu bar — the popup used to open on every launch.
        showSettingsOnLaunch(launchedAtLogin: wasLaunchedAtLogin)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if engine.phase != .breaking { showSettings(nil) }
        return false
    }

    func applicationDidResignActive(_ notification: Notification) {
        emergencyStarted = nil
        model.emergencyProgress = 0
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        engine.phase == .breaking && !isExiting ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        resumeGate.cancel()
        restoreDesktop()
        timer?.invalidate()
    }

    private func configureMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // UPDATE 2026-11-03: Start with the empty progress ring instead of the dotted circle — it fills up during focus.
        statusItem.button?.image = MenuBarIcon.ring(progress: 0)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let menu = NSMenu()
        menu.autoenablesItems = false
        stateItem = NSMenuItem(title: "Ready · click your circle", action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        todayItem = NSMenuItem(title: dailyRounds.summary, action: nil, keyEquivalent: "")
        todayItem.isEnabled = false
        menu.addItem(todayItem)
        menu.addItem(.separator())
        settingsItem = NSMenuItem(title: "Focus & break settings…", action: #selector(showSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let startItem = NSMenuItem(title: "Start focus", action: #selector(startFromMenu), keyEquivalent: "")
        startItem.target = self
        startItem.tag = 8
        menu.addItem(startItem)
        // UPDATE 2026-12-28: Pause / Resume for the running focus timer, right under Start focus.
        let pauseItem = NSMenuItem(title: "Pause timer", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        pauseItem.tag = 10
        menu.addItem(pauseItem)
        let showCircleItem = NSMenuItem(title: "Show start circle", action: #selector(revealCircle), keyEquivalent: "")
        showCircleItem.target = self
        showCircleItem.tag = 7
        menu.addItem(showCircleItem)
        menu.addItem(.separator())
        let loginItem = NSMenuItem(title: "Launch at login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.tag = 9
        menu.addItem(loginItem)
        menu.addItem(.separator())
        quitItem = NSMenuItem(title: "Quit Fore2Break", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        menu.delegate = self
        statusMenu = menu
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateMenu()
        refreshLaunchAtLoginItem()
    }

    // UPDATE 2026-12-20: Left-click the indicator to open or close the popup; right-click (or Control-click) for the menu.
    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true || engine.phase == .breaking {
            showStatusMenu()
        } else if let setupWindow, setupWindow.isVisible {
            saveSettingsAndClose()
        } else {
            showSettings(nil)
        }
    }

    // UPDATE 2026-12-20: Shows the menu under the indicator, then detaches it again so the next left-click opens the popup.
    private func showStatusMenu() {
        statusItem.menu = statusMenu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // UPDATE 2026-12-22: Opening the app yourself always shows the popup again; only an automatic launch at login stays quiet — users expected a double-click to open the settings.
    // UPDATE 2026-12-20: The popup opens by itself only on the very first launch — later launches show just the menu bar indicator.
    /// Returns true when the popup was opened.
    @discardableResult
    private func showSettingsOnLaunch(launchedAtLogin: Bool) -> Bool {
        guard !launchedAtLogin else { return false }
        showSettings(nil)
        return true
    }

    // UPDATE 2026-12-22: Tells whether macOS opened the app as a login item (Launch at login), not the user.
    private var wasLaunchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func menuWillOpen(_ menu: NSMenu) {
        // The user can also change this in System Settings › General › Login Items.
        refreshLaunchAtLoginItem()
    }

    private func refreshLaunchAtLoginItem() {
        guard let item = statusMenu?.item(withTag: 9) else { return }
        switch SMAppService.mainApp.status {
        case .enabled:
            item.state = .on
            item.toolTip = "Fore2Break opens automatically when you log in"
        case .requiresApproval:
            item.state = .mixed
            item.toolTip = "Allow Fore2Break in System Settings › General › Login Items"
        default:
            item.state = .off
            item.toolTip = "Open Fore2Break automatically when you log in"
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            NSLog("Fore2Break: could not change launch at login: %@", error.localizedDescription)
            SMAppService.openSystemSettingsLoginItems()
        }
        refreshLaunchAtLoginItem()
    }

    @objc func showSettings(_ sender: Any?) {
        guard engine.phase != .breaking else { return }
        resumeGate.cancel()
        circlePanel?.orderOut(nil)
        // UPDATE 2026-12-20: Bring a minimized popup back from the Dock when settings are opened again.
        if let setupWindow {
            if setupWindow.isMiniaturized { setupWindow.deminiaturize(nil) }
            setupWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return
        }
        model.focusMinutes = engine.focusMinutes
        model.breakMinutes = engine.breakMinutes
        // UPDATE 2026-12-20: Show the saved long break and snooze lengths when the popup opens.
        model.longBreakMinutes = engine.longBreakMinutes
        model.snoozeMinutes = engine.snoozeMinutes
        model.loopEnabled = loopEnabled
        model.breakSound = breakSound
        // UPDATE 2026-12-20: A normal window with a minimize button — the small utility panel only had a close button.
        // Full screen is left off on purpose: the popup is a fixed-size form.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SetupView.size), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Fore2Break"
        // UPDATE 2026-12-20: Hide the faint system title — the popup now shows its own Fore2Break title.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .canJoinAllApplications]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.backgroundColor = NSColor(calibratedRed: 0.97, green: 0.96, blue: 0.93, alpha: 1)
        window.contentView = NSHostingView(rootView: SetupView(
            model: model,
            save: { [weak self] in self?.saveSettingsAndClose(start: true) },
            preview: { [weak self] sound in _ = self?.breakCompletionSound.play(sound) },
            // UPDATE 2026-12-28: The logo in the popup pauses and resumes the timer.
            togglePause: { [weak self] in self?.togglePause() }
        ))
        if let frame = (circlePanel?.screen ?? NSScreen.main)?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 30 - SetupView.size.width, y: frame.maxY - 55))
        } else { window.center() }
        setupWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateMenu()
    }

    // UPDATE 2026-12-20: One place to put the popup away. Closes it instead of hiding it — so a minimized popup leaves the Dock too.
    private func dismissSetupWindow() {
        setupWindow?.close()
        setupWindow = nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === setupWindow { saveSettingsAndClose(); return false }
        return true
    }

    // UPDATE 2026-12-20: Typed long break and snooze numbers are pulled into range before saving — so a typo never blocks the other settings.
    // UPDATE 2026-12-20: Also saves the long break and emergency snooze lengths.
    private func saveSettingsAndClose(start: Bool = false) {
        model.longBreakMinutes = SessionEngine.clamp(model.longBreakMinutes, to: SessionEngine.longBreakRange)
        model.snoozeMinutes = SessionEngine.clamp(model.snoozeMinutes, to: SessionEngine.snoozeRange)
        engine.updateSettings(focusMinutes: model.focusMinutes, breakMinutes: model.breakMinutes,
                              longBreakMinutes: model.longBreakMinutes, snoozeMinutes: model.snoozeMinutes)
        loopEnabled = model.loopEnabled
        breakSound = model.breakSound
        preferences.set(engine.focusMinutes, forKey: "focusMinutes")
        preferences.set(engine.breakMinutes, forKey: "breakMinutes")
        preferences.set(engine.longBreakMinutes, forKey: "longBreakMinutes")
        preferences.set(engine.snoozeMinutes, forKey: "snoozeMinutes")
        preferences.set(loopEnabled, forKey: "loopEnabled")
        preferences.set(breakSound.rawValue, forKey: "breakSound")
        dismissSetupWindow()
        if engine.phase == .ready {
            if start { startFocus() } else { showCircle() }
        }
        updateMenu()
    }

    @objc private func revealCircle() {
        if engine.phase == .ready { showCircle() }
    }

    // UPDATE 2026-12-28: Pauses the focus timer at its exact time left, or resumes it from there — used by the menu and the popup's logo.
    @objc private func togglePause() {
        if engine.isPaused {
            guard engine.resume(now: now) else { return }
            // Time spent paused is not "away" time, so start watching for activity afresh.
            awayDetector.reset(activityCount: activityCount(), now: now)
        } else {
            guard engine.pause(now: now) else { return }
        }
        synchronizeModel(at: now)
        updateMenu()
    }

    @objc private func startFromMenu() {
        guard engine.phase == .ready else { return }
        if setupWindow != nil { saveSettingsAndClose(start: true) } else { startFocus() }
    }

    private func showCircle() {
        guard !loopEnabled, setupWindow == nil else { circlePanel?.orderOut(nil); return }
        guard engine.phase == .ready, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let panel: CirclePanel
        if let existing = circlePanel { panel = existing } else {
            panel = CirclePanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications]
            panel.isReleasedWhenClosed = false
            let circle = CircleControl(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
            circle.start = { [weak self] in self?.startFocus() }
            circle.didMove = { [weak self] in self?.rememberCirclePosition() }
            panel.contentView = circle
            let visible = screen.visibleFrame
            var origin = NSPoint(x: visible.maxX - 106, y: visible.maxY - 124)
            if preferences.object(forKey: "circleX") != nil {
                origin = NSPoint(x: preferences.double(forKey: "circleX"), y: preferences.double(forKey: "circleY"))
            }
            panel.setFrameOrigin(origin)
            circlePanel = panel
        }
        clampCircleToScreens()
        panel.contentView?.toolTip = resumeGate.isArmed
            ? "Move, click, scroll, or press a key to resume \(engine.focusMinutes) minutes of focus"
            : "Start \(engine.focusMinutes) minutes of focus · drag to move"
        panel.contentView?.setAccessibilityLabel("Start a \(engine.focusMinutes) minute focus session")
        panel.orderFrontRegardless()
    }

    private func rememberCirclePosition() {
        guard let origin = circlePanel?.frame.origin else { return }
        preferences.set(origin.x, forKey: "circleX")
        preferences.set(origin.y, forKey: "circleY")
    }

    private func clampCircleToScreens() {
        guard let panel = circlePanel, let fallback = NSScreen.main ?? NSScreen.screens.first else { return }
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(panel.frame) } ?? fallback
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: min(max(panel.frame.minX, visible.minX), visible.maxX - 80), y: min(max(panel.frame.minY, visible.minY), visible.maxY - 80)))
    }

    private func startFocus() {
        guard engine.start(now: now) else { return }
        currentFocusMinutes = engine.focusMinutes
        resumeGate.cancel()
        awayResumePending = false
        callHold.reset()
        awayDetector.reset(activityCount: activityCount(), now: now)
        circlePanel?.orderOut(nil)
        dismissSetupWindow()
        synchronizeModel(at: now)
        updateMenu()
    }

    private func synchronizeModel(at instant: Date) {
        model.phase = engine.phase
        model.remaining = engine.remainingSeconds(now: instant)
        model.roundNumber = engine.currentRound
        model.completedRounds = engine.completedRounds
        model.isLongBreak = engine.isLongBreak
        // UPDATE 2026-12-28: The popup's logo button needs to know if the timer is paused or can be.
        model.isPaused = engine.isPaused
        model.canPause = engine.canPause
        if engine.phase == .breaking {
            model.breakDuration = engine.phaseDuration ?? Double(engine.breakMinutes * 60)
        }
    }

    @objc private func tick() {
        let instant = now
        checkForAway(at: instant)
        // UPDATE 2026-12-30: A timer left paused into a new day goes back to the start — before, it stayed frozen on yesterday's time.
        // UPDATE 2026-12-20: Reset today's count at midnight in every phase — before, it only reset while idle, so a round running at 12 a.m. kept yesterday's count.
        let wasPaused = engine.isPaused
        if dailyRounds.startNewDayIfNeeded(today: todayKey(), engine: &engine) {
            saveDailyRounds()
            if wasPaused && engine.phase == .ready { returnToStartAfterOvernightPause() }
        }
        let transition = holdBreakForCall(at: instant) ? nil : engine.tick(now: instant)
        synchronizeModel(at: instant)
        if transition == .focusEnded { beginBreak() }
        if transition == .breakEnded {
            // A round finishing after midnight starts the new day's count.
            if dailyRounds.recordRound(today: todayKey(), focusMinutes: currentFocusMinutes) { engine.restoreCompletedRounds(dailyRounds.rounds) }
            saveDailyRounds()
            synchronizeModel(at: instant)
            finishBreak()
            // Only a naturally completed countdown signals a return to work.
            // Emergency exit also restores the desktop, but must stay silent.
            if breakSound != .none { playBreakCompletionSound(breakSound) }
        }
        if engine.phase == .ready, setupWindow == nil, loopEnabled || awayResumePending, resumeGate.isArmed,
           resumeGate.consume(activityCount: activityCount()) {
            startFocus()
        }
        if let start = emergencyStarted, engine.phase == .breaking {
            let elapsed = start.duration(to: continuousClock.now).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            model.emergencyProgress = min(1, seconds / 3)
            if seconds >= 3 { emergencyExit() }
        }
        updateMenu()
    }

    // UPDATE 2026-12-30: New — after a pause is cleared at midnight, show the start circle, or with Loop on, wait for activity like after a break.
    private func returnToStartAfterOvernightPause() {
        resumeGate.cancel()
        awayResumePending = false
        if loopEnabled { resumeGate.arm(activityCount: activityCount()) }
        showCircle()
    }

    private func saveDailyRounds() {
        preferences.set(dailyRounds.day, forKey: "roundsDay")
        preferences.set(dailyRounds.rounds, forKey: "roundsToday")
        preferences.set(dailyRounds.focusMinutes, forKey: "focusMinutesToday")
    }

    /// Time away from the Mac during focus already rests the eyes, so it should
    /// not be followed by a break screen. Away means no input for at least
    /// 5 minutes, or for the round's break length if that is longer.
    /// The abandoned round is not counted; focus restarts when the user returns.
    private func checkForAway(at instant: Date) {
        // UPDATE 2026-12-28: No away check while paused — the user chose to stop the timer.
        guard !testing, engine.phase == .focusing, !engine.isPaused else { return }
        let threshold = TimeInterval(max(5, engine.activeBreakMinutes ?? engine.breakMinutes) * 60)
        let count = activityCount()
        switch awayDetector.observe(activityCount: count, now: instant, threshold: threshold,
                                    presenceHeld: ActivitySource.displayKeptAwake() || callInProgress(at: instant)) {
        case .present:
            return
        case .returned:
            engine.reset()
            startFocus()
        case .away:
            engine.reset()
            resumeGate.arm(activityCount: count)
            awayResumePending = resumeGate.isArmed
            synchronizeModel(at: instant)
            if !awayResumePending { showCircle() }
        }
    }

    /// A break due during a video call waits until the call ends, at most
    /// `CallHold.maximumDelay`. The engine starts a full break whenever it is
    /// next ticked, so skipping its tick cannot shorten the break.
    private func holdBreakForCall(at instant: Date) -> Bool {
        guard !testing, engine.phase == .focusing,
              let deadline = engine.deadline, instant >= deadline else { return false }
        return callHold.shouldHold(callInProgress: callInProgress(at: instant), now: instant)
    }

    /// Device checks are cheap but not free, so poll them at most once a second.
    private func callInProgress(at instant: Date) -> Bool {
        if let lastCallCheck, instant.timeIntervalSince(lastCallCheck) < 1 { return cachedCallInProgress }
        lastCallCheck = instant
        cachedCallInProgress = CallSource.callInProgress()
        return cachedCallInProgress
    }

    // UPDATE 2026-11-03: Menu bar now reads "<time> F1B" with an icon per state (filling ring, leaf, moon, phone) — easier to read at a glance.
    private func updateMenu() {
        guard statusItem != nil else { return }
        let round = "R: \(engine.currentRound)"
        // Rounds start at 1. While waiting between rounds, show the next one.
        let label = MenuBarIcon.roundLabel(engine.phase == .ready ? engine.upcomingRound : engine.currentRound)
        switch engine.phase {
        case .ready:
            statusItem.button?.title = " Ready \(label)"
            setMenuBarIcon("ring-0") { MenuBarIcon.ring(progress: 0) }
            if awayResumePending && resumeGate.isArmed {
                statusItem.button?.title = " Away \(label)"
                setMenuBarIcon("away") { MenuBarIcon.symbol("moon.zzz", description: "Away") }
                statusItem.button?.toolTip = "Fore2Break · you stepped away, so focus restarts when you return"
                stateItem.title = "Away · \(engine.focusMinutes) min focus restarts when you return"
            } else if resumeGate.isArmed {
                statusItem.button?.toolTip = "Fore2Break · your next interaction starts \(engine.focusMinutes) minutes of focus"
                stateItem.title = "\(round) completed · Loop is waiting for you"
            } else if loopEnabled {
                statusItem.button?.toolTip = "Fore2Break · use Start focus or settings in this menu"
                stateItem.title = "\(round) completed · choose Start focus to begin"
            } else {
                statusItem.button?.toolTip = "Fore2Break · click the floating circle to focus"
                stateItem.title = "\(round) completed · \(engine.focusMinutes) min focus / \(engine.breakMinutes) min break"
            }
        // UPDATE 2026-12-28: A paused timer shows its frozen time with a pause icon.
        case .focusing where engine.isPaused:
            let remaining = BreakView.timeString(engine.remainingSeconds(now: now))
            statusItem.button?.title = " \(remaining) \(label)"
            setMenuBarIcon("paused") { MenuBarIcon.symbol("pause.circle", description: "Paused") }
            statusItem.button?.toolTip = "Fore2Break · \(round) · paused with \(remaining) left"
            stateItem.title = "\(round) · Paused · \(remaining) left"
        case .focusing where callHold.isHolding:
            let limit = BreakView.timeString(Int(ceil(callHold.remainingDelay(now: now))))
            statusItem.button?.title = " On a call \(label)"
            setMenuBarIcon("call") { MenuBarIcon.symbol("phone.fill", description: "On a call") }
            statusItem.button?.toolTip = "Fore2Break · your break starts when the call ends, or in \(limit)"
            stateItem.title = "\(round) · Break waits for your call · at most \(limit)"
        // UPDATE 2026-12-20: Show "Snoozed" after an emergency exit — so the user knows the break returns soon.
        case .focusing where engine.isSnoozed:
            let remaining = BreakView.timeString(engine.remainingSeconds(now: now))
            statusItem.button?.title = " \(remaining) \(label)"
            setMenuBarIcon("snoozed") { MenuBarIcon.symbol("hourglass", description: "Break snoozed") }
            statusItem.button?.toolTip = "Fore2Break · \(round) · break snoozed, it comes back in \(remaining)"
            stateItem.title = "\(round) · Break snoozed · back in \(remaining)"
        case .focusing:
            let remaining = BreakView.timeString(engine.remainingSeconds(now: now))
            statusItem.button?.title = " \(remaining) \(label)"
            // Redraw the ring in 2% steps, not on every 0.2-second tick.
            let step = Int((focusProgress * 50).rounded(.down))
            setMenuBarIcon("ring-\(step)") { MenuBarIcon.ring(progress: Double(step) / 50) }
            statusItem.button?.toolTip = "Fore2Break · \(round) · break in \(remaining)"
            // UPDATE 2026-12-20: Long break length in the menu comes from the settings.
            stateItem.title = "\(round) · Focusing · \(engine.isLongBreak ? "\(engine.activeBreakMinutes ?? engine.longBreakMinutes)-min long break next" : "break in " + remaining)"
        case .breaking:
            let remaining = BreakView.timeString(engine.remainingSeconds(now: now))
            statusItem.button?.title = " \(remaining) \(label)"
            setMenuBarIcon("break") { MenuBarIcon.symbol("leaf.fill", description: "On a break") }
            statusItem.button?.toolTip = "Fore2Break · \(round) · \(engine.isLongBreak ? "Long break" : "Break")"
            // UPDATE 2026-12-20: Long break length in the menu comes from the settings.
            stateItem.title = "\(round) · \(engine.isLongBreak ? "\(engine.activeBreakMinutes ?? engine.longBreakMinutes)-minute long break" : "Taking a break")"
        }
        todayItem.title = dailyRounds.summary
        settingsItem.isEnabled = engine.phase != .breaking
        quitItem.isEnabled = engine.phase != .breaking
        statusMenu?.item(withTag: 7)?.isEnabled = engine.phase == .ready && !loopEnabled && setupWindow == nil
        statusMenu?.item(withTag: 8)?.isEnabled = engine.phase == .ready
        // UPDATE 2026-12-28: Pause item reads "Resume timer" while paused, and only works during focus.
        if let pauseItem = statusMenu?.item(withTag: 10) {
            pauseItem.title = engine.isPaused ? "Resume timer" : "Pause timer"
            pauseItem.isEnabled = engine.isPaused || (engine.canPause && !callHold.isHolding)
        }
    }

    // UPDATE 2026-11-03: Helpers for the new menu bar icon — only swap the image when it actually changes.
    private var menuBarIconKey = ""

    private func setMenuBarIcon(_ key: String, _ make: () -> NSImage?) {
        guard key != menuBarIconKey, let image = make() else { return }
        menuBarIconKey = key
        statusItem.button?.image = image
    }

    /// How much of the current focus has passed, from 0 to 1.
    private var focusProgress: Double {
        // UPDATE 2026-12-28: Based on time left, so the ring stays still while paused.
        guard engine.phase == .focusing, let duration = engine.phaseDuration, duration > 0 else { return 0 }
        return min(1, max(0, 1 - engine.remainingTime(now: now) / duration))
    }

    private func beginBreak() {
        previousApplication = NSWorkspace.shared.frontmostApplication
        circlePanel?.orderOut(nil)
        dismissSetupWindow()
        // A break ends editing. Unsubmitted choices must not affect its cycle.
        model.focusMinutes = engine.focusMinutes
        model.breakMinutes = engine.breakMinutes
        // UPDATE 2026-12-20: Reset unsaved long break/snooze edits too — the break screen shows the saved snooze length.
        model.longBreakMinutes = engine.longBreakMinutes
        model.snoozeMinutes = engine.snoozeMinutes
        model.loopEnabled = loopEnabled
        model.breakSound = breakSound
        model.breakDuration = engine.phaseDuration ?? Double(engine.breakMinutes * 60)
        previousPresentation = NSApp.presentationOptions
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, self.engine.phase == .breaking else { return event }
            let required: NSEvent.ModifierFlags = [.control, .option, .command]
            let modifiersHeld = event.modifierFlags.intersection(required) == required
            if event.type == .keyDown, event.keyCode == 14, modifiersHeld, !event.isARepeat {
                self.emergencyStarted = self.continuousClock.now
            } else if (event.type == .keyUp && event.keyCode == 14) || !modifiersHeld {
                self.emergencyStarted = nil
                self.model.emergencyProgress = 0
            }
            return nil
        }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]
        createBreakWindows()
    }

    private func createBreakWindows() {
        breakWindows.forEach { $0.orderOut(nil); $0.close() }
        breakWindows.removeAll()
        guard engine.phase == .breaking else { return }
        for screen in NSScreen.screens {
            let window = BreakWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.18, blue: 0.16, alpha: 1)
            window.isOpaque = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.isMovable = false
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications]
            window.contentView = NSHostingView(rootView: BreakView(model: model))
            breakWindows.append(window)
            window.orderFrontRegardless()
        }
        let target = breakWindows.first { $0.screen == NSScreen.main } ?? breakWindows.first
        target?.makeKeyAndOrderFront(nil)
    }

    private func finishBreak(allowAutomaticResume: Bool = true) {
        restoreDesktop()
        resumeGate.cancel()
        if allowAutomaticResume && loopEnabled {
            resumeGate.arm(activityCount: activityCount())
        }
        if !testing { previousApplication?.activate(options: []) }
        previousApplication = nil
        showCircle()
    }

    private func restoreDesktop() {
        emergencyStarted = nil
        model.emergencyProgress = 0
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        breakWindows.forEach { $0.orderOut(nil); $0.close() }
        breakWindows.removeAll()
        NSApp.presentationOptions = previousPresentation
    }

    // UPDATE 2026-12-20: Emergency exit now gives 5 extra minutes, then the break comes back — before, it stopped the timer for good.
    private func emergencyExit() {
        resumeGate.cancel()
        awayResumePending = false
        callHold.reset()
        awayDetector.reset(activityCount: activityCount(), now: now)
        if !engine.snooze(now: now) { engine.reset() }
        synchronizeModel(at: now)
        finishBreak(allowAutomaticResume: false)
        updateMenu()
    }

    @objc private func wokeUp() { tick() }
    @objc private func displaysChanged() {
        tick()
        if engine.phase == .breaking { createBreakWindows() } else { clampCircleToScreens() }
    }
    @objc private func quit() {
        guard engine.phase != .breaking else { return }
        resumeGate.cancel()
        isExiting = true
        NSApp.terminate(nil)
    }

    // UPDATE 2026-12-20: The popup is drawn through a real window, and the website's hero image (overview.png) is rendered too — so every screenshot shows the current app.
    private func renderPreviews(at path: String) {
        do {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // ImageRenderer can't draw text fields (they come out as blank boxes), so the popup
            // is drawn by putting it in an off-screen window and copying the pixels.
            @MainActor func snapshot<V: View>(_ content: V, size: CGSize, scale: CGFloat = 2) throws -> NSBitmapImageRep {
                let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
                host.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.orderFrontRegardless()
                RunLoop.current.run(until: Date().addingTimeInterval(0.5)) // lets the number fields fill in
                defer { window.orderOut(nil) }
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                                                    pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                else { throw NSError(domain: "Preview", code: 2) }
                bitmap.size = size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                return bitmap
            }
            @MainActor func saveSnapshot<V: View>(_ content: V, size: CGSize, name: String) throws {
                try snapshot(content, size: size).representation(using: .png, properties: [:])!
                    .write(to: folder.appendingPathComponent(name))
            }
            @MainActor func save<V: View>(_ content: V, name: String, scale: Double = 1.5) throws {
                let renderer = ImageRenderer(content: content)
                renderer.scale = scale
                guard let cgImage = renderer.cgImage else { throw NSError(domain: "Preview", code: 1) }
                try NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])!
                    .write(to: folder.appendingPathComponent(name))
            }
            model.phase = .ready
            model.focusMinutes = 20
            model.breakMinutes = 3
            model.loopEnabled = false
            model.breakSound = .defaultSound
            model.longBreakMinutes = SessionEngine.defaultLongBreakMinutes
            model.snoozeMinutes = SessionEngine.defaultSnoozeMinutes
            try saveSnapshot(SetupView(model: model, save: {}), size: SetupView.size, name: "setup.png")
            let setupImage = NSImage(size: SetupView.size)
            setupImage.addRepresentation(try snapshot(SetupView(model: model, save: {}), size: SetupView.size))
            model.phase = .breaking
            model.roundNumber = 1
            model.completedRounds = 0
            model.isLongBreak = false
            model.remaining = 132
            model.breakDuration = 180
            try save(BreakView(model: model).frame(width: 1060, height: 750), name: "break.png")
            try save(BreakView(model: model).frame(width: 1060, height: 620), name: "break-compact.png", scale: 1)
            let breakImage = NSImage(size: NSSize(width: 1060, height: 750))
            breakImage.addRepresentation(try snapshot(BreakView(model: model), size: CGSize(width: 1060, height: 750)))
            try saveSnapshot(OverviewArt(setup: setupImage, breakScreen: breakImage),
                             size: OverviewArt.size, name: "overview.png")
            model.roundNumber = 4
            model.completedRounds = 3
            model.isLongBreak = true
            model.remaining = 600
            model.breakDuration = 600
            try save(BreakView(model: model).frame(width: 1060, height: 750), name: "break-long.png")

            // Render the actual menu-bar control with a representative fourth round.
            engine = SessionEngine()
            var previewDate = now
            for _ in 0..<3 {
                engine.start(now: previewDate)
                previewDate = previewDate.addingTimeInterval(1200)
                engine.tick(now: previewDate)
                previewDate = previewDate.addingTimeInterval(180)
                engine.tick(now: previewDate)
            }
            engine.start(now: now)
            testAdvance += 743
            updateMenu()
            if let button = statusItem.button {
                // Use the real status title and its font in a readable menu-bar preview.
                // UPDATE 2026-11-03: Preview shows the real menu bar icon (filling ring) instead of a fixed symbol.
                try save(HStack(spacing: 7) {
                    Image(nsImage: button.image ?? MenuBarIcon.ring(progress: 0)).renderingMode(.template)
                        .resizable().frame(width: 17, height: 17)
                    Text(button.title.trimmingCharacters(in: .whitespaces))
                        .font(Font(button.font ?? .monospacedDigitSystemFont(ofSize: 12, weight: .regular)))
                }.foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color(red: 0.52, green: 0.52, blue: 0.53)), name: "menu-bar.png", scale: 3)
            }
            print("Rendered Fore2Break previews in \(path)")
        } catch {
            fputs("Preview failed: \(error)\n", stderr)
            exit(1)
        }
        isExiting = true
        NSApp.terminate(nil)
    }

    // UPDATE 2026-12-20: Integration tests for the long break and emergency snooze settings in the popup.
    private func runCustomLengthTests(_ check: (Bool, String) -> Void) {
        engine = SessionEngine()
        dailyRounds = DailyRounds(day: todayKey())
        loopEnabled = false
        resumeGate.cancel()
        showSettings(nil)
        check(model.longBreakMinutes == 10 && model.snoozeMinutes == 5, "popup shows default long break and snooze")
        model.focusMinutes = 10
        model.breakMinutes = 2
        model.longBreakMinutes = 15
        model.snoozeMinutes = 2
        model.loopEnabled = false
        saveSettingsAndClose()
        check(engine.longBreakMinutes == 15 && engine.snoozeMinutes == 2, "saving applies long break and snooze")
        check(preferences.integer(forKey: "longBreakMinutes") == 15 && preferences.integer(forKey: "snoozeMinutes") == 2,
              "long break and snooze are saved")
        showSettings(nil)
        check(model.longBreakMinutes == 15 && model.snoozeMinutes == 2, "reopening the popup shows saved values")
        model.longBreakMinutes = 20
        model.snoozeMinutes = 10
        saveSettingsAndClose(start: false)
        showSettings(nil)
        model.longBreakMinutes = 15
        model.snoozeMinutes = 2
        saveSettingsAndClose()

        for _ in 1...3 {
            startFocus()
            testAdvance += 601
            tick()
            check(engine.phaseDuration == 120 && !model.isLongBreak, "rounds 1-3 keep the short break")
            testAdvance += 121
            tick()
        }
        showSettings(nil)
        model.longBreakMinutes = 8
        startFocus()
        check(setupWindow == nil, "starting focus closes the popup")
        testAdvance += 601
        tick()
        check(engine.phaseDuration == 900 && model.isLongBreak && model.breakDuration == 900, "round 4 uses the chosen 15-minute long break")
        check(model.longBreakMinutes == 15, "an unsaved long break edit is thrown away")
        check(stateItem.title.contains("15-minute long break"), "menu shows the chosen long break length")
        check(model.snoozeMinutes == 2, "break screen knows the chosen snooze length")
        emergencyExit()
        check(engine.isSnoozed && engine.phaseDuration == 120, "emergency exit uses the chosen 2-minute snooze")
        testAdvance += 119
        tick()
        check(engine.phase == .focusing, "break does not return before the chosen snooze ends")
        testAdvance += 2
        tick()
        check(engine.phase == .breaking && engine.phaseDuration == 900, "long break returns in full after the snooze")
        testAdvance += 901
        tick()
        check(engine.phase == .ready && engine.completedRounds == 4, "long break completes round 4")

        // UPDATE 2026-12-20: Typed numbers: any value in range is kept, out-of-range values are pulled in on save.
        showSettings(nil)
        model.longBreakMinutes = 12
        model.snoozeMinutes = 7
        saveSettingsAndClose()
        check(engine.longBreakMinutes == 12 && engine.snoozeMinutes == 7, "any typed number in range is saved")
        showSettings(nil)
        model.focusMinutes = 25
        model.longBreakMinutes = 99
        model.snoozeMinutes = 0
        saveSettingsAndClose()
        check(engine.longBreakMinutes == 60 && engine.snoozeMinutes == 1 && engine.focusMinutes == 25,
              "out-of-range numbers are pulled into range and other settings still save")
        check(preferences.integer(forKey: "longBreakMinutes") == 60 && preferences.integer(forKey: "snoozeMinutes") == 1,
              "the in-range numbers are what gets saved")

        preferences.set(0, forKey: "longBreakMinutes")
        preferences.set(99, forKey: "snoozeMinutes")
        let reopened = SessionEngine(longBreakMinutes: preferences.integer(forKey: "longBreakMinutes"),
                                     snoozeMinutes: preferences.integer(forKey: "snoozeMinutes"))
        check(reopened.longBreakMinutes == 10 && reopened.snoozeMinutes == 5, "bad saved values fall back to defaults")
    }

    // UPDATE 2026-12-20: Integration tests for 12 a.m. — today's count must reset at midnight in every state, not only when idle.
    // UPDATE 2026-12-28: Integration tests for pausing from the menu bar menu and from the popup's logo.
    private func runPauseTests(_ check: (Bool, String) -> Void) {
        engine = SessionEngine()
        dailyRounds = DailyRounds(day: todayKey())
        loopEnabled = false
        model.loopEnabled = false
        resumeGate.cancel()
        dismissSetupWindow()
        updateMenu()
        let pauseItem = statusMenu.item(withTag: 10)
        check(pauseItem?.isEnabled == false, "pause is off before focus starts")

        // From the menu bar menu.
        startFocus()
        testAdvance += 456
        tick()
        check(pauseItem?.isEnabled == true && pauseItem?.title == "Pause timer", "menu offers Pause during focus")
        if let pauseItem { NSApp.sendAction(pauseItem.action!, to: pauseItem.target, from: pauseItem) }
        check(engine.isPaused && model.isPaused && model.remaining == 744, "menu Pause freezes the timer at 12:24")
        check(pauseItem?.title == "Resume timer" && pauseItem?.isEnabled == true, "menu then offers Resume")
        check(statusItem.button?.title.contains("12:24") == true && stateItem.title.contains("Paused"), "menu bar shows the paused time")
        testAdvance += 3600
        tick()
        check(engine.phase == .focusing && model.remaining == 744 && breakWindows.isEmpty, "an hour paused never starts a break")
        if let pauseItem { NSApp.sendAction(pauseItem.action!, to: pauseItem.target, from: pauseItem) }
        check(!engine.isPaused && model.remaining == 744 && pauseItem?.title == "Pause timer", "menu Resume continues from 12:24")
        testAdvance += 700
        tick()
        check(engine.phase == .focusing && model.remaining == 44, "the timer counts down again after resume")

        // From the popup's logo.
        showSettings(nil)
        let popup = (setupWindow?.contentView as? NSHostingView<SetupView>)?.rootView
        check(popup != nil && model.canPause && !model.isPaused, "popup logo can pause during focus")
        popup?.togglePause()
        check(engine.isPaused && model.isPaused, "clicking the popup logo pauses")
        testAdvance += 600
        tick()
        check(model.remaining == 44, "the popup shows the frozen time")
        popup?.togglePause()
        check(!engine.isPaused && !model.isPaused, "clicking the resume logo resumes")
        saveSettingsAndClose()
        testAdvance += 43
        tick()
        check(engine.phase == .focusing, "no break before the resumed time runs out")
        testAdvance += 1.1
        tick()
        check(engine.phase == .breaking && !breakWindows.isEmpty, "the break starts when the resumed time runs out")
        check(pauseItem?.isEnabled == false && !model.canPause, "a break cannot be paused")
        emergencyExit()
        check(engine.isSnoozed && pauseItem?.isEnabled == false, "an emergency snooze cannot be paused")
        engine.reset()
        synchronizeModel(at: now)
        updateMenu()
        check(pauseItem?.isEnabled == false && pauseItem?.title == "Pause timer", "pause resets when the timer stops")
    }

    private func runMidnightTests(_ check: (Bool, String) -> Void) {
        var fakeDay = "2026-12-20"
        todayKey = { fakeDay }
        engine = SessionEngine()
        dailyRounds = DailyRounds(day: fakeDay)
        loopEnabled = false
        model.loopEnabled = false
        resumeGate.cancel()
        func completeRound() {
            startFocus()
            testAdvance += Double(engine.focusMinutes * 60) + 1
            tick()
            testAdvance += (engine.phaseDuration ?? 0) + 1
            tick()
        }
        func isFreshDay(_ message: String) {
            check(dailyRounds.day == fakeDay && dailyRounds.rounds == 0 && dailyRounds.focusMinutes == 0, "\(message): count is zero")
            check(engine.completedRounds == 0 && todayItem.title == "Today: no rounds yet", "\(message): menu says no rounds yet")
            check(preferences.string(forKey: "roundsDay") == fakeDay && preferences.integer(forKey: "roundsToday") == 0, "\(message): new day is saved")
        }

        completeRound(); completeRound()
        check(dailyRounds.rounds == 2 && engine.completedRounds == 2, "midnight setup: two rounds today")

        // 1. Midnight while idle.
        fakeDay = "2026-12-21"
        tick()
        isFreshDay("midnight while idle")
        check(statusItem.button?.title.hasSuffix(" F1B") == true, "midnight while idle: next round is 1")

        // 2. Midnight in the middle of focus: resets right away, focus keeps going.
        completeRound(); completeRound()
        startFocus()
        let focusDeadline = engine.deadline
        testAdvance += 600
        fakeDay = "2026-12-22"
        tick()
        check(engine.phase == .focusing && engine.deadline == focusDeadline, "midnight during focus: timer keeps going")
        isFreshDay("midnight during focus")
        check(model.roundNumber == 1 && statusItem.button?.title.hasSuffix(" F1B") == true, "midnight during focus: shows round 1")
        testAdvance += 601
        tick()
        testAdvance += 181
        tick()
        check(dailyRounds.rounds == 1 && engine.completedRounds == 1 && dailyRounds.focusMinutes == 20,
              "a round crossing midnight is the new day's first round")

        // 3. Midnight during a break: resets, but the break is not cut short.
        startFocus()
        testAdvance += 1201
        tick()
        let breakDeadline = engine.deadline
        fakeDay = "2026-12-23"
        tick()
        check(engine.phase == .breaking && engine.deadline == breakDeadline && !breakWindows.isEmpty, "midnight during break: break keeps going")
        isFreshDay("midnight during break")
        check(model.roundNumber == 1, "midnight during break: shows round 1")
        testAdvance += 181
        tick()
        check(dailyRounds.rounds == 1 && engine.completedRounds == 1, "break finishing after midnight counts once")

        // 4. Midnight during a long break: still the full 10 minutes.
        completeRound(); completeRound()
        startFocus()
        testAdvance += 1201
        tick()
        check(engine.phaseDuration == 600 && model.isLongBreak, "round four gets the long break")
        fakeDay = "2026-12-24"
        tick()
        isFreshDay("midnight during long break")
        check(engine.phase == .breaking && engine.phaseDuration == 600 && model.isLongBreak, "midnight keeps the earned long break")
        testAdvance += 601
        tick()
        check(dailyRounds.rounds == 1 && engine.completedRounds == 1, "long break after midnight counts as round 1")
        startFocus()
        testAdvance += 1201
        tick()
        check(engine.phaseDuration == 180 && !model.isLongBreak, "the next round after midnight has a short break")
        testAdvance += 181
        tick()

        // 5. Midnight during an emergency snooze.
        startFocus()
        testAdvance += 1201
        tick()
        emergencyExit()
        fakeDay = "2026-12-25"
        tick()
        check(engine.isSnoozed, "midnight during snooze: still snoozed")
        isFreshDay("midnight during snooze")
        testAdvance += Double(engine.snoozeMinutes * 60) + 1
        tick()
        check(engine.phase == .breaking, "snoozed break comes back after midnight")
        testAdvance += 181
        tick()
        check(dailyRounds.rounds == 1 && engine.completedRounds == 1, "snoozed round counts for the new day")

        // 6. Mac asleep across midnight during focus.
        completeRound()
        startFocus()
        testAdvance += 8 * 3600
        fakeDay = "2026-12-26"
        wokeUp()
        check(engine.phase == .breaking && engine.phaseDuration == 180, "waking after midnight starts a full break")
        isFreshDay("asleep across midnight")
        testAdvance += 181
        tick()
        check(dailyRounds.rounds == 1, "the round that slept across midnight counts once")

        // 7. Several days skipped while idle.
        completeRound()
        fakeDay = "2026-12-29"
        tick()
        isFreshDay("several days later")

        // 8. Many ticks after midnight never reset twice.
        completeRound()
        for _ in 0..<5 { tick() }
        check(dailyRounds.rounds == 1 && engine.completedRounds == 1, "later ticks on the same day keep the count")

        // UPDATE 2026-12-30: A timer left paused overnight starts over on the new day.
        // 10. Paused at night, opened the next morning.
        completeRound()
        startFocus()
        testAdvance += 456
        togglePause()
        check(engine.isPaused && model.remaining == 744, "overnight setup: paused at 12:24")
        testAdvance += 9 * 3600
        fakeDay = "2026-12-30"
        tick()
        isFreshDay("paused overnight")
        check(engine.phase == .ready && !engine.isPaused && !model.isPaused, "a timer paused overnight starts over")
        check(statusItem.button?.title.hasSuffix(" F1B") == true && statusItem.button?.title.contains("12:24") == false,
              "paused overnight: menu bar shows a fresh round 1")
        let pauseItem = statusMenu?.item(withTag: 10)
        check(pauseItem?.title == "Pause timer" && pauseItem?.isEnabled == false, "paused overnight: nothing left to resume")
        check(circlePanel?.isVisible == true, "paused overnight: the start circle is back")
        startFocus()
        check(engine.phase == .focusing && model.remaining == engine.focusMinutes * 60, "the next start is a full focus")
        engine.reset()

        // 11. Paused, but still the same day: the pause is kept.
        startFocus()
        testAdvance += 456
        togglePause()
        testAdvance += 3600
        tick()
        check(engine.isPaused && model.remaining == 744, "a pause on the same day is kept")
        engine.reset()
        circlePanel?.orderOut(nil)

        // 9. Reopening the app after midnight starts at zero.
        preferences.set("2026-12-28", forKey: "roundsDay")
        preferences.set(6, forKey: "roundsToday")
        var reopened = DailyRounds(day: preferences.string(forKey: "roundsDay")!, rounds: preferences.integer(forKey: "roundsToday"))
        check(reopened.roll(to: todayKey()) && reopened.rounds == 0, "reopening on a new day starts at zero")
    }

    private func testBreakSound() {
        let sound = BreakSound.developer
        let duration = breakCompletionSound.duration(for: sound)
        guard breakCompletionSound.isLoaded(for: sound), duration > 0,
              breakCompletionSound.play(sound) else {
            fputs("Fore2Break: bundled sound playback test failed.\n", stderr)
            exit(1)
        }
        print(String(format: "Playing bundled break sound once (%.2f seconds).", duration))
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 1) {
            guard !self.breakCompletionSound.isPlaying(for: sound) else {
                fputs("Fore2Break: sound did not finish within its expected duration.\n", stderr)
                exit(1)
            }
            print("Fore2Break bundled sound playback test passed.")
            self.isExiting = true
            NSApp.terminate(nil)
        }
    }

    private func runIntegrationTests() {
        var count = 0
        var soundPlayCount = 0
        var lastPlayedSound: BreakSound?
        var desktopRestoredBeforeSound = true
        playBreakCompletionSound = { [unowned self] sound in
            soundPlayCount += 1
            lastPlayedSound = sound
            desktopRestoredBeforeSound = desktopRestoredBeforeSound
                && self.engine.phase == .ready && self.breakWindows.isEmpty && self.keyMonitor == nil
        }
        // Tests inject totals only; no synthetic system input or permissions.
        var simulatedActivity: UInt64 = 100
        activityCount = { simulatedActivity }
        func check(_ condition: Bool, _ message: String) {
            guard condition else {
                fputs("FAIL: \(message)\n", stderr)
                engine.reset()
                restoreDesktop()
                exit(1)
            }
            count += 1
        }
        showSettings(nil)
        check(setupWindow?.isVisible == true, "setup is visible")
        // UPDATE 2026-12-20: The popup can be minimized; full screen stays off.
        check(setupWindow?.styleMask.contains(.miniaturizable) == true, "popup has a minimize button")
        check(setupWindow?.collectionBehavior.contains(.fullScreenPrimary) == false, "popup does not go full screen")
        check(model.focusMinutes == 20 && model.breakMinutes == 3, "defaults")
        // UPDATE 2026-12-20: The new popup settings start at 10-minute long break and 5-minute snooze.
        check(model.longBreakMinutes == 10 && model.snoozeMinutes == 5, "long break and snooze defaults")
        check(!loopEnabled && !model.loopEnabled, "Loop defaults off")
        check(breakSound == .defaultSound && model.breakSound == .defaultSound, "sound defaults to the standard chime")
        check(BreakSound(preference: "unknown") == .defaultSound, "invalid sound preferences use the default")
        check(!resumeGate.isArmed, "opening app never arms automatic restart")
        for sound in [BreakSound.developer, .defaultSound] {
            check(breakCompletionSound.isLoaded(for: sound) && breakCompletionSound.duration(for: sound) > 0, "\(sound.title) audio decodes")
        }
        check(!breakCompletionSound.play(.none), "No sound does not start audio playback")
        check(soundPlayCount == 0, "opening the app is silent")
        for sound in BreakSound.allCases {
            model.breakSound = sound
            saveSettingsAndClose()
            check(BreakSound(preference: preferences.string(forKey: "breakSound")) == sound, "\(sound.title) preference persists")
            model.breakSound = .none
            showSettings(nil)
            check(model.breakSound == sound && breakSound == sound, "reopening settings restores \(sound.title)")
        }
        saveSettingsAndClose(start: true)
        check(engine.phase == .focusing, "Start begins focus immediately")
        check(setupWindow == nil, "Start hides compact popup")
        // UPDATE 2026-12-22: Opening the app yourself shows the popup every time; a launch at login stays quiet.
        // UPDATE 2026-12-20: Only the first launch opens the popup; clicking the indicator opens and closes it.
        engine.reset()
        model.phase = .ready
        check(showSettingsOnLaunch(launchedAtLogin: false) && setupWindow?.isVisible == true, "opening the app shows the popup")
        saveSettingsAndClose()
        check(showSettingsOnLaunch(launchedAtLogin: false) && setupWindow?.isVisible == true, "opening it again shows the popup again")
        saveSettingsAndClose()
        check(!showSettingsOnLaunch(launchedAtLogin: true) && setupWindow == nil, "a launch at login stays quiet in the menu bar")
        check(!wasLaunchedAtLogin, "a normal launch is not mistaken for a login launch")
        statusItemClicked(nil)
        check(setupWindow?.isVisible == true, "clicking the indicator opens the popup")
        statusItemClicked(nil)
        check(setupWindow == nil, "clicking the indicator again closes the popup")
        check(statusItem.menu == nil && statusMenu.items.contains { $0.title == "Quit Fore2Break" }, "menu waits for a right-click")
        circlePanel?.orderOut(nil)
        startFocus()
        // UPDATE 2026-12-20: Starting focus closes the popup for real, so no popup is left behind in the Dock.
        check(!NSApp.windows.contains { $0.title == "Fore2Break" && ($0.isVisible || $0.isMiniaturized) }, "no popup is left open or minimized")
        engine.reset()
        model.phase = .ready
        showCircle()
        check(circlePanel?.isVisible == true, "circle available when ready")
        check(circlePanel?.canBecomeKey == false, "circle preserves work focus")
        showSettings(nil)
        check(circlePanel?.isVisible == false, "settings hides circle so it cannot obscure choices")
        revealCircle()
        check(circlePanel?.isVisible == false, "menu cannot reveal a circle over unsaved settings")
        saveSettingsAndClose()
        check(circlePanel?.isVisible == true, "closing settings restores idle circle")
        startFocus()
        check(engine.phase == .focusing, "circle starts focus")
        check(circlePanel?.isVisible == false, "circle disappears while focusing")
        testAdvance += 1201
        tick()
        check(engine.phase == .breaking, "focus expires into break")
        check(breakWindows.count == NSScreen.screens.count && !breakWindows.isEmpty, "every display covered")
        check(breakWindows.allSatisfy { $0.isVisible && $0.level == .screenSaver }, "break overlays visible at screen saver level")
        check(breakWindows.allSatisfy { $0.frame == $0.screen?.frame }, "break covers full screen bounds")
        check(breakWindows.allSatisfy { $0.canBecomeKey && $0.canBecomeMain }, "break can receive keyboard")
        check(keyMonitor != nil, "keyboard monitor installed")
        check(NSApp.presentationOptions.contains(.disableProcessSwitching), "normal app switching blocked")
        check(!quitItem.isEnabled && !settingsItem.isEnabled, "break has no ordinary quit/settings")
        let deadline = engine.deadline
        displaysChanged()
        check(engine.deadline == deadline, "display changes preserve deadline")
        testAdvance += 181
        tick()
        check(engine.phase == .ready && circlePanel?.isVisible == true, "break returns start circle")
        check(!resumeGate.isArmed, "Loop off leaves automatic restart disarmed")
        check(breakWindows.isEmpty && keyMonitor == nil, "overlay and monitor cleaned up")
        check(NSApp.presentationOptions == previousPresentation, "desktop presentation restored")
        tick()
        check(engine.phase == .ready, "next round waits for click")
        simulatedActivity += 1
        tick()
        check(engine.phase == .ready, "Loop off ignores all activity after break")
        startFocus()
        testAdvance += 1201
        tick()
        let keyWindow = breakWindows.first!
        let modifiers: NSEvent.ModifierFlags = [.control, .option, .command]
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: keyWindow.windowNumber, context: nil, characters: "e", charactersIgnoringModifiers: "e", isARepeat: false, keyCode: 14)!
        NSApp.sendEvent(down)
        check(emergencyStarted != nil, "emergency shortcut is detected")
        let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: keyWindow.windowNumber, context: nil, characters: "e", charactersIgnoringModifiers: "e", isARepeat: false, keyCode: 14)!
        NSApp.sendEvent(up)
        check(emergencyStarted == nil, "releasing emergency shortcut cancels hold")
        NSApp.sendEvent(down)
        emergencyStarted = continuousClock.now.advanced(by: .seconds(-3.1))
        tick()
        // UPDATE 2026-12-20: Emergency exit now snoozes the break for 5 minutes, then the same full break comes back.
        check(engine.phase == .focusing && engine.isSnoozed && breakWindows.isEmpty, "emergency exit restores desktop and snoozes")
        check(engine.phaseDuration == Double(engine.snoozeMinutes * 60), "emergency snooze lasts 5 minutes")
        testAdvance += Double(engine.snoozeMinutes * 60) + 1
        tick()
        check(engine.phase == .breaking && !engine.isSnoozed && !breakWindows.isEmpty, "break comes back after the snooze")
        check(engine.phaseDuration == 180, "returning break is full length")
        engine.reset()
        synchronizeModel(at: now)
        finishBreak(allowAutomaticResume: false)

        showSettings(nil)
        model.focusMinutes = 15
        model.breakMinutes = 2
        model.loopEnabled = true
        model.breakSound = .developer
        saveSettingsAndClose(start: true)
        check(loopEnabled && preferences.bool(forKey: "loopEnabled"), "Loop choice is saved")
        check(breakSound == .developer && preferences.string(forKey: "breakSound") == "developer", "Start saves the developer sound")
        check(engine.phase == .focusing && engine.phaseDuration == 900, "Loop requires an initial manual Start")
        let focusDeadline = engine.deadline
        simulatedActivity += 1
        tick()
        check(engine.deadline == focusDeadline, "activity during focus does not reset timer")
        showSettings(nil)
        model.focusMinutes = 25
        model.loopEnabled = false
        model.breakSound = .none
        testAdvance += 901
        tick()
        check(engine.phase == .breaking && engine.phaseDuration == 120, "Loop uses chosen break duration")
        check(setupWindow == nil, "focus expiry dismisses settings so Loop can resume later")
        check(model.focusMinutes == 15 && model.loopEnabled, "break preserves saved settings and discards unsubmitted edits")
        check(model.breakSound == .developer && breakSound == .developer, "break discards an unsubmitted sound change")
        let breakDeadline = engine.deadline
        simulatedActivity += 20
        tick()
        check(engine.phase == .breaking && engine.deadline == breakDeadline && !resumeGate.isArmed, "activity during break cannot restart or shorten it")
        testAdvance += 121
        tick()
        check(engine.phase == .ready && resumeGate.isArmed, "completed break arms Loop")
        check(circlePanel?.isVisible != true, "Loop never shows the floating circle after a break")
        check(statusMenu?.item(withTag: 7)?.isEnabled == false, "Loop disables the circle menu item")
        for _ in 0..<5 { tick() }
        check(engine.phase == .ready && resumeGate.isArmed, "Loop waits indefinitely when there is no new activity")
        simulatedActivity += 1
        tick()
        check(engine.phase == .focusing && engine.phaseDuration == 900, "one interaction restarts same focus duration")
        check(engine.focusMinutes == 15 && engine.breakMinutes == 2, "automatic rounds keep saved durations")
        check(!resumeGate.isArmed && circlePanel?.isVisible == false, "automatic restart hides circle and consumes gate")
        let automaticDeadline = engine.deadline
        simulatedActivity += 10
        tick()
        check(engine.deadline == automaticDeadline, "later interactions do not repeatedly reset automatic focus")

        testAdvance += 901
        tick()
        testAdvance += 121
        tick()
        check(engine.phase == .ready && resumeGate.isArmed, "Loop rearms after another full round")
        showSettings(nil)
        check(!resumeGate.isArmed, "settings popup pauses pending automatic restart")
        simulatedActivity += 1
        tick()
        check(engine.phase == .ready && setupWindow != nil, "interacting with settings cannot start focus")
        model.loopEnabled = false
        saveSettingsAndClose()
        check(!loopEnabled && !preferences.bool(forKey: "loopEnabled"), "Loop can be switched off")
        simulatedActivity += 1
        tick()
        check(engine.phase == .ready, "turning Loop off restores manual behavior")

        showSettings(nil)
        model.loopEnabled = true
        saveSettingsAndClose(start: true)
        testAdvance += 901
        tick()
        // UPDATE 2026-12-20: Emergency exit now snoozes, so check the snooze and its return before going back to idle.
        let loopBreakLength = engine.phaseDuration
        emergencyExit()
        check(engine.phase == .focusing && engine.isSnoozed && !resumeGate.isArmed, "emergency exit snoozes and never arms Loop")
        simulatedActivity += 1
        tick()
        check(engine.phase == .focusing && engine.isSnoozed, "activity does not cancel the snooze")
        check(circlePanel?.isVisible != true, "Loop emergency recovery has no floating circle")
        testAdvance += Double(engine.snoozeMinutes * 60) + 1
        tick()
        check(engine.phase == .breaking && engine.phaseDuration == loopBreakLength, "snoozed Loop break returns at full length")
        engine.reset()
        synchronizeModel(at: now)
        finishBreak(allowAutomaticResume: false)
        check(engine.phase == .ready && !resumeGate.isArmed, "abandoned break never arms Loop")
        let completedBeforeRecovery = engine.completedRounds
        startFromMenu()
        check(engine.phase == .focusing, "Loop can be restarted from the menu without a circle")
        engine.reset()
        synchronizeModel(at: now)
        check(engine.completedRounds == completedBeforeRecovery, "manual recovery does not invent a completed round")

        // Exercise the real completion hook for every offered duration/mode.
        for minutes in SessionEngine.breakOptions {
            for looping in [false, true] {
                engine.updateSettings(focusMinutes: 10, breakMinutes: minutes)
                loopEnabled = looping
                model.loopEnabled = looping
                breakSound = looping ? .defaultSound : .developer
                model.breakSound = breakSound
                resumeGate.cancel()
                let before = soundPlayCount
                startFocus()
                check(soundPlayCount == before, "manual start is silent")
                testAdvance += 601
                tick()
                check(engine.phase == .breaking && soundPlayCount == before, "focus expiry is silent")
                let scheduledBreak = engine.phaseDuration!
                testAdvance += scheduledBreak - 1
                tick()
                check(engine.phase == .breaking && soundPlayCount == before, "unfinished break is silent")
                testAdvance += 2
                tick()
                check(engine.phase == .ready && soundPlayCount == before + 1, "completed \(minutes)-minute break plays once with Loop \(looping)")
                check(lastPlayedSound == breakSound, "completion plays the saved sound choice")
                check(desktopRestoredBeforeSound, "desktop restoration precedes playback")
                tick()
                wokeUp()
                displaysChanged()
                check(soundPlayCount == before + 1, "repeated ticks/wake/display updates do not replay sound")
                simulatedActivity += 1
                tick()
                check(soundPlayCount == before + 1, "post-break interaction does not replay sound")
                if engine.phase == .ready { startFocus() }
                testAdvance += 601
                tick()
                emergencyExit()
                check(soundPlayCount == before + 1, "emergency exit is silent in both modes")
                // UPDATE 2026-12-20: Clear the snooze so the next loop starts from idle.
                engine.reset()
                synchronizeModel(at: now)
            }
        }
        for looping in [false, true] {
            loopEnabled = looping
            showSettings(nil)
            model.breakSound = .none
            saveSettingsAndClose(start: true)
            let before = soundPlayCount
            testAdvance += Double(engine.focusMinutes * 60) + 1
            tick()
            check(engine.phase == .breaking, "muting does not prevent the break")
            testAdvance += engine.phaseDuration! + 1
            tick()
            check(engine.phase == .ready && soundPlayCount == before, "No sound keeps completed breaks silent with Loop \(looping)")
            check(resumeGate.isArmed == looping, "No sound preserves Loop behavior")
        }
        breakSound = .defaultSound
        model.breakSound = breakSound
        // Round labels and fourth-round timing must stay in sync across UI.
        engine = SessionEngine()
        loopEnabled = true
        model.loopEnabled = true
        resumeGate.cancel()
        for round in 1...8 {
            startFocus()
            // UPDATE 2026-11-03: Menu bar label changed from "R: n |" to "<time> FnB".
            check(model.roundNumber == round && statusItem.button?.title.hasSuffix(" F\(round)B") == true, "menu and focus share the current round")
            check(circlePanel?.isVisible != true, "Loop focus has no circle")
            testAdvance += 1201
            tick()
            let expectedBreak = round.isMultiple(of: 4) ? 600.0 : 180.0
            check(engine.phaseDuration == expectedBreak && model.breakDuration == expectedBreak, "fourth-round break replaces the short break")
            check(model.roundNumber == round && model.isLongBreak == round.isMultiple(of: 4), "break screen shows current round and kind")
            check(engine.completedRounds == round - 1, "round stays incomplete until break finishes")
            let before = soundPlayCount
            testAdvance += expectedBreak + 1
            tick()
            check(engine.completedRounds == round && model.completedRounds == round, "completed break increments round once")
            check(soundPlayCount == before + 1, "short and long breaks play one completion sound")
            check(resumeGate.isArmed && circlePanel?.isVisible != true, "Loop rearms without displaying a circle")
            tick()
            check(engine.completedRounds == round, "idle ticks never add rounds")
        }
        showSettings(nil)
        model.loopEnabled = false
        saveSettingsAndClose()
        check(circlePanel?.isVisible == true, "turning Loop off restores the idle circle")
        check(engine.completedRounds == 8, "settings preserve completed round totals")
        showSettings(nil)
        model.loopEnabled = true
        saveSettingsAndClose()
        check(circlePanel?.isVisible != true && !resumeGate.isArmed, "Loop settings-close stays idle without a circle")
        runMidnightTests(check)
        runCustomLengthTests(check)
        runPauseTests(check)
        print("Fore2Break integration tests passed (\(count) checks).")
        isExiting = true
        NSApp.terminate(nil)
    }
}

// UPDATE 2026-12-20: The website's hero image, built from real snapshots of the popup and the break screen.
/// Used only by `--render-previews`; never shown in the running app.
private struct OverviewArt: View {
    static let size = CGSize(width: 1035, height: 622)
    let setup: NSImage
    let breakScreen: NSImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Palette.paper
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Brand()
                    Spacer()
                    Text("NATIVE MAC APP  ·  SWIFT + SWIFTUI").font(.system(size: 9, weight: .medium)).tracking(1.8)
                        .foregroundStyle(Palette.muted)
                }
                Text("FOR THE BREAKS\nI USED TO SKIP").font(.system(size: 9, weight: .semibold)).tracking(2.2)
                    .lineSpacing(5).foregroundStyle(Palette.muted).padding(.top, 70)
                Text("Focus.\nThen actually\nstep away.").font(.system(size: 44, weight: .semibold)).tracking(-1.8)
                    .lineSpacing(-4).foregroundStyle(Palette.ink).padding(.top, 22)
                Text("A small app with a full-screen pause.\nNow with a long break and snooze you choose.")
                    .font(.system(size: 12)).lineSpacing(6).foregroundStyle(Palette.muted).padding(.top, 22)
                Spacer()
                HStack {
                    Text("20 MIN FOCUS  →  3 MIN BREAK")
                    Spacer()
                    Text("INTERFACE PREVIEWS RENDERED FROM THE APP")
                }.font(.system(size: 8.5, weight: .medium)).tracking(1.6).foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 41).padding(.vertical, 38)

            Image(nsImage: breakScreen).resizable().interpolation(.high)
                .frame(width: 519, height: 367)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Palette.ink.opacity(0.22), radius: 24, y: 14)
                .offset(x: 472, y: 78)

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(Color(red: 0.93, green: 0.37, blue: 0.33))
                    Circle().fill(Color(red: 0.96, green: 0.74, blue: 0.27))
                    Circle().fill(Palette.ink.opacity(0.14))
                    Spacer()
                }.frame(height: 8).padding(.horizontal, 10).frame(height: 22)
                Image(nsImage: setup).resizable().interpolation(.high)
                    .frame(width: 200, height: 200 * SetupView.size.height / SetupView.size.width)
            }
            .frame(width: 200)
            .background(Palette.paper)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.ink.opacity(0.1), lineWidth: 0.5))
            .shadow(color: Palette.ink.opacity(0.25), radius: 22, y: 12)
            .offset(x: 398, y: 182)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}
