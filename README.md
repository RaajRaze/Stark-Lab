# STARK LAB

A personal AI assistant for macOS with a cinematic heads-up interface.

**Built so far:** the visual shell, push-to-talk voice input, spoken replies,
answers from Apple's on-device model, clap-to-return, and commands that open
installed apps and carry out a set of tasks. STARK LAB
uses no API key. The app only allows speech to be recognised on your Mac.

**What goes online:** STARK itself sends two things. When you search Apple Music, or
ask for a song that isn't in your library, it sends the song name or search words,
any artist you named, and your country to Apple's free song search
(`itunes.apple.com`). When you ask about the weather, it sends the city you named, then
that city's coordinates, to [Open-Meteo](https://open-meteo.com/), which also sees your
internet address. If you sign in with ChatGPT and switch it on, your questions and recent
conversation go to OpenAI (see **Answering with ChatGPT**). Web searches, websites, maps and Shortcuts go online through
your browser or other apps.

## Download and install

1. Go to the **Releases** page of this repository and download **`STARK-LAB-….-mac.zip`**.
2. Double-click the zip to unpack it, then drag **STARK LAB** into your **Applications** folder.
3. Open it. **The first time, macOS will refuse** with a message that it can't check the app for
   malware. That's expected: the app isn't signed by Apple, because that costs $99 a year, and nothing
   is wrong with it. Click **Done**, then allow it once:
   - Open **System Settings > Privacy & Security** and scroll down to the **Security** section.
   - Next to *"STARK LAB" was blocked to protect your Mac*, click **Open Anyway**, enter your password,
     then click **Open**.
   - (Or, in Terminal: `xattr -dr com.apple.quarantine "/Applications/STARK LAB.app"`.)
4. macOS then asks for the **microphone** and **speech recognition**. Allow both, or voice won't work.

**What you need**

| | |
|---|---|
| Mac | Apple silicon (M1 or later). It does not run on Intel Macs. |
| macOS | 15 or later. **Answers to questions need macOS 26 and Apple Intelligence turned on**; without them STARK still opens apps and does every command, and says it can't answer questions. |

**Other things to know**

- It runs entirely on your Mac. No account, no tracking. The only thing STARK itself sends is a song
  search to Apple (see below).
- Each feature asks for its own permission the first time you use it (Music, Notes, Accessibility for
  locking or clicking in Netflix, and so on). You can say no to any of them.
- Closing the windows leaves STARK running in the menu bar. Quit it from the menu-bar icon.
- It was built and tested on one Mac. If something doesn't work on yours, please open an issue and say
  what you did and what happened.

Prefer to build it yourself? See **Build and run** below. A copy you build yourself doesn't trigger
the macOS warning.

## Talking to STARK

1. Press **⌘L**, the microphone button, or **TALK** in the control window.
2. The first time, allow **speech recognition** and the **microphone** when macOS asks.
3. Speak. STARK sends your words after you pause for about 1.6 seconds. Press ⌘L
   again to send sooner, or ⌘. to discard them.
4. STARK reads its reply aloud. Pressing Talk while it's speaking cuts it off.

**From any app:** press **⌃⌥Space** to start talking and again to send, the same as ⌘L.
STARK doesn't come to the front. Instead a small badge appears at the top of the screen:
**LISTENING** with a live level meter and your words (and a soft sound at the start and end),
**THINKING** while it works, and then **STARK** with the reply as it is spoken. A reply of up to
three lines is shown whole and stays for a few seconds. A longer one is cut to three lines and
says "Click to read the full reply": click the badge and STARK LAB comes forward, where the whole
reply is in the conversation. Timers and alarms that go off show here too. (The badge stays
hidden when STARK LAB itself is the active app, since the reactor shows the same thing.) It asks macOS for that one key combination only, which needs no
permission and doesn't let STARK see any other key you press.

