# STARK LAB: handoff for a new Claude Code session

Written 2 December 2026. Read this first, then `docs/ARCHITECTURE.md` (design, safety
rules, the full "Not yet verified" list) and `README.md` (how the user runs it).

## What it is
A personal, JARVIS-style assistant for macOS: a cinematic full-screen interface with an
animated reactor, a companion control window, voice in and out, answers from Apple's
on-device model, and commands that open apps and carry out tasks. The user, who asks to
be addressed as **Rev Global**, built it in one long conversation, in phases.

The original brief asked for a cloud AI API (and no Ollama). The user then stopped the
ChatGPT hookup ("no API for now"), so Apple's on-device model is used instead.

## Environment
- MacBook (A18 Pro, 8 GB), macOS 27, **Command Line Tools only (no Xcode)**, Swift 6.3.
  One built-in display; an external monitor has never been tested.
- Swift Package, not an Xcode project. App target `StarkLab` (SwiftUI + AppKit lifecycle),
  logic library `StarkLabCore` (no UI), tests `StarkLabCoreTests` (Swift Testing).
- Folder: `~/Projects/Stark-Lab` (renamed from `STARK-LAB` mid-project; if a build fails with
  a module-cache path clash, delete `.build`).

## Commands
```bash
./scripts/test.sh                  # 174 tests; adds the flags the Command Line Tools need
./scripts/build-app.sh [--run]     # builds "build/STARK LAB.app" and signs it
./scripts/create-signing-certificate.sh   # one-off; already done
```
Don't use bare `swift test` or `swift run`. The `.app` bundle is needed for permissions.

## Layout
- `Sources/StarkLabCore/`: `AssistantSession` (state machine: idle/listening/thinking/
  speaking), `ReactorDynamics`, `DisplayPlan`, `StageLayout`; `Automation/` (parsers,
  `ActionPerformer`, `SongMatcher`, `AppleMusicCatalog`, `AutoPlay`, `NetflixProfile`,
  `AutomationScript`); `Intelligence/` (`ModelResponder`, `ConversationContext`);
  `Voice/` (`ClapDetector`, `ClapVerifier`); `Routines/`.
- `Sources/StarkLab/`: `App` (delegate, menu), `Windows/DisplayCoordinator`, `Stage`,
  `Reactor` (Canvas rendering), `Control` (companion window), `Conversation`, `Voice`
  (on-device recognition, speech, clap listener), `Automation` (opening apps, osascript,
  Music/Netflix Accessibility code), `Intelligence` (Foundation Models adapter), `Routines`.
- Request flow: typed or spoken text → `AssistantSession` → `CommandResponder` → saved
  routine, built-in command, or otherwise the on-device model → reply, spoken aloud.

## What exists (state as reported)
Built, and the user said "Everything works" on 1 Dec without saying which items they tried:
interface and control window; push-to-talk (on-device recognition only); spoken replies;
on-device AI chat; opening any installed app; tasks (Music, web, YouTube, Notes, Reminders,
Maps, volume, Shortcuts, known sites like Netflix); clap-twice-to-return (key/click veto plus
Apple's sound classifier); custom routines; Apple Music search that opens the song in the
Music app.

**Confirmed by the user on 2 December 2026 (no detail given):** Netflix profile choosing, Music auto-play, the global talk shortcut ⌃⌥Space with its LISTENING/THINKING badge, and streaming replies ("works and feels faster").

**Built but not yet confirmed working:**
- The 3D reactor (Three.js in a web view, built 2 December 2026; source in `Reactor3D/`, built files in `Resources/Reactor3D/`).
- System controls: dark mode, brightness, Do Not Disturb (via two user Shortcuts), lock, display sleep, screenshot, battery (built 2 December 2026; brightness and battery checked on real hardware).
- Follow-up listening (built 2 December 2026): the microphone reopens for 6 s after a spoken answer that invites a reply.
- Open at login (the switch and a real login are untried), quiet start (checked with `--background`), menu-bar item (icon seen by the user; menu untried) and app icon (built 2 December 2026).
- Timers and alarms (built 2 December 2026, uncommitted): set, list, cancel, chime, spoken alert, notification.
- Opening files from one chosen folder (the user opened Chemistry Textbook.pdf with it on 2 December 2026; typo tolerance and the folder-access prompt for Documents/Desktop/Downloads are not confirmed), and the voice speed/pitch controls (built, not yet judged by the user).
- (Both Accessibility features were confirmed by the user on 2 December 2026: **Netflix
  profile choosing** in Chrome, after setting `AXEnhancedUserInterface`, and in Safari (3 December 2026), and **Music
  auto-play**, with no detail on which songs. Other browsers are untested.)
- Permissions surviving a rebuild now that builds are signed with the certificate.
- Real external monitor, Notes/Reminders tasks, routines saved/edited by the user.

## Rules to keep (details in ARCHITECTURE.md)
- Only the user's newest message can trigger an action. Model replies are never parsed.
- AppleScripts are fixed text; user words go in as arguments only. No shell strings.
- Commands use fixed rules, not the model (it invents commands). If you edit
  `ModelResponder.instructions`, re-test against the real model.
- Replies claim success only after confirmation ("Playing", "selected").
- Nothing sends messages or deletes things. Add confirmation before adding such a task.
- STARK's only network request is the song search to `itunes.apple.com`.

## The user's preferences
- Start every reply with **Rev Global**.
- Free only; no cloud AI unless they ask. Music must play in the desktop Music app, not a browser.
- They approve macOS permission prompts themselves; assistants can't click those.

Working guidance (not something the user asked for): keep what was tested apart from what
wasn't, and don't call a feature working until the user confirms it.

## Gotchas
- **Computer-use tools are blocked from the Music app.** Don't work around it by inspecting
  Music another way. The user must check Music behaviour.
- Background typing into SwiftUI `TextEditor` scrambles text (a tool artifact); use a harness.
- Rebuilding used to reset permissions (ad-hoc signing). With the certificate it should not,
  but confirm. When `codesign` asks for the key, the user should choose **Allow**.
- Don't rebuild while the user is mid-test without warning them.
- Don't run stray AppleScript or touch their Netflix, Music or Keychain beyond what they ask.

## Git
Local only, no remote. One commit (`9398c6e`). **About 21 files are uncommitted**: routines,
Netflix site names and profile choosing, auto-play and signing changes, README/doc updates.
Commit only when the user asks.

## Next ideas (all optional)
Test the unconfirmed items above; more tasks (calendar); install in Applications.
