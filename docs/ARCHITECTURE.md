# Architecture

## Modules

```
StarkLab (app: SwiftUI + AppKit)  ──depends on──▶  StarkLabCore (logic, no UI)
```

### StarkLabCore

| File | Responsibility |
|---|---|
| `AssistantState` | Idle, listening, thinking, speaking |
| `AssistantSession` | Conversation and state machine; cancels superseded work |
| `AssistantResponder` | Protocol for producing replies, plus an offline stand-in |
| `Intelligence/ModelResponder` | Instructions, history trimming on overflow, error replies |
| `Intelligence/ConversationContext` | Chooses which recent exchanges the model sees |
| `Intelligence/PlainText` | Strips formatting before display and speech |
| `Voice/SpeechProtocols` | Speech input and output interfaces, plus silent timed output |
| `Voice/SpeechEndpointDetector` | Decides when the speaker has finished |
| `Voice/ClapDetector` | Finds the timing and shape of a double clap |
| `Voice/ClapVerifier` | Rules out keypresses, clicks and non-clap sounds |
| `Automation/CommandParser` | Rule-based recognition of commands and "open X and …" |
| `Automation/ActionParser` | Phrasings for each skill |
| `Automation/ActionPerformer` | Carries out a task and words the result |
| `Automation/SongMatcher` | Chooses a track from what was asked for |
| `Automation/AppleMusicCatalog` | Apple song search and safe Music links |
| `Automation/Weather` | Weather phrasings, place names, Open-Meteo requests and wording |
| `Automation/AutoPlay` | Which on-screen title to click, and reading playback state |
| `Automation/NetflixProfile` | Recognising Netflix's profile screen and a profile on it |
| `Automation/AutomationScript` | The fixed AppleScripts |
| `Automation/ReminderTime`, `WebAddress` | Alert times; safe web and map links |
| `Routines/Routine` | User-defined command lists: matching and validation |
| `Automation/InstalledApplications` | Scans app folders and matches spoken names |
| `Automation/CommandResponder` | Runs a recognised command; passes other messages on |
| `ConversationMessage` | One transcript entry |
| `ReactorDynamics` | Per-state motion profiles, easing, phase integration |
| `DisplayPlan` | Chooses the stage screen and the control screen |
| `StageLayout` | Responsive layout mode and scale |

### StarkLab

| Folder | Responsibility |
|---|---|
| `App` | Entry point, app delegate, menu bar |
| `Windows` | Window creation, placement, full screen, hot-plug, visibility |
| `Stage` | Main display: header, telemetry, layout |
| `Reactor` | `Canvas` reactor, colour, backdrop and particles |
| `Conversation` | Transcript and composer |
| `Control` | Companion window |
| `DesignSystem` | Colour, type, panel and button styles |
| `System` | Live CPU, memory, thermal and uptime readings |
| `Automation` | Opens apps and links; runs `osascript` and `shortcuts` |
| `Voice` | On-device recognition, speech synthesis, live voice level |
| `Intelligence` | Apple's Foundation Models adapter and availability |
| `Routines` | Saved routines (`UserDefaults`) and their editor |

## Request flow

```
microphone or keyboard → AssistantSession → CommandResponder
                                              ├─ open command → installed apps → NSWorkspace
                                              └─ otherwise → RoutingResponder
                                                               ├─ Apple model (ModelResponder)
                                                               └─ ChatGPT (ModelResponder or ControlResponder)
                                            reply → SystemSpeechOutput
```

## Voice

- `requiresOnDeviceRecognition` is always set. If neither your language nor US
  English can be recognised on the Mac, voice input is unavailable. There is no
  server fallback.
- Speed and pitch are applied to each utterance (`AVSpeechUtterance.rate` and `pitchMultiplier`) and stored in defaults (`voiceRate`, `voicePitch`). "Calm British" picks the best installed en-GB voice and sets rate 0.46, pitch 0.86. These values were chosen without hearing them; the user tunes by ear. The installed Daniel voice is the compact (lowest quality) build; Apple's enhanced builds are a free download. A film-style voice would need a trained voice model, which is outside the free, on-device rule.
- Starting anything new stops speech and recording first, so STARK doesn't hear
  itself.
- Audio and recognition callbacks are created in `RecordingPipeline`, outside any
  actor. Created inside main-actor code, Swift 6 would stop the app when they ran
  on a background thread.
- **Global shortcut (added 2 December 2026).** `GlobalTalkShortcut` registers ⌃⌥Space
  as a Carbon hot key (`RegisterEventHotKey`), which needs no Accessibility or Input
  Monitoring permission and delivers only that combination. Each press calls
  `toggleListening()`, the same as ⌘L. It doesn't activate the app; `ListeningIndicator` shows a floating, non-activating
  `NSPanel` (LISTENING with the live transcript and level bars, THINKING, then the reply while
  it is spoken, kept up 5 s, or 12 s if it needed more than 3 lines). It is mouse-transparent
  except while it shows a reply, when a click calls `onOpen` (`DisplayCoordinator.bringForward`)
  so the full text can be read in the conversation. Line count comes from `NSString.boundingRect`
  with a slightly narrower width than the real one, so a long reply is never counted as short and plays system sounds Tink/Pop at 40% volume while STARK LAB is in the
  background. The start sound could in principle be picked up by the microphone. The combination
  registered cleanly on the developer's Mac; if another app owns it, the control window
  shows the macOS error code. It can be switched off (`talkFromAnyApp` in defaults).
- The reactor follows microphone loudness while listening and pulses on each
  spoken word. The word pulse is timing, not measured speaker volume.

## Clap to return

`ClapListener` owns a separate audio engine that runs only while the user has the
feature on. `ClapDetector` looks for a loud, bright sound that fades quickly. A
double clap is exactly two, with quiet before and after.

- It's off by default. It stops for push-to-talk, screen sleep, screen lock, system
  sleep and user switching. An open microphone holds a macOS assertion that
  prevents idle system sleep, so stopping with the screen matters.
- It also stops while the main window is key, which only the window being used is
  (3 December 2026). Claps exist to bring that window back. The control window
  doesn't count, so the tuning readouts there still work.
- Samples are examined in the audio callback and never stored.
- Lock and unlock use macOS notification names that Apple doesn't document. If one
  is missed, becoming the active app clears the pause.
- `DisplayCoordinator.bringForward` activates the app and also asks macOS to open
  it. When tested from a timer with Calculator in front, STARK LAB came forward
  after over a minute in the background, and when hidden or minimised.