Push-to-talk opens the microphone only during step 3. (Clap to return, below, is
separate.) There's no wake word. ⌘L works only while STARK LAB is the active app; **⌃⌥Space** works
from any app (see below). In the control window you can choose a voice, change its **speed** and **pitch**, try it with
**TEST**, press **CALM BRITISH** for a measured, slightly lower delivery, or
turn **Speak replies aloud** off. More natural voices can be downloaded in System
Settings, under Accessibility, in the spoken content settings. Restart STARK LAB
afterwards.

Without a signing certificate, macOS may ask for permission again after the app
changes. See [Keeping permissions across rebuilds](#keeping-permissions-across-rebuilds).

"Raj" is always written "Raaj", spoken or typed, because speech recognition uses the more common
spelling.

## Routines

A routine runs several commands when you say its name. In the control window's
**Routines** panel, press **New routine** (or **Edit**), enter a name and one
command per line, and press **Save**. For example, **Study mode** contains:

```
set volume to 30
open Notes
```

Say or type `study mode`, or `start`, `run`, `activate`, `turn on` or `begin`
followed by the name. **Run** in the panel does the same. The whole name must be
said, so "don't start study mode" does nothing.

- A step can be any command STARK understands. Saving checks each one, and that
  named apps are installed. It can't check things like playlist or shortcut names.
- A name can't clash with a built-in command (such as "pause") or another routine.
- Steps run in order, and the reply reports each. If one fails, the rest still run.
  **Stop** (⌘.) ends the routine before the next step; finished steps aren't undone.
- Limits: 20 routines, 10 steps each. A routine can't run another routine.
- A `run shortcut` step does whatever that shortcut does, without asking again.
- Study mode is only an example. It changes your volume and doesn't change it back.

## Clap to return

Turn on **Return when I clap twice** in the control window, then allow the
microphone if macOS asks. While you're using another app, clap twice, a little
apart (0.15 to 0.8 seconds), then pause. STARK LAB comes to the front after about
half a second. It doesn't start recording your speech.

- **The microphone stays on while this is enabled.** macOS shows its microphone
  indicator. Audio is checked for claps in memory and discarded: nothing is saved,
  transcribed or sent. It's off until you turn it on, and the setting is remembered.
- It pauses during push-to-talk, when the screen sleeps or locks, and while STARK's main window
  is the one you're using (there's nothing to bring back then). **CLAP TO RETURN** shows PAUSED.
  Click the control window to try claps or tune the sensitivity.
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

