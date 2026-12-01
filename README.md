# STARK LAB

A personal AI assistant for macOS with a cinematic heads-up interface.

**Built so far:** the visual shell, push-to-talk voice input, spoken replies,
answers from Apple's on-device model, clap-to-return, and commands that open
installed apps and carry out a set of tasks. STARK LAB
uses no API key. The app only allows speech to be recognised on your Mac.

**What goes online:** STARK itself sends one thing: when you search Apple Music, or
ask for a song that isn't in your library, it sends the song name or search words,
any artist you named, and your country to Apple's free song search
(`itunes.apple.com`). Web searches, websites, maps and Shortcuts go online through
your browser or other apps.

## Talking to STARK

1. Press **⌘L**, the microphone button, or **TALK** in the control window.
2. The first time, allow **speech recognition** and the **microphone** when macOS asks.
3. Speak. STARK sends your words after you pause for about 1.6 seconds. Press ⌘L
   again to send sooner, or ⌘. to discard them.
4. STARK reads its reply aloud. Pressing Talk while it's speaking cuts it off.

Push-to-talk opens the microphone only during step 3. (Clap to return, below, is
separate.) There's no wake word, and ⌘L works only while STARK LAB is the active app. In the control window you can choose a voice or
turn **Speak replies aloud** off. More natural voices can be downloaded in System
Settings, under Accessibility, in the spoken content settings. Restart STARK LAB
afterwards.

If you rebuild the app, macOS may ask for permission again, because each local
build is signed differently.

## Clap to return

Turn on **Return when I clap twice** in the control window, then allow the
microphone if macOS asks. While you're using another app, clap twice, a little
apart (0.15 to 0.8 seconds), then pause. STARK LAB comes to the front after about
half a second. It doesn't start recording your speech.

- **The microphone stays on while this is enabled.** macOS shows its microphone
  indicator. Audio is checked for claps in memory and discarded: nothing is saved,
  transcribed or sent. It's off until you turn it on, and the setting is remembered.
