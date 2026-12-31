# Fore2Break

A small native Mac app that helps you step away from your screen.

As a computer science student, I spend most of my day looking at a screen. I kept telling myself I would rest my eyes for a minute or two after every 20–25 minutes. I set timers, heard them ring, and kept working instead.

So I decided to vibe code **Fore2Break** with AI assistance. It’s a small native Mac app that stays out of the way while I work, then covers my displays with a break countdown. I built it for the reminders I kept ignoring.

![Fore2Break: choose a focus time, work, then take a screen break](assets/overview.png)

[Download](#download) · [What's new](#whats-new-in-22) · [How it works](#how-it-works) · [Screenshots](#a-closer-look) · [Build and run](#build-and-run) · [Audio credits](#audio-acknowledgment) · [License](#license)

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

## Download

Get the ready-made app from the **[latest release](https://github.com/devnabin/Force2Break/releases/latest)**. It needs **macOS 13 or later** and runs on Apple silicon and Intel Macs.

| File | How to install |
| --- | --- |
| **[Fore2Break-2.2.dmg](https://github.com/devnabin/Force2Break/releases/download/v2.2/Fore2Break-2.2.dmg)** | Open it and drag **Fore2Break** into **Applications**. |
| **[Fore2Break-2.2.zip](https://github.com/devnabin/Force2Break/releases/download/v2.2/Fore2Break-2.2.zip)** | Unzip it and move **Fore2Break.app** into **Applications**. |

**First launch:** the app isn't signed with an Apple developer account, so macOS warns you the first time you open it. Right-click the app and choose **Open**. If macOS still blocks it, go to **System Settings → Privacy & Security** and click **Open Anyway**. See [Apple's instructions](https://support.apple.com/en-us/102445).

Want to build it yourself instead? See [Build and run](#build-and-run).

## What's new in 2.2

| | |
| --- | --- |
| **Pause the timer** | Stop the focus timer at the exact second and resume right where it stopped. Use **Pause timer** in the menu bar menu, or click the pause logo in the popup: it turns into a ▶︎ resume button. |
| **Settings when you open the app** | Double-clicking the app opens the popup. Click the menu bar indicator any time to open it again; right-click for the menu. At login, it starts quietly in the menu bar. |

### Also new in 2.1

| | |
| --- | --- |
| **Choose your long break** | Every fourth round, rest for 5 to 60 minutes (default 10). Use − and +, or type the number. |
| **An emergency exit that comes back** | Leaving a break early now snoozes it. The full break returns after your emergency snooze: 1 to 30 minutes (default 5). |
| **A cleaner popup** | A Fore2Break title, the long break and snooze side by side in one row, and a minimize button. |
| **A fresh count at midnight** | Today's rounds reset right at midnight, even in the middle of a round, and follow your time zone when you travel. |

## How it works

1. Open the app. The settings popup appears, with an indicator in the menu bar. Choose your times. Click the indicator any time to open the popup again.
2. Press **Start**. The popup disappears while you work.
3. When focus time ends, a countdown covers every connected display, across Spaces. Normal app switching is blocked during the break. The screen encourages you to look away and walk a little.
4. At the natural end of the break, the desktop returns, your selected sound plays once (unless muted), and the completed-round count increases.
5. With Loop off, click the floating circle to start another session. You can drag the circle to a convenient spot. With Loop on, no circle appears; the app waits for your first activity to start the next session.
6. If you step away during focus (no keyboard, mouse, or trackpad input for 5 minutes, or for the break length if that is longer), that time counts as rest. The app skips the break screen, shows **Away** in the menu bar, and restarts focus on your first activity when you return. Playing video, video calls, and presentations keep you counted as present. The abandoned round is not counted.
7. If a break is due while you are on a call (any app using the camera or microphone), the break waits until the call ends, for at most 15 minutes. The menu bar shows **On a call** while it waits. The break that follows is always the full length.

| Setting | Default | Choices |
| --- | --- | --- |
| Focus | 20 minutes | 10, 15, 20, 25 minutes |
| Standard break | 3 minutes | 2, 3, 4, 5 minutes |
| Long break (every 4th round) | 10 minutes | 5 to 60 minutes, with − / + or by typing |
| Emergency snooze | 5 minutes | 1 to 30 minutes, with − / + or by typing |
| Break sound | Default | No sound, Developer, Default (macOS Glass chime). Use **Preview** to hear the selected sound. |
| Loop | Off | On or off |

Your durations, sound choice, and Loop preference are saved. A typed number outside the allowed range is moved to the nearest allowed value when you save. **The app must stay open** for its timers and break screens to work.

### The menu bar

Fore2Break lives in the menu bar; it has no Dock icon. The menu bar shows the round and the time left, such as `R: 2 | 14:32`, or **Away** / **On a call** / **Snoozed** when those apply. While the timer is paused, it shows the frozen time with a pause icon.

Opening the app shows the settings popup. When it opens automatically at login, it starts quietly with just the indicator. **Click the indicator** to open or close the popup, which you can also minimize. **Right-click** (or Control-click) the indicator for its menu, which includes:

- **Today's summary**, such as **Today: 6 rounds · 2h 0m focused**. Only finished rounds count. It is kept when you quit and starts again at 0 each new day.
- **Focus & break settings…**, **Start focus**, and **Show start circle**.
- **Pause timer** / **Resume timer**, to stop the focus timer at the exact second and continue from there later.
- **Launch at login**, to open Fore2Break automatically when you log in. If macOS asks for approval, allow it in System Settings › General › Login Items. Move the app to Applications before turning this on.
- **Quit Fore2Break** (not available during a break).

### Pause and resume

While a focus timer runs, you can pause it from two places:

- **The menu:** right-click the indicator and choose **Pause timer**. It changes to **Resume timer** while paused.
- **The popup:** click the pause logo next to the Fore2Break name. It turns into a ▶︎ resume button, and a small orange pill shows the frozen time. Click it again to resume.

The timer stops at the exact second, and resuming continues from that same time. No break starts while paused, however long you are away, and time spent paused never counts as being away. A timer left paused past midnight starts over the next day, so a new day always begins with a fresh round 1. Breaks and the emergency snooze cannot be paused. A paused timer does not survive quitting the app.

### A longer pause every four rounds

A round is a focus session followed by its naturally completed break. The first three rounds use your selected standard break. The fourth uses your **long break** in its place (10 minutes by default; choose 5 to 60 in settings), then the pattern repeats: short, short, short, long on rounds **4, 8, 12, …**. Your saved standard break choice stays unchanged.

Round progress appears as **`R:n`** in the menu bar and on the break screen. During focus or a break, it shows the current round; when idle, it shows the completed count, starting at `R:0`. For example, the menu can show `R:4 | 12:34` during the fourth focus session. Today's round count is kept if you quit and reopen the app, and resets right at midnight, even in the middle of a round: the round in progress becomes round 1 of the new day and keeps its break length. A round only counts once its full break is done.

### Reminders to look away and move

The break screen includes a **20-20-20** reminder: every 20 minutes, look at something **at least 20 feet (about 6 metres) away for at least 20 seconds**. It also encourages you to take a short walk or stretch where you are. These are prompts within the break; your chosen focus interval still controls when it begins. The eye-rest reminder follows the [American Academy of Ophthalmology's guidance on eye strain](https://www.aao.org/eye-health/diseases/what-is-eye-strain).

### Optional Loop mode

With **Loop on**, the first mouse movement, click, scroll, or keypress after a completed break starts the next focus session using your saved durations. If you stay away from the computer, the app waits. **The floating circle stays hidden in Loop mode.** Activity during the break does not start a new timer or shorten the break.

The first session always needs a manual **Start**. With **Loop off**, each later session also waits for Start or a click on the circle. Opening settings cancels a pending automatic restart, so changing a setting does not unexpectedly start a timer.

### Emergency exit

During a break, hold **Control + Option + Command + E** for **3 seconds** to return to the desktop. The break is snoozed, not skipped: the menu bar shows **Snoozed**, and after your emergency snooze time (5 minutes by default; 1 to 30 in settings) the full break comes back. No completion sound plays, and the round counts only once that break is done.

Fore2Break is a break reminder, not a security lock. macOS recovery controls, including Force Quit, remain available.

## A closer look

**Click the menu bar indicator, choose your times, and press Start.**

<img src="assets/setup.png" alt="Settings popup with focus and break choices, steppers for the long break and emergency snooze, sound selection with Preview, Loop, and Start" width="320">

**Take a break while the countdown runs.**

![Full-screen break countdown](assets/break.png)

**Every fourth round gives you a longer break, 10 minutes by default.**

![Long break with round progress and screen-break reminders](assets/break-long.png)

**Keep round progress and the timer in view.**

![Menu bar showing the round indicator and remaining time](assets/menu-bar.png)

**With Loop off, click to begin again or drag the circle out of the way.**

<img src="assets/circle.png" alt="Floating circle used to start a focus session" width="100">

## Build and run

Requires **macOS 13 or later** and Apple’s Command Line Tools. The build supports Apple silicon and Intel Macs; it produces a universal app when both compiler targets are available and reports an Apple silicon build otherwise.

The repository includes the source and screenshots. The third-party audio isn't stored in the repository. Ready-made apps are on the [Releases](https://github.com/devnabin/Force2Break/releases) page.

1. Install Apple’s Command Line Tools if needed:

   ```sh
   xcode-select --install
   ```

2. The build requires **`Resources/BreakComplete.mp3`**. Your local working folder includes the selected sound there, ignored by Git. For a fresh clone, supply audio you have permission to use and distribute.
3. From the project folder, run:

   ```sh
   ./test.sh
   ./build.sh
   ```

The build creates **`dist/Fore2Break.app`** and **`dist/Fore2Break.zip`**. Open the app to begin. No Xcode project or third-party packages are needed. Build files stay in `.build/`.

The included `.gitignore` keeps generated apps and archives, build caches, macOS metadata, editor files, local environment settings, and the private audio clip out of source control.

After building, you can run the app integration checks:

```sh
RUN_UI_TESTS=1 ./test.sh
```

These checks briefly show the actual break screens, so run them when you can pause other work. The app checks cover window behavior, Loop, emergency release, and completion-sound wiring.

The standalone tests cover the timer and round cadence for every focus and break choice, every long break and snooze length, the Loop activity gate, away detection, the call hold, and saving today's rounds and summary.

The screenshots in `assets/` are rendered from the app's own views. To refresh them after a design change, build the app, then run:

```sh
dist/Fore2Break.app/Contents/MacOS/Fore2Break --render-previews assets
```

To install a local build, move `dist/Fore2Break.app` into **Applications**. Builds are locally signed and are not notarized by Apple. If macOS blocks opening the app, follow [Apple’s opening instructions](https://support.apple.com/en-us/102445).

## Built with

Swift, SwiftUI, AppKit, and AVFoundation, plus ServiceManagement (launch at login), IOKit, CoreAudio, and CoreMediaIO (presence and call detection). The timer uses a continuous clock so changing the Mac’s wall clock does not shorten a session.

No account or network connection is required. Loop and away detection check aggregate system interaction counts; they do not read or store what you type, click, or scroll. Call detection only asks macOS whether any camera or microphone is in use; it never accesses audio or video, and needs no permission.

```text
Source/               Native app, views, timer, activity gate, audio playback
Tests/                Deterministic tests: timer, activity gate, away, call hold, daily rounds
Tools/                App icon generator
Resources/Info.plist  App metadata
build.sh              Build and package the Mac app
test.sh               Run tests
index.html            Standalone project page
assets/               Screenshots and project visuals
content.txt           LinkedIn post draft
AGENTS.md             Instructions for AI coding agents (CLAUDE.md points to it)
LICENSE               MIT License
```

### Audio acknowledgment

**Break-completion sound:** [“Developers developers developers” on Voicy](https://www.voicy.network/sounds/EeANbw06ckmVBdggH_6kjA-developers-developers-developers), uploaded by **crazygipi**. The development build uses the file `Voicy_Developers developers developers.mp3`, bundled as `BreakComplete.mp3`. The clip was not created for this project.

Credit acknowledges the source; it does **not** grant permission to redistribute the recording. The original recording’s ownership and this clip’s redistribution rights have not been verified. See [Voicy’s terms](https://www.voicy.network/terms-and-conditions).

The original MP3 is kept locally at `Resources/BreakComplete.mp3` and ignored by Git; it should stay out of the public repository. The app downloads on the [Releases](https://github.com/devnabin/Force2Break/releases) page include this clip as the break sound. Before publishing a build, confirm permission for the audio or use a sound you are licensed to distribute. Generated apps and archives are also ignored by Git.

## Project page

Download and open [index.html](index.html) in a browser to view the project page. Its styles, script, and images are embedded, so the page also works offline as one file. GitHub displays HTML as source until it is downloaded or hosted.

If you want to host that page with GitHub Pages after pushing this folder’s contents to your repository:

1. Open the repository’s **Settings → Pages**.
2. Under **Build and deployment**, choose **Deploy from a branch**.
3. Select the branch containing `index.html`, choose **/(root)**, and click **Save**.

GitHub will provide the site address after publication. See [GitHub’s Pages setup documentation](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site).

## License

Fore2Break is open source under the [MIT License](LICENSE). © 2026 Nabin Bhandari.

You're free to use, copy, change, and share the code, including in your own projects, as long as you keep the copyright and license notice. The software comes with no warranty.

**Not included:** the third-party break sound is not covered by the MIT License and is not part of this repository. See [Audio acknowledgment](#audio-acknowledgment).
