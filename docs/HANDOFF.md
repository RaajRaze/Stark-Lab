# STARK LAB: handoff for a new Claude Code session

Written 3 December 2026, at the end of a long session. Read this first, then `docs/ARCHITECTURE.md`
(design, safety rules, the "Not yet verified" list) and `README.md` (how the user runs it).
This file is private to the development repository: it is about the user, so keep it out of anything public.

## How to work with the user

- **Start every reply with "Rev Global".** That is how they asked to be addressed.
- **Free only. No cloud AI** unless they ask. Music must play in the desktop Music app, not a browser.
- They prefer **not to use the Terminal**. They push with **GitHub Desktop** ("Push origin"). You cannot
  push for them (no `gh`, no credentials); after a commit, tell them to push.
- **Ask before rebuilding** and **before committing**. Their usual replies are "Yes, rebuild now" and
  "Yes, commit it". After `./scripts/build-app.sh`, say they must quit (⌘Q) and reopen STARK: a still-running
  old copy once made a new feature look broken. Check with `pgrep -fl StarkLab`.
- They approve macOS permission prompts themselves; assistants can't click those.
- They often reply with a screenshot and few words. Explain plainly, keep what was **tested** apart from what
  **wasn't**, and don't call something working until they confirm it.

## The two projects

| | Mac (the original) | Windows (for friends) |
|---|---|---|
| Folder | `~/Projects/Stark-Lab` | `~/Projects/Stark-Lab-Windows` |
| GitHub | `RaajRaze/Stark-Lab`, **private** | `RaajRaze/Stark-Lab-Windows`, **public** |
| Stack | Swift Package, SwiftUI + AppKit, Apple on-device model | Electron, plain JavaScript |
| Tests | 299 Swift + 12 web (`Reactor3D/`) | 52 unit + a 32-check smoke test |
| State on 3 Dec | all committed and pushed (`b656139`) | all pushed; release **v0.2.0** published |

**Mac environment:** MacBook (A18 Pro, 8 GB), macOS 27, **Command Line Tools only (no Xcode)**, Swift 6.3, Node 26
and npm. One built-in display; an external monitor has never been tested. The user switched from Chrome to
**Safari** on 3 December.

## Commands

Mac:
```bash
./scripts/test.sh                          # Swift tests (never bare `swift test`)
./scripts/build-app.sh                     # builds and signs build/STARK LAB.app
./scripts/build-app.sh --distribution      # dist/STARK LAB.app + zip for sharing (ad-hoc signed)
swift build --product StarkLab             # compile check without touching the app
cd Reactor3D && npm install && npm test && npm run build   # only if changing the 3D scene
```
Windows project (on this Mac):
```bash
npm test            # 52 tests; GitHub builds with Node 22, check with: npx -y -p node@22 -p npm@10 npm test
npm run smoke       # real Electron window with a fake PC behind it
npx electron-builder --win zip --x64       # only the ZIP builds here; installer/portable need GitHub
```
A Windows release: bump `version` in `package.json`, commit, the user pushes, tags `vX.Y.Z` on the top commit in
GitHub Desktop and pushes again. GitHub Actions builds and publishes. The public API shows status without a login.

## Layout (Mac)

- `Sources/StarkLabCore/` pure logic, tested: `AssistantSession` (state machine, streaming speech, follow-up,
  announcements), `Automation/` (command parsers, `ActionPerformer`, files, timers, system actions),
  `Intelligence/` (model responder), `Voice/`, `Routines/`, `Reactor3DCommand`.
- `Sources/StarkLab/` the app: `App` (delegate, menu bar item, login item, global shortcut), `Windows`, `Stage`,
  `Reactor` (flat and 3D), `Control`, `Voice` (recognition, speech, badge, claps), `Automation` (Netflix, Music,
  scripts, brightness), `Files`, `Timers`, `Intelligence`, `Routines`.
- `Reactor3D/` Three.js source; `Resources/Reactor3D/` the built bundle (checked in, copied into the app).
- Windows project: `src/core` (rules, ported from Swift with the same wording), `src/main`, `src/renderer`,
  `test`, `smoke`, `.github/workflows/build.yml`. See its `docs/DESIGN.md`.

## What the Mac app does, and how sure we are

**Confirmed by the user:** push-to-talk, spoken replies, on-device answers, opening apps, tasks; custom routines
(they have "Study mode" and "Movie Mode"); clap to return; Netflix profile choosing (Chrome, then **Safari** on
3 Dec; their profile is "Raaj"); Music auto-play; global talk shortcut ⌃⌥Space and its badge; faster
sentence-by-sentence replies ("works and feels faster"); opening a file from their folder
(`~/Desktop/Books/Textbooks`); the menu-bar icon appears; weather (3 Dec: asked about Canada, answered
"Toronto" to "Which city?"); signing in with ChatGPT (Go plan) and a first answer; control of the Mac (writing in TextEdit, being
asked before saving, refusing Terminal, playing a show on Netflix in Safari). The built-in Netflix play command (under 7 s).

**Built, committed, never reported on** (they said "commit it" or moved on):
- reply shown in the floating badge, and clicking it to read a long reply
- timers and alarms (chime, spoken alert, notification)
- typo-tolerant file matching; voice speed/pitch and CALM BRITISH (their saved settings suggest they used them)
- open at login (switch and a real login), quiet start, menu items, app icon
- follow-up listening
- system controls (dark mode, lock, display sleep, screenshot, Do Not Disturb via two Shortcuts they must make;
  brightness and battery were run for real here)