- It pauses during push-to-talk, and when the screen sleeps or locks.
- STARK LAB must be running. It can be behind other apps, hidden or minimised.
- **Telling claps from other sounds:** a pair is ignored if a key or mouse button
  was used at that moment (so typing and clicking don't count), or if Apple's
  on-device sound recogniser doesn't hear clapping, or rates knocking, tapping,
  typing or a thud at least as likely. This means claps made while you're typing
  or clicking are ignored too.
- **Tuning:** "Single claps heard" counts sharp sounds. "Last double sound" says
  why a pair was accepted or ignored. If your claps aren't counted at all, or are
  ignored as "not enough like clapping", raise the sensitivity. To see recent
  results with the recogniser's scores (no audio is recorded):

  ```bash
  /usr/bin/log show --last 15m --predicate 'subsystem == "com.starklab.assistant" && category == "clap"'
  ```
- Three or more sharp sounds in a row are ignored.
- Leaving the microphone on uses some extra power, and while it listens your Mac
  may not sleep when idle until the screen sleeps. With some Bluetooth headsets,
  using their microphone also lowers playback quality.

## Questions and answers

Anything that isn't an `open` command is answered by Apple's model, built into macOS.
It needs macOS 26 or later with **Apple Intelligence** turned on. The Modules panel
shows whether it's available.

It is a small model: it can be wrong, it can't see the web or live information, and
it remembers only the recent part of the conversation. **Clear** makes it forget.
The model itself can't perform actions, and its replies can never run a command. It is instructed
not to claim otherwise, but a model's wording isn't guaranteed.

## Tasks

Say or type these. STARK carries them out with fixed rules; it can't do arbitrary
tasks inside any app.

| Skill | Examples |
|---|---|
| Music | "open Apple Music and play a song", "play Believer by Imagine Dragons", "play my Gym playlist", "open Apple Music and search for Which One", "pause", "resume", "next song", "previous song" |
| Web | "search for black holes", "open Safari and search for owls", "search YouTube for lo-fi", "go to apple.com", "open YouTube" |
| Notes | "make a note buy milk", "open Notes and write call the bank" |
| Reminders | "remind me to call mum at 6 pm", "remind me in 10 minutes to stretch", "remind me tomorrow at 9 to pay rent" |
| Maps | "directions to the airport", "find coffee shops on maps" |
| Volume | "volume up", "volume down", "set volume to 40", "mute", "unmute" |
| Shortcuts | "run shortcut Study Mode" |

- **Permission:** the first Music, Notes or Reminders task makes macOS ask whether
  STARK LAB may control that app. If you decline, turn it on later in System
  Settings → Privacy & Security → Automation. Rebuilding may make macOS ask again.
- **Music:** only songs in your library start playing by themselves, in the Music
  app. For a search, or a song that isn't in your library, STARK asks the Music app
  to open the song's page, and **you press Play**. Nothing opens in a browser. A
  search opens Apple's top matching song, not a list. Full playback may need an
  Apple Music subscription. "Play a song" shuffles your library, so an empty
  library can't play.
- **Auto-play (experimental, off by default):** turn on **Press play in Music for
  me** in the control window, then allow STARK LAB in System Settings → Privacy &
  Security → Accessibility. For a "play" request outside your library, STARK looks
  for the song's title on Music's screen and double-clicks it, moving the pointer
  briefly; leave the mouse alone for a few seconds. If it isn't sure which item is
  the song, it clicks nothing. It says "Playing" only if Music reports that song;
  "search" requests never auto-play. **Last attempt** in the control window shows
  what it found.
  - Accessibility permission would let an app control other apps. STARK's code uses
    it only to read Music's front window and click inside Music.
  - After each rebuild, macOS stops honouring the old permission even if the switch
    looks on. Remove STARK LAB from the Accessibility list (−) and add it again.
- **Song and artist names:** one of the artists you name must match, so "Drake and
  Central C" finds a track credited to "Drake & Central Cee", including artists
  named only in the title. STARK won't play a different artist's version. Titles
  can be partial; an exact title is preferred. Without an artist, check the reply
  to see whose version is playing. Misspelt titles aren't corrected.
- **Reminders:** alerts understand "in N minutes/hours/days" and "at <time>", with
  "today" or "tomorrow". With no am or pm, STARK picks the next such time (daytime
  for tomorrow) and tells you. Other wording, such as "on Friday", stays in the
  title with no alert, and STARK says so.
- **Searches** use Google in your browser. Your search words go to the website, as
  with any search. Maps works the same way through Apple Maps.
- **Shortcuts:** make one in Apple's Shortcuts app, then run it by its exact name.
  This is how to add your own tasks, including for other apps that support
  Shortcuts. A shortcut does whatever you built it to do, without STARK asking again.
- **Not supported:** sending messages or email, deleting things and quitting apps.
  If you ask for a task STARK doesn't know ("open Chrome and delete my files"), it
  does nothing, including not opening the app.

## Opening apps

Say these, or type them in either window:

```
open Google Chrome
```

`open`, `open up` and `launch` work, with optional polite words such as "please" or
"Stark, can you…". The command must start the sentence, so "don't open Chrome"
does nothing.

STARK can open **any app** in `/Applications`, your own `~/Applications`,
`/System/Applications` and macOS's built-in utilities, plus Finder. Folders are
searched on every command, so newly installed apps work without a restart.

- **Names:** use the full name, or its last word or words, such as "Chrome" for
  Google Chrome. Spacing doesn't matter. "Settings" means System Settings.
- **Several matches:** STARK lists them and opens nothing, for example for
  "open utility".
- **No guessing:** a misspelt or misheard name opens nothing.
- **Not opened:** apps elsewhere, such as in Downloads or on the Desktop, and
  files, folders or websites. Apps nested more than one subfolder deep aren't found.

## Requirements

- macOS 15 or later
- Swift 6: either Xcode, or just the Command Line Tools (`xcode-select --install`)

## Build and run

If you rename or move the project folder, delete `.build` before building again.
Cached build files remember the old path.

```bash
./scripts/build-app.sh --run
```

This creates `build/STARK LAB.app`. Use `--debug` for an unoptimised build.

```bash
./scripts/test.sh
```

Prefer these scripts to `swift run` and `swift test`. The build script creates a
proper app bundle, which microphone and speech permissions require. With
only the Command Line Tools, the tests need extra search paths that the test
script adds.

Xcode users can open `Package.swift` directly to edit and debug.

## Controls

| Shortcut | Action |
|---|---|
| ⌘L | Talk, or send what you've said |
| ⌘1 – ⌘4 | Preview idle, listening, thinking, speaking |
| ⌘. | Stop speech, discard a recording, return to idle |
| ⌘K | Clear the conversation |
| ⌃⌘F | Toggle stage full screen |
| ⌃⌘M | Move the stage to the next display |
| ⌃⌘A | Re-arrange both windows |
| ⌃⌘S | Bring the stage forward |
| ⌘0 | Show the control panel |

## Displays

The external monitor behaviour below has not yet been tested on real hardware.

- **With an external monitor:** the stage moves to the largest external screen and
  enters full screen. The control window sits on the MacBook screen. Plugging or
  unplugging a monitor re-arranges them.
- **MacBook only:** the stage fills the screen as a normal window, with the control
  window at the lower left.
- Automatic full screen on a second monitor needs **System Settings → Desktop &
  Dock → Displays have separate Spaces** (on by default). When it is off, the
  stage stays windowed.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the design and what comes next.