- **Don't test activation with a menu command driven by background automation.**
  Such a tool may keep the other app in front, which looks like a failure.
- A pair with the right shape must then pass two checks. It's ignored if a key or
  mouse button was used during or just before it. `CGEventSource` gives only the
  time since the last input, needs no permission (checked from a separate app
  without input-monitoring access) and never says which key.
- It must also sound like clapping to Apple's `SNClassifySoundRequest`
  (0.5 s window), scoring above any of knock, tap, thud, typing or door, and above
  a minimum set by the sensitivity. If the check can't run, nothing happens.
- Why: the user found spacebar taps and knocks on a wall or table triggered the
  first version, which judged only shape and timing. Generated test sounds had
  not shown this.
- To do this, the last 3 seconds of audio are held in memory and overwritten.
  Nothing is written to disk. Verdicts and sound-label scores are logged.
- The detector is tested with generated audio. The recogniser accepted two of
  Apple's clap loops (51% and 59%) and rejected five synthesised speech
  recordings. Those aren't the user's claps or knocks.

## On-device model

- Each request builds a new model session from the app's transcript. Only completed
  exchanges are sent, within a character budget; older ones are dropped if the
  model reports that the context is too long.
- The model is small and sensitive to instruction wording. A loose description of
  the `open` command made it invent commands, and a cautious version made it refuse
  simple questions. **Re-test against the real model after editing
  `ModelResponder.instructions`.** Unit tests use a fake model and can't catch this.
- Keep the internet limit narrow. A broad "live information" rule made it refuse
  to explain photosynthesis or electrolysis, and a three-sentence cap cut detailed
  answers short. The instructions now allow longer explanations and name only
  today's weather, today's news and current prices as needing the internet.
- **Weather became a command (3 December 2026).** The instructions now name only news and
  prices as needing the internet, and say to answer weather questions with "say weather in
  and the city's name". Two runs on the real model: science explained, news and prices
  declined, email refused. Weather phrasings that reach the model are answered unevenly
  (sometimes just "check the weather"). One sum came out garbled in one run.
- With the current wording, two runs of a short manual question set explained the
  science questions, declined weather and news, and claimed no actions. That's a
  small sample. Seen in those runs: one garbled sentence in an electrolysis answer,
  and suggestions such as "You can open Chrome" or "open the email app", which
  mean you would do it yourself. **Check study answers against a reliable source.**