- the 3D reactor inside the real window, and its battery cost

## Windows version

0.2.0 has: commands, timers/alarms, files from one folder, system controls, routines, follow-up listening, voice
settings, 3D reactor, tray, open at sign-in, floating badge. **Never run on a Windows PC** by anyone we've heard
from: the Start Menu scan, PowerShell speech recognition, every system control, tray, sign-in and installer are
untested. No AI answers (no Windows equivalent). Waiting on friends' reports. It lacks the Mac-only features
listed in its README.

## Open items

1. **Sharing the Mac app with friends (paused).** Do not make the Mac repo public: its history has their real
   Gmail on every commit. Plan: a separate public copy with fresh history, committed as
   `RaajRaze@users.noreply.github.com`, without this file; upload the zip from `--distribution` to a GitHub
   Release by hand (the `dist/` zip there now is **stale**, rebuild it). Not notarized, so friends must use
   System Settings → Privacy & Security → Open Anyway (README explains). Apple silicon only; answers need
   macOS 26 with Apple Intelligence.
2. Test the "never reported on" list above, and friends' Windows reports.
3. Ideas they haven't chosen: adjustable 1.6 s end-of-speech pause, calendar questions, a licence (MIT) for the
   Windows repo (none yet, their decision), external monitor check.

## Rules to keep (details in ARCHITECTURE.md)

- Only the user's newest message can trigger an action. Model replies are never parsed. Agreed exception: with
  "Let STARK control my Mac" on (default off), ChatGPT asks for steps that `ControlRules` check (see ARCHITECTURE).
- With ChatGPT on, `RoutingRules` (fixed words) pick the answerer; it never starts an action. Messages
  it recognises (by words) as holding a password, key or card number are not sent to ChatGPT; screen content in
  a control task is not filtered. Added 3 December; basic routes confirmed by the user in the app.
- Typing in a control task may fall back to setting a one-line box's value, then to key presses checked against
  the focused field. The user agreed this relaxation on 3 December. Setting the value worked on Wikipedia in Safari; key presses never run.
- Straight after a weather answer, further weather questions go to Open-Meteo (`WeatherFollowUp`), until
  something else is asked.
- "Research <topic>" (4 December) opens at most 5 Safari tabs (Safari's own search engine plus results) and,
  with both ChatGPT switches on, sends their text to ChatGPT without tools.
- News, scores and prices: STARK searches Google in a background Safari tab, Apple's model answers, the
  tab is closed (4 December, the user's choice). Never ChatGPT; private questions aren't searched.
- Commands use fixed rules, not the model. A sentence must *begin* with a command.
- AppleScript and PowerShell are fixed text; user words never go into a script or shell.
- Replies claim success only after it is confirmed (read back where possible).
- Files: only plain files inside the chosen folder; never programs or scripts; links never followed out.
- Never offer shut down, restart, sign out or sleeping the whole computer. Nothing sends messages or deletes
  things; add confirmation before any task that would.
- STARK's only network requests are Apple's song search, Open-Meteo weather and, if signed in and
  switched on, ChatGPT (auth.openai.com and api.openai.com). (The user approved weather
  on 3 December; ask before adding another). The 3D page is offline with a strict CSP.
- If you edit `ModelResponder.instructions`, re-test against the real model.

## Gotchas learned the hard way

- **Browsers differ in Accessibility.** Chrome shows page content only after `AXEnhancedUserInterface` (it refuses
  `AXManualAccessibility`). Safari reports plain text as pressable, so press the link first and fall back to a click.
  The "Last attempt" line in the Control window records what the picker saw.
- Your shell has no Accessibility permission, so test Accessibility through the app's own diagnostics.
- Computer use is blocked from the Music app. A STARK window on another Space can be screenshotted but not
  scrolled, especially when they are in a full-screen app.
- New npm blocks install scripts: after installing Electron, `node node_modules/electron/install.js`.
- `node --test test/` fails on Node 22; list the test files. In zsh `status` is read-only (broke a watcher script),
  and unquoted variables don't word-split.
- The Windows installer can't be built on this Mac (its `makensis` is Intel-only).
- Three.js sprites need `AdditiveBlending` (a custom premultiplied blend made a flat disc). Snapshots of a
  transparent WKWebView look wrong; compare against an opaque page. A covered window pauses the page.
- Windows repo commits must use the noreply address (its local git config is set). The clone at
  `~/Desktop/Tardy!/Stark-Lab` was an accidental empty one.
- Signing uses the self-signed `STARK LAB Local Signing` certificate; if `codesign` asks for the key they choose
  Allow. Don't commit build output. A scratch directory is given each session; keep temporary scripts there.

## How the last session went

1–2 Dec: confirmed and fixed Netflix in Chrome; Music auto-play; added the global shortcut and badge, faster
replies; put the Mac repo on GitHub through GitHub Desktop; built, published and fixed the Windows version
(v0.1.0); added voice controls, files from one folder, timers and alarms, badge replies, open at login with a
menu bar and icon, follow-up listening, system controls, the 3D reactor, and prepared (then paused) sharing the
Mac app. 2–3 Dec: brought Windows up to v0.2.0 with nearly all the features; fixed Netflix for Safari.