Anything that isn't a command is answered by Apple's model, built into macOS (with ChatGPT
switched on, [some questions go there instead](#who-answers)).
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
| Web | "search for black holes", "open Safari and search for owls", "search YouTube for lo-fi", "go to apple.com", "go to Netflix", "open Google Chrome and go to Netflix", "go to Netflix profile Alex", "open YouTube" |
| Notes | "make a note buy milk", "open Notes and write call the bank" |
| Reminders | "remind me to call mum at 6 pm", "remind me in 10 minutes to stretch", "remind me tomorrow at 9 to pay rent" |
| Maps | "directions to the airport", "find coffee shops on maps" |
| Netflix | "open Netflix and play The Middle", "play Dark on Netflix" (see below) |
| YouTube | "play the Dune trailer on YouTube", "open YouTube and play lo-fi beats" (see below) |
| Volume | "volume up", "volume down", "set volume to 40", "mute", "unmute" |
| Shortcuts | "run shortcut Study Mode" |

- **Playing on Netflix** is a fixed command, with no AI: it opens Netflix's search, presses the
  title whose name matches exactly, then **Play** or **Resume**, and says "Playing" only if
  Netflix's player appears. It needs Accessibility permission, a signed-in browser kept in front,
  and the full name of the title. If Netflix asks who's watching, choose a profile first.
- **Permission:** the first Music, Notes or Reminders task makes macOS ask whether
  STARK LAB may control that app. If you decline, turn it on later in System
  Settings → Privacy & Security → Automation.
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
  - With ad-hoc signing, macOS stops honouring this permission after the app
    changes, even if the switch looks on. Remove STARK LAB from the Accessibility
    list (−) and add it again, or set up a signing certificate (see below).
- **Song and artist names:** one of the artists you name must match, so "Drake and
  Central C" finds a track credited to "Drake & Central Cee", including artists
  named only in the title. STARK won't play a different artist's version. Titles
  can be partial; an exact title is preferred. Without an artist, check the reply
  to see whose version is playing. Misspelt titles aren't corrected.
- **Reminders:** alerts understand "in N minutes/hours/days" and "at <time>", with
  "today" or "tomorrow". With no am or pm, STARK picks the next such time (daytime
  for tomorrow) and tells you. Other wording, such as "on Friday", stays in the
  title with no alert, and STARK says so.
- **Playing on YouTube:** STARK opens YouTube's search for your words and presses a real
  search result, and names the one it chose. It takes YouTube's top result, unless one of the
  first five has more of your words in its title.
  Adverts, Shorts, playlists and channels are passed over. It says "Playing" only once it sees the player's Pause button. It needs
  **Accessibility** permission and the browser left in front. "Search YouTube for …" still only
  searches.
- **Websites:** besides domains such as `apple.com`, STARK knows these names: YouTube,
  Gmail, Google, Wikipedia, Instagram, GitHub, Netflix, Prime Video, Disney Plus and
  Spotify. "Open Netflix" or "go to Netflix" opens the site. An installed app of the
  same name is opened instead of the site by "open". A **search** is only done when you
  say "search", so "search for Netflix" searches Google.
- **Netflix profiles (experimental):** "go to Netflix profile Alex" (or "open Netflix as
  Alex") opens Netflix in your browser, waits for the "Who's watching?" screen, then
  presses the profile with exactly that name. Capitals and punctuation don't matter
  ("Hakim" finds "Hakim!"), but extra words do. It needs the same **Accessibility**
  permission as Music auto-play, and macOS offers to open its settings the first time.
  - **Profile and play:** "go to Netflix profile Alex and play Dark". If Netflix asks who's
    watching, STARK picks the profile first. If it goes straight to the home screen, it plays
    in the profile Netflix is already in, which STARK doesn't check. If the screen is there and
    the profile can't be chosen, it plays nothing.
  - It looks only inside the web page, requires the "Who's watching?" heading, and
    presses only if exactly one profile matches. It never types and never enters a
    profile PIN or password. If a PIN is needed, you enter it.
  - It says "selected" only once the profile screen has gone away. Otherwise it says
    what it saw, and **Last attempt** in the control window shows counts.
  - It works in Chrome, Safari and a few other browsers. Netflix can change its page
    and break it. A profile screen in another language isn't recognised.
  - Put it in a routine, such as Movie mode: `open Google Chrome and go to Netflix
    profile Alex`. The switch **Choose the profile I name** turns it off.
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

## The 3D reactor

The main window shows a 3D reactor, built with Three.js and bundled inside the app, so it works
offline and loads nothing from the internet. It has a glowing core, a ring of blades, gyroscope rings,
a tick ring, drifting particles and ripples, and it has the same four moods as the flat reactor:
calm blue when idle, bright cyan with ripples while listening, indigo with orbiting nodes while
thinking, and a pulse that follows your words while speaking.

- **Drag it** to turn it, and scroll to move closer or further. It slowly turns by itself.
- **Switch it off** with **3D reactor** in the Displays panel, or **Display > Use 3D Reactor**
  (⌃⌘3), to go back to the flat reactor. If this Mac can't start 3D graphics, STARK falls back to the
  flat one by itself and says so in the Displays panel.
- **It's light on the Mac:** the glow is built from simple shapes with no heavy effects, an idle reactor
  draws only 30 frames a second, it stops drawing when the window is hidden, and it lowers its
  sharpness if frames start to take too long.
- To change the scene, see `Reactor3D/` (it needs Node only for that; the built result is checked in).
  `cd Reactor3D && npm install && npm test` runs its tests, and `npm run build` rebuilds the bundle.

## System controls

| Say | What happens |
|---|---|
| "turn on dark mode", "light mode", "toggle dark mode" | Switches the appearance, then reads the setting back to confirm |
| "brightness up", "make it dimmer", "set the brightness to 50 percent", "what's the brightness" | Changes the built-in screen's brightness by 10 percent, or to the level you say, and reports the real level |
| "turn on do not disturb", "turn off do not disturb" | Runs your Shortcuts (see below) |
| "lock the screen" | Locks the Mac |
| "turn off the screen" | Puts the display to sleep (touch a key to wake it) |
| "take a screenshot" | Saves a picture of the screen to your Desktop |
| "what's my battery" | Says the percentage, whether it's charging, and the time left |

- **Brightness never goes below 5 percent**, so the screen can't be left too dark to see. It works on the
  built-in screen only, not an external monitor.
- **Do Not Disturb:** macOS has no public way to switch it directly, so make two Shortcuts in the
  Shortcuts app named exactly **Do Not Disturb On** and **Do Not Disturb Off**, each with one action,
  **Set Focus**. If they're missing, STARK tells you this.
- **Permissions macOS asks for:** dark mode asks to control **System Events** (Automation); locking
  needs **Accessibility**; screenshots need **Screen & System Audio Recording** and may ask to save to
  your Desktop. Each is requested the first time you use it.
- **Left out on purpose:** shutting down, restarting, logging out and putting the whole Mac to sleep.
  They would stop your timers and could lose unsaved work.

## Follow-up listening

After you ask something **by voice** and STARK answers, the microphone opens again for about
6 seconds, so you can reply without pressing Talk. Say something and the conversation carries on; stay
quiet and it closes by itself, with no "I didn't hear anything".

- It happens after a real answer from the on-device model, and after STARK asks something back (for
  example "How long should the timer run?") or tells you what to say.
- It never happens after a typed message, after a confirmation such as "Opened Safari.", or after a
  timer or alarm goes off.
- Press ⌘. or Stop to close it at once. The badge shows **LISTENING FOR A REPLY**, and the microphone
  indicator in the menu bar is on while it's open.
- Switch it off with **Keep listening after a reply** in the Voice panel.

## Opening at login, and the menu bar

- **Open at login:** switch on **Open STARK LAB when I log in** in the **STARTUP** panel of the control
  window, or choose **Open at Login** from the menu-bar icon. It is the same list as System Settings >
  General > Login Items, so you can also switch it off there. macOS may show a "Background items
  added" notice the first time; if the switch says macOS needs approval, press **OPEN LOGIN ITEMS**
  and switch STARK LAB on.
- **A quiet start:** when macOS starts STARK at login it opens no windows. The clap listener, the
  ⌃⌥Space shortcut, timers and alarms all work straight away. To see the interface, click its Dock
  icon, use the menu-bar icon, or clap twice.
- **The menu-bar icon** (a small reactor) has: Show STARK, Show Control Panel, Talk or Send, Stop,
  Open at Login (ticked when on), and Quit STARK LAB.
- **Closing the windows no longer quits STARK.** It keeps running so timers and the shortcut keep
  working. Quit it from the menu-bar icon or with ⌘Q.
- **Keep the app where it is.** The login item points at the copy you switched it on for. If you move
  `STARK LAB.app` (for example into Applications), switch the setting off and on again. The build
  script replaces `build/STARK LAB.app` in place, so rebuilding keeps it working.
- To try the quiet start without logging out: `open "build/STARK LAB.app" --args --background`.

## Timers and alarms

- **Timers:** "set a timer for 10 minutes", "set a 5 minute timer for pasta", "start a timer for an
  hour and a half", "timer for 90 seconds". From one second up to 24 hours.
- **Alarms:** "set an alarm for 7 am", "wake me up at 6:30", "set an alarm for 7 am tomorrow",
  "set an alarm in 30 minutes". With no am or pm, STARK picks the next time that clock reading
  comes round and says which one it chose, so you can correct it.
- **Checking and cancelling:** "how long is left on my timer", "what timers do I have", "cancel the
  pasta timer", "cancel all timers", "cancel my alarm". If several are running and you don't say
  which, STARK lists them and cancels nothing.
- **When one goes off:** a chime repeats, STARK says so aloud, and a notification appears. Say "stop"
  (or press ⌘.) to silence it. STARK never interrupts a conversation; it waits until it's finished.
- **Remembered:** timers and alarms are saved, so they survive closing STARK. If STARK is closed
  when one is due, a notification appears at that time; if the Mac is asleep, it goes off when you
  wake the Mac, and STARK says how late it is. A Mac that is switched off can't wake you.
- The **TIMERS AND ALARMS** panel in the control window lists what is running, with a CANCEL
  button for each. macOS asks once to allow notifications.

## Answering with ChatGPT (optional)

Off unless you set it up. In the control window, under **AI ANSWERS**, press **CONTINUE WITH
CHATGPT**, sign in in your browser and allow STARK LAB to use your plan. No API key is needed.

- **Answer with ChatGPT** is the master switch. Off, every question goes to Apple's model on
  this Mac. On, STARK picks one for each question (below). Your commands (apps, timers, weather
  and the rest) work the same either way.
- What is sent: the question, recent conversation, the date and time, and STARK's instructions.
  No audio, no screen and no files. Voice is still recognised on your Mac.
- Signing in shares your name, email and profile picture with STARK LAB. The sign-in is kept in
  your Keychain. **SIGN OUT** removes it; you can also disconnect STARK LAB in ChatGPT's settings.
- It uses your plan's allowance; **Manage usage** opens ChatGPT's usage settings. It needs the
  internet. OpenAI calls this a preview, so it can change.
- ChatGPT only answers, unless you also turn on **Let STARK control my Mac** (below).

### Who answers

With **Answer with ChatGPT** on, fixed word rules pick for each question. No AI makes the choice.
The first match wins:

1. You name one: "ask ChatGPT …" or "use Apple …".
2. Private things (your health, money, messages, passwords) stay with Apple.
3. News, scores and prices: STARK [looks them up on Google](#news-scores-and-prices).
4. Asking to operate the Mac or look at the screen goes to ChatGPT if control is on. If it's off,
   Apple's model says it can't.
5. A short follow-up ("why?", "tell me more") goes to whoever answered last.
6. A follow-up in a conversation too long for Apple's model goes to ChatGPT.
7. Writing, summarising, code, planning, comparing or several steps go to ChatGPT.
8. Everything else goes to Apple.

Each answer is tagged **APPLE** or **CHATGPT** in the conversation, and the **INTELLIGENCE** row
shows the same for the newest reply (**AUTO** when it wasn't from either). If one is unavailable the other
answers and says so, except for private questions, Mac tasks, and when you named one.

- STARK won't send ChatGPT a message that it recognises as holding a password, key or card number,
  even if you name ChatGPT. Other private things go only if you name it. Earlier exchanges it
  recognises as private are left out of what ChatGPT is shown. It recognises these by their words,
  so don't rely on it for secrets. With Mac control on, whatever is on screen can still be sent.
- These are word rules, so they will sometimes misjudge: a private question phrased unusually can
  reach ChatGPT, and a Mac request phrased unusually can go to Apple. Name the one you want.

### Letting it control your Mac (off by default)

Under **AI ANSWERS**, switch on **Let STARK control my Mac** and allow Accessibility. Then ask for
something done, such as "in TextEdit, write a short thank-you note" or "open Wikipedia and search
for black holes". STARK's fixed commands still come first; an "open X and do Y" that they can't
do is passed to ChatGPT. It opens apps, reads the
front window, clicks, types and presses a few keys, one step at a time. The floating badge shows
each step.

- It asks with **Allow** and **Cancel** before sending, deleting, paying, posting, replacing or
  saving, before most uses of Return, and before pressing anything without a clear name.
- It won't read or use terminals, code editors, Shortcuts, System Settings, password managers,
  other AI assistants or STARK itself, and never types passwords or payment details.
- **Typing:** it normally inserts text without pressing keys. Some web pages ignore that, so in a
  one-line box only, it then fills the box directly or types the keys, with line breaks removed.
  After two tries that don't show, it stops and tells you.
- **Apps it can't read** (some games and drawing apps): it can take a picture of that one window
  and click a spot in it, moving your mouse and putting it back. It rings the spot and asks first,
  unless macOS reports a clearly named, harmless button there. It can't type in such apps. Needs
  **Screen Recording** permission (quit and reopen STARK after allowing it).
- **Stop it:** ⌃⌥Space from any app, ⌘. in STARK, or Cancel on a question.
- **Privacy:** during a task the text in the front window, and sometimes a picture of it, goes to
  OpenAI, including anything private that is showing.
- **Be careful:** a web page or email can contain text meant to trick the AI. The limits reduce
  what that can do but can't rule it out, and it can simply get things wrong. Watch it.

## Weather

- Say "what's the weather in Toronto", "will it rain in Pune tomorrow", "how hot is it in
  Dubai" or "do I need an umbrella in London". You get the temperature now, the sky, today's
  high and low and the chance of rain, in Celsius. For tomorrow you get the forecast.
- Name a time for that hour's forecast: "weather in Kharghar tomorrow at 8 AM".
- With no city, or with a country or state, STARK asks which city. Just answer with its name,
  or "never mind". It never uses your Mac's location.
- The reply names the place it found in full ("London, Ontario, Canada"). If that's the wrong
  one, say the country or state too: "weather in London England".
- Only today and tomorrow. Other days get a reply saying so.
- **Keep asking:** straight after a weather answer, "what time is the low?", "will it rain?",
  "how humid is it?", "the wind?", "feels like?", "sunrise", "sunset", "UV index", "at 5 pm",
  "and tomorrow?" or "what about Pune?" stay with the weather. Each fetches a fresh forecast.
  Any other question ends this and is answered as usual. Humidity, wind and "feels like" are for
  right now only. Times are forecasts, in the city's own time. "And tomorrow?" keeps what you
  were asking about; "what about Pune?" gives Pune's full report. Say a new city's name clearly:
  if it's heard without a capital letter, "what about pune" isn't taken as a city, but "weather
  in Pune" always works.
- It needs the internet. Weather data is from [Open-Meteo.com](https://open-meteo.com/),
  licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Its free service is for
  non-commercial use only.

## Opening files from one folder

STARK can open files, but only from a single folder you choose. In the control window, under
**FILES**, press **CHOOSE FOLDER** and pick it (for example a folder called "Voice Files").

- Say "open file budget", "open the document called holiday photos", or "open file notes dot txt".
  Capitals, punctuation and the extension don't matter, and a small typo or misheard word is
  forgiven ("chemistry texbook" finds "Chemistry Textbook.pdf") when one file is clearly the
  closest; words of three letters or fewer must be exact. If an app of that name isn't installed,
  plain "open budget" also tries your files.
- If several files fit, STARK lists them and opens nothing, so say more of the name.
- It opens the file in its usual app, and only says "Opened" after macOS accepts it.
- **Never opened:** anything outside that folder (links that lead out are ignored), hidden files,
  programs, installers, disk images and scripts (such as .app, .pkg, .dmg, .sh, .command, .py),
  and files that can be run. Apps are limited to the standard folders in the same way.
- STARK reads only file names, on this Mac, and doesn't send them anywhere. If the folder is in
  Documents, Desktop or Downloads, macOS asks you to allow access the first time.
- Turn it off with the **Open files from one folder** switch, or **REMOVE** the folder.

## News, scores and prices

Ask "gold price today", "latest news about India", "what's the cricket score" or a "right now" question
such as "how many people are playing GTA VI right now". STARK searches
Google in a Safari tab without bringing Safari forward, Apple's on-device model answers from that
page, and STARK closes the tab. ChatGPT isn't used, whether it is switched on or not.

- Your question goes to Google like a search you type, so it may be saved to your account, and
  Google uses your location.
- The answer is a small model's reading of a results page. It can pick the wrong figure or an old
  one: check anything that matters.
- Straight after an answer, a short follow-up such as "India?" or "in dollars" searches again.
- Private questions (your money, health, messages) aren't searched.
- The first time, macOS may ask to let STARK control Safari.

## Research in Safari

Say "research" and a topic: "research animal welfare around the world". STARK opens a new Safari
window, searches with **Safari's own search engine** (whichever you've set) and opens up to four
results, never more than **five tabs**,
then ChatGPT sums them up with the sites named. The summary appears on screen without being read
out; say **"tell me what you found"** to hear it. The tabs stay open for you to read. Stop it
with ⌃⌥Space or ⌘.

- The summary needs **Answer with ChatGPT** and **Let STARK control my Mac**. With either off, the
  pages open and nothing is sent.
- What goes to OpenAI: your topic and the first part of each opened page's text. Pages you're
  signed in to may show your name. Only tabs in that research window are read.
- A topic STARK recognises as private is searched but not sent to ChatGPT; one with a password or
  card number isn't searched.
- The first time, macOS asks to let STARK control Safari. Picking the results also needs
  **Accessibility** permission.
- The search goes to your search engine like any search you type, so it may be saved to your
  account there.
- It sums up a few search results. They can be wrong, one-sided or out of date, so check the pages.
  Videos, social media, PDF files and ResearchGate (it showed a bot check) are skipped.

## Requirements

- An Apple silicon Mac with macOS 15 or later
- Swift 6: either Xcode, or just the Command Line Tools (`xcode-select --install`)
- To make a copy for sharing: `./scripts/build-app.sh --distribution` (writes `dist/STARK-LAB-<version>-mac.zip`).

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

## Keeping permissions across rebuilds

By default the app is *ad-hoc* signed, so macOS recognises it only by its exact
code. After a change it looks like a new app. A signing certificate of your own
keeps its identity the same. It's free and needs no Apple account.

**Create it once** (either way):

- **Automatic:** run `./scripts/create-signing-certificate.sh`. It adds the certificate
  and its private key to your login keychain, does nothing if it already exists, and
  pre-authorises no program to use the key.
- **By hand:** open Keychain Access (`open "/System/Library/CoreServices/Applications/Keychain
  Access.app"`), choose **Keychain Access → Certificate Assistant → Create a
  Certificate…**, set **Name** to exactly `STARK LAB Local Signing`, **Identity Type** to
  **Self-Signed Root** and **Certificate Type** to **Code Signing**, then create it.

Then run `./scripts/build-app.sh --run`. If macOS says `codesign` wants to use the key,
enter your Mac password in that macOS window and choose **Allow**. The build should print
`Signed with "STARK LAB Local Signing".`

The first signed build counts as a new app once more, so grant permissions again.
Later builds signed with the same certificate should keep them.

- **Allow or Always Allow:** *Allow* asks again at each build. *Always Allow*
  stops the questions, but then any program running under your account could use
  `codesign` to sign itself as STARK LAB and receive its permissions, which may
  include the microphone and Accessibility. *Allow* is safer. If a request to use
  this key appears when you aren't building, choose **Deny**.
- **Expiry:** one made in Keychain Access normally lasts a year; the script's lasts five. A replacement is
  a new identity, so permissions have to be granted again.
- **To remove it:** delete the certificate and its private key in Keychain Access.
  Builds go back to ad-hoc signing.
- This is for your own Mac only. It doesn't make the app suitable to share.

## Controls

| Shortcut | Action |
|---|---|
| ⌘L | Talk, or send what you've said |
| ⌃⌥Space | The same, from any app (switch off with **Talk from any app** in the control window) |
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