- **Streaming (added 2 December 2026).** `AssistantResponder.replyStream` yields the
  reply as it grows (`ReplyProgress`: the whole text so far, plus `isComplete`). The
  default wraps `reply`, so commands and fakes still arrive in one piece and are spoken
  whole, exactly as before. `ModelResponder` streams from `LanguageModel.stream`
  (Apple's `streamResponse`), cleans each snapshot with `PlainText`, and holds each one
  back a step so the last can be marked complete. `AssistantSession.converse` shows the
  growing text and feeds `SentenceSplitter` (a sentence ends at . ! ? plus a space or
  newline; abbreviations, decimals and list numbers don't count; sentences under 24
  letters join the next) into a queue that a child task speaks one sentence at a time.
  Stop or a new message cancels both. `prepare()` (called when listening starts and at
  launch) prewarms the model.
- **Measured on 2 December 2026** with a script against the real model: a warm reply
  takes about 1.1 s to its first words and 1.1–4 s in total (the first sentence is
  ready about 0.7 s before the end of a long answer), and a cold model took 2.9 s to
  start against 1.2 s prewarmed. Small samples, one Mac. Streaming therefore saves
  little on short answers; the bigger fixed costs are the 1.6 s end-of-speech pause
  (`SpeechEndpointDetector.pause`) and the model's own ~1 s to first words.
- It has also suggested saying "open Downloads", which can't work. The "not found"
  reply explains that only apps can be opened.

## Automation safety

Actions are limited to opening installed apps and the cases of `AssistantAction`.
At the user's request, any installed app can be opened, including sensitive ones
such as Terminal and Passwords.

- Only apps found by `ApplicationScanner` can be opened. Typed or spoken text is
  only compared with names, never used as an app path, and names aren't guessed.
- **AppleScripts are fixed text. User words are passed only as arguments.** Never
  build a script or a shell command by inserting them. `osascript` and
  `shortcuts` are run directly with an argument list, with no shell.
- Web links are built with percent-encoding, and website names must be plain domains.
- Shortcuts run only on an exact (case-insensitive) name from the user's own list.
  What a shortcut does is up to the user, and STARK doesn't ask for confirmation.
- No built-in task sends anything to another person or deletes anything. **Add a
  confirmation step before adding one that does.**
- An unknown "open X and <task>" does nothing at all, rather than half of it.
- Only the user's newest message can trigger an action. Replies, including the
  model's, are never parsed. Commands use fixed rules, not the model, because the
  model has invented commands in testing. **One agreed exception (3 December 2026):** with
  "Let STARK control my Mac" on, ChatGPT can ask for steps; see "Controlling the Mac".
- Replies claim success only after a step succeeds. Stop prevents a pending task
  and ends a running script, but can't undo one that has already acted.
- macOS leaves Safari out of folder listings, so the scanner adds it explicitly.

## Netflix profiles (experimental)

Netflix shows "Who's watching?" every time, and documents no way to open a profile
by link. An unofficial `SwitchProfile?tkn=` link existed in old sources but was
untested, so the developer chose to press the profile through Accessibility.

- `NetflixProfilePicker` reads the front browser's focused window, only inside the
  web area (so the browser's own profile button can't match), requires the heading
  (`NetflixProfile.isPickerHeading`), and presses only if exactly one pressable item
  matches the name. It sets `AXEnhancedUserInterface` (and `AXManualAccessibility`) so
  Chrome builds its page tree. Chrome refuses `AXManualAccessibility` (error -25205) and
  without `AXEnhancedUserInterface` exposes only its toolbar, never the page (found 2 December
  2026 from the "Last attempt" diagnostics, which record counts only).
- Only known browsers are touched. It never types, and PIN prompts are left to the user.
- "Selected" requires the heading to disappear afterwards.
- **Safari (3 December 2026):** the first press did nothing there (the user switched from Chrome; STARK
  reported pressing the name while the picker stayed). Safari exposes far more elements as pressable
  than Chrome, so the nearest pressable item was probably the name text, not the profile link. Now
  `select` tries, until the picker goes: AXPress on the enclosing `AXLink`/`AXButton`, AXPress on the
  nearest pressable item, then a single mouse click at the centre of the link or name (only if that
  point belongs to the browser, which stays front; the pointer is put back). The "Last attempt" line
  says which were tried and how the name was found. The user confirmed it works in Safari on 3 December
  2026 (which of the three steps succeeded wasn't reported).
- Confirmed by the user on 2 December 2026 in Chrome ("It works now"): "Alex" was chosen
  after the `AXEnhancedUserInterface` fix. Other browsers are untested.

## Playing on Netflix

Added 3 December 2026 because the same request through ChatGPT took 21 s. `NetflixPlayer` (core)
uses `MacScreen`: open `netflix.com/search?q=…`, press the result whose name equals the title,
press Play or Resume **only inside the pop-up**, and report playing only when the address is
`netflix.com/watch/…`. It stops if a browser isn't in front, and never substitutes a similar
title. It relies on how Netflix labels its page, so a redesign can break it.

"Go to Netflix profile X and play Y" (4 December, after the whole tail was taken as the name)
chooses the profile and then plays. `ProfileChoice.noPicker` means a netflix.com page loaded
with no "Who's watching?" screen (6 looks with over 300 items, or none in 20 s): it plays in
whatever profile Netflix is in, as the user asked, and says it didn't check which.

## Playing on YouTube

Added 4 December 2026 (the user asked for the Netflix speed on YouTube). `YouTubePlayer`: open
`youtube.com/results`, press the first titled `youtube.com/watch` link carrying `pp=ygU…` (the
mark on real search results; the first try pressed an advert's "Watch" button, which is a plain
video link without it), skipping playlists but not `list=RD…` stations, wait
for `/watch`, and claim playing only on seeing the player's "Pause (k)" button (it presses "Play
(k)" once if the browser held it back). Reading the whole results page took 2–3 s, so it now
reads only the video links (`MacScreen.links(containing:)`), in page order, and takes the one of
the first five with the most of the asked words (YouTube's order breaks ties). Category `youtube`
logs counts and seconds. `ScreenElement.url` was added for links; it is not part of
what ChatGPT is shown. Relies on YouTube's page layout.

## The 3D reactor

Added 2 December 2026. The one item left from the original brief.

- **Source and build:** `Reactor3D/` is a small Node project (Three.js 0.187, esbuild). `npm run build`
  bundles `src/main.js` and Three.js into one minified file (about 600 KB) at
  `Resources/Reactor3D/reactor3d.js`, beside `index.html` and Three's MIT licence. The built files are
  checked in, so building STARK LAB needs no Node. `build-app.sh` copies the folder into
  `Contents/Resources/Reactor3D` before signing. A test fails if the checked-in bundle no longer matches
  the source.
- **Hosting:** `Reactor3DView` is an `NSViewRepresentable` around a `WKWebView` with a non-persistent data
  store, a transparent background (`drawsBackground` off) and no browser menu. It loads the bundled page
  with `loadFileURL`. Navigation to anything but that page is refused, pop-ups are refused, and the
  page's Content-Security-Policy is `default-src 'none'; script-src 'self' file:`, so it cannot fetch,
  open sockets or use `eval`. Checked in a real web view: an attempt to navigate away stayed on
  the page and a `fetch` was blocked.
- **Messages:** Swift to page only as `Reactor3DCommand` lines (`STARK.setState("listening")`,
  `setLevel(0.500)`, `clearLevel()`, `pulse`, `setActive`), built from enum names and clamped numbers
  and checked against a pattern before use (tested against injection). Page to Swift: only
  `{type: "status", value: "ready" | "unsupported"}` on one named handler; anything else is ignored.
- **Following the voice:** while listening or speaking and visible, a 30 Hz timer sends
  `VoiceSignal.level()`; otherwise nothing is sent. Duplicate commands are skipped.
- **Look:** transparent canvas over the SwiftUI backdrop. There is no bloom pass (it would break
  transparency and cost battery); glow is additive shapes. Meshes and lines use premultiplied additive
  blending; **sprites need `THREE.AdditiveBlending`**, because the sprite shader doesn't multiply by alpha
  (using the other blend made a flat disc). Snapshotting a transparent WebGL view loses the glow, so
  check pictures against an opaque page.
- **Efficiency:** idle renders 30 fps, others 60; `setActive(false)` stops the loop when the stage isn't
  visible (`WindowActivity`); the pixel ratio steps down (2, 1.5, 1) if frames overrun their budget for
  1.5 s, never back up; reduced-motion removes rotation and drops to 15 fps. Measured about 55 fps in the
  real web view.
- **Released when unseen (3 December 2026):** after the stage has been out of sight for 60 s,
  `ReactorStage` removes `Reactor3DView`, which ends the page's web process, and puts it back when
  the window can be seen. Measured with STARK hidden: about 367 MB in all its processes before,
  about 205 MB after. The reactor was back within about 2 s of showing the window.
- **Switch and fallback:** `StageStyle` (`use3DReactor` in defaults, default on). If the page reports
  `unsupported`, fails to load or is missing, `markUnavailable` shows the flat reactor without
  changing the saved choice.
- Not checked: how it looks and feels inside the full stage layout in the real window, battery use over a
  long session, and external displays.

## System controls

Added 2 December 2026. `AssistantAction.system(SystemAction)`.

- **Parsing** (`SystemParser`): exact phrase lists, so a sentence has to be one of the known
  forms ("how do I turn on dark mode", "dim the lights", "lock the door" do nothing). Brightness
  levels are a whole number 0–100 in digits or words, plus "maximum", "lowest", "half". Shut down,
  restart, log out and sleeping the Mac are not parsed at all (tested).
- **Dark mode:** two fixed AppleScripts (`darkModeGet`, `darkModeSet`, argument "true"/"false"), run
  through the existing `run`, so they need Automation permission for System Events. The performer
  reads the setting, changes it, reads it again, and reports what macOS now says.
- **Brightness:** `DisplayBrightness` loads Apple's private `DisplayServices` library with
  `dlopen`, finds the built-in display and calls `DisplayServicesGetBrightness`/`SetBrightness`.
  Private, so it could break in a future macOS; every failure is quiet and STARK says it can't change
  brightness. Steps are 10 points; never below 5 (`BrightnessLimits`); after setting, the level is
  read back and a mismatch is reported instead of claiming success. Checked on this Mac with a real
  round trip (53.8 to 43.8 and back).
- **Do Not Disturb:** runs the user's Shortcuts "Do Not Disturb On" / "Do Not Disturb Off" through the
  existing Shortcuts support; no public API sets a Focus. Missing Shortcuts get step-by-step help.
- **Lock:** a fixed AppleScript pressing control-command-Q via System Events (needs Accessibility;
  osascript error 1002 is turned into a plain explanation).
- **Display sleep, screenshot, battery:** `/usr/bin/pmset displaysleepnow`, `/usr/sbin/screencapture -x`
  to `~/Desktop/STARK Screenshot <date>.png` (the file name comes from the date, never from the user's
  words), and `pmset -g batt` parsed by `BatteryStatus.parse`.
- Everything is reversible and none of it touches the user's files, apart from the screenshot file.
- Not tried in the app: dark mode and lock (they would flip the user's screen), the screenshot (needs
  Screen Recording permission, which a prompt must grant), display sleep, and the Do Not Disturb
  Shortcuts.

## Follow-up listening

Added 2 December 2026.

- `ReplyProgress.expectsFollowUp` is set on the final element of a reply. `ModelResponder` sets it for
  a real answer (not for a refusal or "unavailable"). `CommandResponder` sets it for model replies
  it passes through, and for its own replies when `asksForMore` is true: the text ends with "?" or
  contains `Say “`. Confirmations and errors don't.
- `AssistantSession.converse`, once it has spoken the whole reply and gone idle, calls
  `listen(followUp: true)` if `listensForFollowUp`, the exchange came from the microphone
  (`submit(_, spoken: true)`), the reply invited it, and nothing else (an announcement) has taken the
  floor. Typed messages never qualify.
- A follow-up waits 350 ms so STARK's own voice dies away, then the 6 s timer
  (`followUpWindow`) starts at the moment the microphone opens. The first partial transcript cancels
  the timer so nobody is cut off mid-sentence. On expiry with nothing said, `endSilentFollowUp`
  cancels quietly (no "I didn't hear anything": `finishedListening` skips that for follow-ups).
- `isFollowUp` is observable; the badge shows "LISTENING FOR A REPLY". The on/off switch is stored
  in defaults (`listenForFollowUp`, default on) by the app, not by the core.
- Found by tests: the timer originally started before the 350 ms pause and could end a follow-up
  before the microphone opened.
- Not covered by `swift test`: the real microphone (does STARK's own voice leak into the start of a
  follow-up?), and how 6 s feels.

## Login item, quiet start and menu bar

Added 2 December 2026.

- `LoginItem` wraps `SMAppService.mainApp` (register, unregister, status: enabled, not registered,
  requires approval, not found). It is the system's own Login Items list, so there is no separate
  launch agent to leave behind. `openSystemSettings` goes to the Login Items pane.
- **Quiet start:** `LoginItem.launchedAtLogin` is true when the open-application Apple event carries
  `keyAELaunchedAsLogInItem` (the standard check), or when `--background` is passed. Then
  `DisplayCoordinator.start(showWindows: false)` makes both windows but does not order them front,
  and the app does not activate. The first call to `bringForward`, `showStage`, `showControlPanel`
  or `toggleStageFullScreen` arranges and shows them (`revealIfNeeded`). The hidden stage reports
  itself not visible, so the reactor stops drawing.
- `applicationShouldTerminateAfterLastWindowClosed` is now false: STARK lives on in the menu bar.
- `MenuBarItem` is an `NSStatusItem` with a template image drawn in code; its menu is refreshed when
  it opens (`menuNeedsUpdate`).
- The icon (`Resources/AppIcon.icns`, referenced by `CFBundleIconFile`, copied by `build-app.sh`) is
  the reactor drawn by the Windows version's `reactor.js` into a rounded square with a transparent margin.
- Not testable by `swift test`: registering needs a real app bundle and a login. The `--background`
  flag exists so the quiet start can be tried without logging out; the real login launch has to be
  tried by logging out and in.

## Timers and alarms

Added 2 December 2026.

- **Parsing** (`TimerParser`, `DurationParser`): the sentence must begin with a timer form, so
  "what is a timer" and "remind me to set a timer" do nothing. Lengths: digits or words,
  "an hour and a half", "half an hour", "1 hour 30 minutes", a bare number meaning minutes.
  Alarm times reuse `ReminderTime` (so "7" with no am/pm means the next 7 o'clock, and the reply
  says am or pm). Cancelling never guesses: with several running and no name given, it lists them.
- **Performing** (`ActionPerformer.timer`): replies say "set" only after `SystemControl.addTimer`
  succeeded. Timers run 1 second to 24 hours.
- **Keeping** (`TimerStore`, app): one `Task` per timer sleeping on the continuous clock, which counts
  Mac sleep time, so a timer due during sleep fires on wake with its lateness reported. They are
  saved as JSON in defaults (`starkTimers`) and rescheduled at launch; ones already past fire at
  once. A `.userInitiatedAllowingIdleSystemSleep` activity stops App Nap delaying them without
  keeping the Mac awake. Checked with a script using real 0.4–1.3 s timers (order, cancel, restart,
  overdue); the app-level wiring is not covered by `swift test`.
- **Alerting** (`TimerAlerts`): a Glass chime every 3 s up to 20 times, a spoken and written
  announcement through `AssistantSession.announce`, and a notification. Each timer also gets a
  notification scheduled 4 s after it is due, which only appears if STARK was closed (a running
  STARK removes it when the timer fires). Foreground banners are silent because STARK chimes itself.
- **Announcements** (`AssistantSession.announce`): queued and spoken only when the session is idle,
  so they never talk over a recording or a reply. `stop()` clears the queue and calls `onStop`, which
  silences the chime.
- Not possible: waking a sleeping Mac or sounding while it is off.

## Files from one folder

Added 2 December 2026. The user chooses a single folder (`FileFolder`, `NSOpenPanel`, stored
as a path in defaults: `filesFolderPath`, `openFilesFromFolder`). The app is not sandboxed, so
macOS's own prompts for Documents, Desktop and Downloads are what guard those places.

- `FolderScanner` (core, tested on a real temporary folder) lists the files: plain files only,
  hidden files and links left out, app bundles not entered, at most 5 levels and 20,000 files.
  `isOpenable` also refuses blocked extensions (`FileSafety.blockedExtensions`: programs,
  installers, disk images, scripts, including Python and Ruby because Python Launcher runs
  `.py`), extensionless executables, and types that conform to executable, application,
  script or disk image. Anything whose resolved path isn't inside the folder is dropped.
- `FileCatalog` matches what was said (case, punctuation, accents, "dot pdf", partial names). When nothing matches, a last tier forgives typos: every word must be within 1 letter (4–6 letters) or 2 letters (7 or more) of a word in the name, and words of 3 letters or fewer must be exact. Ties are listed, not guessed. Found 2 December 2026 when "chemistry texbook" failed while "Chemistry Textbook" worked: the cause was the typo, not case.
  Several matches mean a list and nothing is opened, including same-named files in different
  subfolders.
- `FileFolder.open` checks again at the moment of opening (inside the folder, still openable),
  then `NSWorkspace.open`. The reply says "Opened" only after that succeeds.
- Parsing: "open file/document X" is a file request; plain "open X" looks for an app first and
  falls back to a file only when no app or known site matches. Model replies are never parsed,
  as with every other task.
- `ModelResponder.instructions` still says the model "cannot open files or folders". That was
  left alone on purpose, because editing it needs a re-test against the real model; commands are
  handled before the model, so it only affects loosely phrased requests.
- File names (first 60) go to speech recognition as contextual strings, on device.
- Race fixed on the way: after streaming replies, `AssistantSession.converse` must check for
  cancellation before starting, or Stop pressed right after a command could let it run.

## Routines

A routine is a name plus command strings. `CommandResponder` matches the user's
newest message against saved names first, then runs each step through the same
parser and performer as a typed command. **Keep it that way:** a step must never
get more power than a typed command, and must not run another routine or reach the
model. Validation rejects names whose trigger phrases are already commands, which
is what makes matching routines first safe. Saved data that can't be decoded is set
aside under `routines.unreadable`.

When testing the editor, don't trust background automation typing into the
`TextEditor`: it scrambled the text, while typing through `NSTextView.insertText`
in a harness kept the text and cursor correct.

## Answering with ChatGPT

Added 3 December 2026 at the user's request, reversing the earlier "no cloud AI" choice. It uses
OpenAI's documented [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source)
flow for locally run apps (pages read that day; a preview). Written from those pages; no code from
Roamies or gg-framework, whose licences differ.

- **Sign-in** (`Intelligence/ChatGPTSignIn`, app `ChatGPTAccount`): browser, PKCE, a callback
  listener bound to 127.0.0.1 (`LoopbackCallback`). The first sign-in registers with
  `dynamic_agent_client`; the issued client ID is kept and reused. The ID token's RS256 signature,
  issuer, audience, expiry and nonce are checked, and the plan scope must be granted.
- **Storage:** one Keychain item. Tokens are never logged. Refreshes are serialised because each
  replaces the refresh token. A network failure keeps the sign-in; a refused token clears it.
- **Answers** (`ChatGPTModel`): `POST api.openai.com/v1/responses`, `store: false`, `stream: true`,
  success only on `response.completed`. No tools are offered, and replies are never read as
  commands. `RoutingResponder` picks it or the on-device model on each question (below). Errors are
  spoken plainly and there is no silent switch between them.
- Only `auth.openai.com` and `api.openai.com`, HTTPS, ephemeral session, redirects refused.

## Who answers

`Intelligence/AnswerRouting`: `RoutingRules` (word patterns, no model) and `RoutingResponder`.
It runs only after commands, and only chooses an answerer. Order: switch off → Apple; named
answerer; private → Apple; live news or prices → fixed refusal; operate the Mac → ChatGPT if
control is on, else Apple (which declines); short follow-up → last answerer; follow-up too long for Apple
→ ChatGPT; writing, code, planning, comparing, steps → ChatGPT; else Apple.

- "Operate the Mac" includes any command-shaped sentence that reaches the router, since
  `CommandResponder` only passes one on when commands can't do all of it.
- Anything sent to ChatGPT goes through `withoutPrivate`, which drops private exchanges and
  follow-ups to them. A message recognised as holding a password, key or card number is not sent
  even when ChatGPT is named; other private topics are. It all judges by words and is no
  guarantee, and what `ControlResponder` reads from the screen isn't filtered.
- Both responders are built with `throwsWhenUnavailable`, so the router can fall back. It does so
  only when nothing has been said, and says which answered. No fallback for private questions,
  named answerers or Mac tasks. ChatGPT is only ever the user's own plan, and only with the switch on.
- The answerer is stored on the message (`answeredBy`) for the follow-up rule and the tag.
- The INTELLIGENCE row, with ChatGPT on, names who gave the newest reply (APPLE or CHATGPT), or
  AUTO when that reply wasn't a model's. Off, it shows the on-device model's state as before.
- Logged under category `routing`: rule and answerer names only.
- The Mac-control rule replaced "everything goes to ControlResponder when control is on": a Mac
  request phrased in a way `operatesMac` doesn't know now goes to Apple, which declines.

## Controlling the Mac

Added 3 December 2026 (part A), with limits the user agreed. Off by default, and only with
ChatGPT answering on. `ControlResponder` offers six function tools (look, open_app,
open_website, click, type_text, press_key) and runs one step at a time. Fixed commands are
still matched first and never reach it, with one exception: an "open X and Y" where X isn't an
app or Y isn't a task commands know is passed on (the user hit this with "open Wikipedia and
search for black holes", which only said there was no app called Wikipedia). Only the user's
newest message starts a task.

**The limits are in code (`ControlRules`), not in the model's instructions**, because screen
content can try to mislead the model (prompt injection). That risk is reduced, not removed.

- Closed apps are not even read: STARK itself, terminals, script and code editors, Shortcuts,
  AI assistants, password managers, Keychain, System Settings and similar. It's a list of
  bundle identifiers, so an app not on it is open. Add to it when in doubt.
- A click asks first if the name has a risky word (send, delete, pay, post, replace and so on),
  is empty, or is in a dialog and isn't Cancel or Close. A misleading name gets through.
- Never types into password fields or fields named like codes or card details, or a run of
  13 or more digits. Typing over a selection asks.
- Return asks everywhere except a TextEdit or Notes text area, showing the field's text. Save
  asks. There is no delete, close or quit key. A website the user didn't name asks, and only a
  plain domain can be opened.
- The question is a floating panel with Cancel and Allow that takes no focus; no answer in 60 s,
  Stop, or Cancel ends the task. The front app is checked again after the answer, and the
  element is re-read before it is pressed.
- **What gets listed (after the user's first Netflix try, 3 December 2026):** 87 s, and Resume
  was never pressed although it was on screen from 29 s. Likely cause, not proven: only the first
  180 items in page order were listed, and the pop-up came last. Now the whole window is
  gathered, then a pop-up's items, then visible ones are listed (`ScreenOrder`). Earlier screen
  listings are dropped from later requests. Only alert dialogs make every click ask.
- **Second try, same request:** it played in 21 s (user's report). The log showed 344 items of
  interest with the pop-up open, 122 of them in the pop-up, so the old first-180 listing would
  likely have dropped all of them. Reading a window took under 0.15 s and a click 0.6 s; most
  of the time was ChatGPT's replies, 1.2 to 2.4 s each over about ten steps.
- Timings and counts are logged (`subsystem == "com.starklab.assistant" && category == "control"`),
  never screen contents, typed text or the request.
- 25 steps and 120 s of working time at most. Stop (⌘., ⌃⌥Space, the menu) cancels.
- `MacScreen` acts through Accessibility: `AXPress`, focus, and inserting text into the
  selection. No shell commands (stage 3).
- **Typing in web fields (3 December 2026, agreed by the user).** Searching Wikipedia in Safari
  failed: about six tries over 24 steps. Cause, as the log later showed: Safari accepts the
  inserted selection and doesn't show it. Now, if the text doesn't show and the one-line field (text field or combo box) is
  unchanged: an empty one has its value set; failing that, the text is sent as key events to the
  app, rechecking before each piece that the cursor is in that same field and it isn't secure.
  Line breaks and control characters become spaces. Text areas never get either. `TypingRules`
  holds the tested part. Two unconfirmed tries in a row now end the task. The log says which
  way worked.
- **Part B, pictures (3 December 2026; the user chose "see and click").** `screenshot` captures
  only the front app's focused window with ScreenCaptureKit (needs Screen Recording), after the
  closed-app check, at most 1400 px wide, as JPEG; only the newest is resent. `click_at` moves the
  mouse, clicks and puts it back. Before that, the window must not have moved and the element at
  that point must belong to the same app. It asks, with the spot ringed on screen, unless macOS
  reports a button, link or the like there with a name that isn't risky. Unreadable apps can't be
  typed into.
- "Done" in a reply is the model's word. It is told to look again and to say when it can't
  confirm, but the app does not check.

## News, scores and prices

4 December 2026, the user's choice over ChatGPT's web search and a SearXNG install.
`Research/LiveLookup` (`LiveLookupResponder`) is called by `RoutingResponder` for the live
information rule, with ChatGPT on or off; private questions never reach it. It opens
`google.com/search` in Safari with activation off, marked with `starkid=`, reads that tab's text
with a fixed script, closes only tabs carrying the mark (also on failure or Stop), and gives about
3,000 characters to Apple's model, which has no tools. A bot check is reported, not got past.
This replaces the earlier rule that such questions are declined. A reply of up to four words straight
after a lookup ("India?") searches the first question again with those words added; without this the
user got the previous answer repeated.

## Research in Safari

Added 4 December 2026 (the user asked, with a five-tab cap). `Research/WebResearch`:
`ResearchRequest` (fixed command, checked before other commands), `SearchResults`,
`ResearchResponder`. Steps are code, not the model: a new window searched with Safari's own
engine (`search the web`; the first version used DuckDuckGo, which the user didn't want), the
links read from the rendered page by Accessibility (`MacScreen.safariLinks`, matched to that
page's address), then tabs until
`maximumTabs` (5, search included) or the results run out; then ChatGPT is given the topic and up
to 6,000 characters per page, with no tools and no conversation history.

- Three fixed AppleScripts search, open tabs and read the `text` of tabs in that one window; the
  topic is passed as an argument, never put into a script.
- Results are chosen only by where links go: search engines' own hosts are dropped, so it isn't
  tied to one engine.
- The summary is shown, not spoken (`ReplyProgress.spoken` replaces what is said); "tell me what
  you found" reads the latest one, kept in memory only (4 December, the user's request).
- Every Safari script gives up if Safari doesn't answer (8 s to open a tab, 5 s a read). On the
  second run with Safari's own engine, opening the third result never returned. Cause not proven;
  suspect the Accessibility detail left on after reading links, which is now switched off again.
- Reading stops after about 30 s and sums up what it has. Category `research` logs counts and
  seconds only.
- Only HTTPS pages with real domain names are opened; video, social, webmail and PDF are skipped.
  A tab is read only if it is still on such an address.
- The summary needs both ChatGPT switches. Private topics aren't sent; secrets aren't searched.
- Page text can try to mislead the summary (prompt injection). It can't make anything happen,
  but the words of the answer could be wrong.
- No bot checks are got past: if the search page shows one, there are no results and STARK says so.
  ResearchGate is skipped: its check cost 15 s and a tab on the first real run.

## Weather

Added 3 December 2026, after the user asked why STARK couldn't give the weather and chose
Open-Meteo (free for non-commercial use, no key; terms read that day: 10,000 calls a day,
logs kept 90 days, CC BY 4.0 credit required). It is a fixed command, so the model never
makes up a forecast. Requests go only to `geocoding-api.open-meteo.com` (the city name) and
`api.open-meteo.com` (its coordinates), over HTTPS with an ephemeral session.

- No city, a country or a state: STARK asks which city and sends nothing. It never uses
  Location Services. States are listed because the search finds small towns of the same name
  ("California" gave one in Missouri, "Goa" gave Genoa).
- `WeatherPlaces` also maps old and short names ("Bangalore" gave a town in Pakistan). The list
  comes from trying names that day and is surely incomplete; the reply names the place in full.
- The bare city that answers "Which city?" is accepted only as the user's very next message.
  `CommandResponder` remembers which of the user's messages it asked after; it does not read the
  reply, so the model saying the same words changes nothing.
- Names from the service are cut to 60 characters with control characters removed.
- The temperature phrasings need "in <city>" or "outside", so "the temperature of the sun"
  still goes to the model.
- **Further questions (3 December 2026, the user asked for it):** `WeatherFollowUp` and a
  `WeatherChain` in `CommandResponder`. It applies only to the user's very next message after a
  weather answer, and keeps the city, day and topic. A sentence counts only if every word is a
  weather word (besides a city, day or hour), so anything else falls through to the models and
  ends the chain. Each question fetches the forecast again; the city isn't searched again. Other
  commands still come first. The request now also asks for hourly temperature, rain chance and
  sky, and current humidity, wind and "feels like", sunrise, sunset and UV: same host, and still
  only coordinates are sent. Replies are never read.

## Music

`musicFind` returns library tracks whose titles contain the text, `SongMatcher`
chooses one, and `musicPlayTrack` plays it by persistent ID. The choice is made in
Swift so it can be tested. The first version required the whole spoken artist text
to appear in the track's artist field, which fails for multi-artist tracks.

**Songs outside the library open in the Music app.** `AppleMusicCatalog` queries
Apple's song search (`itunes.apple.com/search`), `SongMatcher` picks a result by the
same artist rule as for the library, and the song's page is opened with Music named
explicitly, so it can't go to a browser. The user presses Play.

- The user first chose this over automatic playback, then asked to try auto-play
  (see below). They also didn't want the browser, used by the previous version.
  Before that, a `music://…/search` link showed no results in Music.
- This and the weather are the only network requests in STARK's own code. It uses an ephemeral
  session and needs no key. Apple's archived Search API page states no price or
  rate limit, so don't assume either.
- The link in the reply is untrusted: only an `https://music.apple.com` song or
  album-track address is accepted, and the `music://` link is rebuilt from it.
- Searches are tried from most to least specific, at most four per request.
- Replies say STARK *asked* Music to open the page, because it can't see whether
  Music showed it.

AppleScript only reaches the user's library. Playing any catalogue song would need
another route, such as MusicKit, which needs developer setup. Whether a free
developer account is enough wasn't confirmed. Computer-use tools are blocked from
the Music app, so its screen has to be checked by the user.

## Music auto-play (experimental)

At the user's request, after opening a song page `MusicAutoPlayer` reads Music's
focused window through the Accessibility API and double-clicks the song title.

- Off by default. It needs a permission only the user can grant, which is broader
  than this feature uses.
- It clicks a title only when one choice is clear (`AutoPlay.choose`), skips
  toolbars (the now-playing title), requires Music to be frontmost, and checks that
  the screen point belongs to Music's process. Keep these checks.
- Success is claimed only if `musicNowPlaying` reports that title. Music may not
  describe streaming tracks, in which case the reply says it couldn't confirm.
- **Written without seeing Music's interface.** Computer-use tools are blocked from
  Music, and the developer didn't work around that by inspecting it another way.
  Whether Music exposes the title this way is unknown. "Last attempt" reports only
  counts, which the user can pass on.
- Ad-hoc signing means each rebuild invalidates the Accessibility grant. A stable
  signing identity would fix that.

## Decisions

**Swift Package, not an Xcode project.** It builds with the Command Line Tools,
keeps project configuration readable, and still opens in Xcode.
`scripts/build-app.sh` assembles and ad-hoc signs the `.app`.

**AppKit lifecycle with SwiftUI content.** Placing windows on specific screens and
handling full-screen transitions needs direct `NSWindow` control. macOS can't
cleanly move a full-screen window, so `DisplayCoordinator` exits full screen,
moves the window, then enters again.

**One source of truth.** `AssistantSession` owns the state. Both windows observe
the same instance, so they can't disagree.

**Integrated animation phase.** `time × speed` would make rings jump when the speed
changes. `ReactorDynamics` accumulates phase and eases between profiles. Colour is
derived from the blended profile, so it eases too.

**Canvas, not Metal shaders.** The Command Line Tools have no Metal shader compiler.

**No invented data.** Telemetry is read from the system, and module status reflects
real availability. The signal is simulated only in preview mode, which is labelled.

## Performance

Measured on an A18 Pro MacBook with 8 GB, built-in display, release build.
Figures are the app's own average CPU as a percentage of one core. They exclude
the system's window compositor. They were taken before voice and the model were
added, and haven't been repeated.

| Condition | CPU |
|---|---|
| Idle, both windows visible | about 21% |
| Speaking preview | 25–28% (sampled before only the header spacing changed) |
| App hidden | about 4% |

Measures taken so far:

- Background particles use `CAEmitterLayer`. An earlier full-screen `Canvas`
  version took idle use to about 42%.
- The idle reactor is capped at 24 fps and the control window's reactor at 20 fps.
- Reactor animation pauses when its window can't be seen.

A larger external display has not been measured and will probably cost more. If it
matters, the next step is to move the reactor's static and rotating rings into Core
Animation layers.

## Not yet verified

- **Answer routing (added 3 December 2026).** Unit tested with stand-in models. In the running app
  the user reported that these behaved as expected: an everyday question and its follow-up
  (Apple), writing a poem and naming ChatGPT (ChatGPT), a password question (Apple) and the news
  refusal. Not reported: fallback when offline or over a limit, a long conversation, Mac requests
  with control off, Apple's quality over time, or how often real speech is misjudged.
- **Typing in web fields (added 3 December 2026).** The rules and the two-try stop are unit
  tested. "Open Wikipedia and search for black holes" in Safari then worked (user's report). The
  log showed the insert accepted but not shown, then setting the contents worked; about 22 s.
  Never run: the key-press fallback. On sites whose scripts track the box, a set value may show
  while the site ignores it, giving a false "Typed". Some earlier failed tries returned at once,
  so no text was sent; that didn't recur and is unexplained (the log now says why if it does).
- **Weather follow-ups and named times (added 3 December 2026).** Unit tested, and one scripted
  conversation was run against the live service. The user reported that a time in the question,
  low time, rain, "and today", a second city and then an unrelated question all worked in the app.
  Not reported: humidity, wind, "feels like", sunrise, sunset or UV in the app, or by voice.
- **Research in Safari (added 4 December 2026).** The first version (DuckDuckGo) ran for the user:
  five tabs, three pages summed up, 34 s. Searching with Safari's own engine and reading its links
  by Accessibility ran once: Google gave 45 links and 7 results, then opening the third stalled.
  The time limits and the quiet summary added after that have only been unit tested.
- **YouTube play (added 4 December 2026).** First run in Safari pressed an advert and claimed it
  played; the search-result mark added after that is unit tested only. The mark was seen on the
  live site in another browser, signed out. If YouTube drops it, STARK picks nothing. With the
  mark, the app found results and pressed one three times (log). The quicker link reading and the
  title matching added next have not run in the app.
- **News, scores and prices (added 4 December 2026).** Unit tested; the read and close scripts ran
  on a real gold-price search (3 s, focus unchanged) and Apple's model answered from that page.
  Not run inside the app: opening from STARK, its Safari permission, news and score questions.
- **Netflix profile then play (added 4 December 2026).** Unit tested with a fake; the user then
  reported it worked in the app. Which path ran (profile screen or home screen) wasn't reported.
- **Netflix play command (added 3 December 2026).** The user reported that "open Netflix and play
  The Middle" played in under 7 s in Safari. Not reported: other titles, a title not on Netflix,
  Chrome or another browser, the "who's watching" screen, or a film with no pop-up.
- **Controlling the Mac (added 3 December 2026).** The rules and the step loop are unit tested
  with a fake Mac and a scripted model. In the running app the user reported that writing a note
  into TextEdit worked, that saving asked first (and Cancel stopped it), and that it stayed out
  of Terminal. Not reported: clicking buttons in other apps, browsers, stopping mid-task with
  ⌃⌥Space, the badge steps, long tasks, or any other closed app.
- **ChatGPT answers (added 3 December 2026).** Unit tested with fake replies and a throwaway
  signing key, and the callback listener was run with local requests. In the running app the user
  reported that signing in (ChatGPT Go plan) and a first answer worked. Not reported: renewing the
  token after an hour, staying signed in after a restart, SIGN OUT, switching back to the
  on-device model, a usage limit, or being offline.
- **Weather (added 3 December 2026).** Unit tested, and the parsing-to-reply path was run once
  against the live service with 15 city names. In the running app the user reported that asking
  about Canada and then answering "Toronto" worked. Not reported: tomorrow's forecast, "never
  mind", the Control window panel, or being offline.
- **Netflix profile choosing (added 2 December 2026).** The user confirmed it works in
  Chrome and Safari. Edge, Brave, Arc, Firefox and Opera are untested, as are profiles
  with a PIN.
- **3D reactor (added 2 December 2026).** The scene was checked in Chromium and in a real `WKWebView`
  (state changes, colour easing, about 55 fps, offline, locked down). The command layer is unit tested.
  Not seen inside the full stage layout in the running app, nor over a long session for battery.
- **System controls (added 2 December 2026).** Parsing, replies and safety limits are tested with a
  fake Mac (28 tests); brightness and battery were run for real. Not tried: dark mode, lock, display
  sleep, screenshot and the Do Not Disturb Shortcuts, nor the permission prompts they cause.
- **Follow-up listening (added 2 December 2026).** The logic is tested with a scripted microphone
  (14 tests). Not tried with a real microphone: STARK's voice leaking into a follow-up, whether 6 s is
  the right length, and whether the badge and sound cues feel right.
- **Login item, quiet start, menu bar, icon (added 2 December 2026).** The quiet start was checked
  by launching with `--background` (both windows exist, none on screen), and the user confirmed the
  menu-bar icon appears. Not confirmed (the user committed before reporting on them): the menu
  items, closing windows leaving it running, the login switch, and a real login. Note: this macOS
  does not list STARK's status item among `CGWindowList` windows, so it can't be checked by script.
  Open questions: whether macOS accepts this self-signed app as a login item from its current
  folder, whether the login launch really arrives with the login-item flag, and how the menu-bar
  icon and Dock icon look.
- **Timers and alarms (added 2 December 2026).** Parsing, replies, announcements and the store are
  tested (the store with a real-time script). Not tried in the app: macOS's notification prompt,
  the chime and spoken alert, the advance notification when STARK is closed, behaviour across real
  Mac sleep, and how speech recognition hears "ten minutes".
- **Files from one folder (added 2 December 2026).** Matching, safety rules and the scan are
  tested, including on a real temporary folder with links, scripts and hidden files. Not tried
  in the app: choosing a folder, macOS's folder-access prompt, opening real files, and how
  speech recognition copes with file names.
- **Streaming replies (added 2 December 2026).** The user reported it works and feels
  faster. No timings were taken in the app, and they didn't comment on the gap between
  sentences or on the prewarm benefit separately.
- **Global talk shortcut (added 2 December 2026).** The user reported it works, with the
  badge, from another app. Not checked: a second display, a full-screen app's Space, and
  whether the start sound is ever transcribed.
- **Routines (added 1 December 2026).** In the app, the Study mode example ran both
  steps, and the editor rejected an invalid routine. Saving a new routine, editing,
  deleting and starting one by voice haven't been tried in the app.

On 1 December 2026, after being given a list of features still to test, the user
reported "Everything works". They didn't say which items they tried, so the list
below is kept as the record of what hasn't been confirmed one by one.

- **Auto-play:** the user reported on 2 December 2026 that it works ("Music auto play
  works"), without saying which songs they tried. Songs whose page lists several close
  matches, and the "didn't click" path, haven't been confirmed. The selection rules and
  replies are tested with fakes.
- **Claps after the stricter checks:** that real claps are still accepted, and that
  the user's spacebar, wall and table knocks are now ignored.
- **Music.** On 30 November 2026 the user confirmed that searching for Which One
  opens its page in the Music app. Other songs' pages haven't been checked. In an
  earlier test, two song requests returned "not in your library", so the first
  lookup script ran. Playing a matched library track hasn't been observed.
- **Music, Notes and Reminders tasks.** Their scripts compile against the apps and
  the logic is tested with a fake system, but they haven't run, because macOS
  permission is the user's to give. The Apple Music search link, Maps, YouTube and
  running a real shortcut haven't run either. Volume, the shortcut name check and
  a Safari search were run in the app (the results page wasn't inspected).
- Returning from another app that is in full screen, and screen sleep and lock
  pausing.
- **Real microphone input.** Recording and recognition have not run live; they need
  permission granted by the user. The session logic around them is tested with a
  fake microphone.
- Placement, automatic full screen and hot-plug with a **physical external
  monitor**. The screen-assignment rules are unit tested, and the stage layout was
  checked with off-screen renders at 1920 × 1080 and 2560 × 1440.
- Reduce Motion behaviour has not been checked on screen.

## Next milestones

1. **Stable code signing — done 2 December 2026.** A self-signed `STARK LAB Local
   Signing` certificate (five years, from `scripts/create-signing-certificate.sh`)
   is in the user's login keychain, and `build-app.sh` signs with it. macOS now
   recognises the app by its bundle identifier plus that certificate, not by a
   per-build hash. Whether permissions survive a rebuild hasn't been observed yet.
   Permissions have to be granted once more after the first signed build.
2. **Streaming replies — built 2 December 2026** (sentence by sentence, plus model
   prewarming); the user confirmed it works and feels faster. Next lever: the 1.6 s end-of-speech pause.
3. **A global talk shortcut — done 2 December 2026** (⌃⌥Space, with a floating
   LISTENING/THINKING badge). The user confirmed it works.
4. **Three.js views — done 2 December 2026** (see "The 3D reactor").
5. **More Mac automation.** Extend `LocalCommand`, keeping these safety rules and adding
   confirmation where needed.
