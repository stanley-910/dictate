# hum

Minimal offline dictation for macOS: press a hotkey, talk, press again, and the
transcript is pasted at the cursor. Runs Cohere Transcribe 2 (GGUF) on Metal via
[transcribe.cpp](https://github.com/handy-computer/transcribe.cpp). No cloud, no
account. Settings (menu bar › Settings…) edits the same file every setting
lives in, `~/.config/hum/config.json` (or `$XDG_CONFIG_HOME/hum/config.json`).

> **Work in progress.** This is an early-stage personal tool. It is macOS-only,
> there are no prebuilt releases, and config keys and defaults may change
> without a migration path. Expect rough edges.

## Quick start

### Install

```sh
curl -fsSL https://raw.githubusercontent.com/stanley-910/hum/main/install.sh | sh
```

That is the only command. The installer checks the Mac, installs Apple's
Command Line Tools if they are missing (a macOS window asks), downloads the
source to `~/.local/share/hum/src`, then asks a few questions:

- **Language.** Any of the 14 Cohere Transcribe knows; another language
  gets Whisper recommended instead.
- **Speech model.** Cohere Transcribe 2 Q8 (2.4 GB) is what hum is
  built and tuned for, and the default; Q4 (1.4 GB) is recommended on 8 GB
  Macs. "Other models" offers Parakeet TDT 0.6B v3 (fastest, European
  languages), Whisper large-v3-turbo (99 languages) and the first Cohere
  Transcribe; or point it at any
  transcribe.cpp GGUF you already have. Downloads are pinned and
  SHA-256 checked, and resume if interrupted.
- **Hotkey.** Control+Space, Option+Space, Right Command, Fn or your own.
- **Start at login**, and a local **signing certificate** so macOS keeps the
  Microphone and Accessibility permissions across updates (no Apple account;
  macOS may ask for your login password).

Then it builds and installs `~/Applications/Hum.app`, puts the `hum`
command on your PATH, and opens Hum, which shows a setup window:

- **Permissions.** Microphone and Accessibility are needed; Screen Recording
  is optional, for looks: the recording bird and its waveform turn black or
  white to stand out from what is behind them, with a soft cloud behind
  them where it is busy. Hum looks only at a small
  patch around the bird, about once a second, and never saves or sends a
  picture. Each Open Settings button opens the right list in System Settings
  and copies Hum's path; drag the bird from the window into the list, or
  click + and paste the path. Rows turn to Allowed as you switch them on.
- **Your data.** Check for updates (once a day, the only network call Hum
  makes) and Keep your last take, both on.

Then pressing your shortcut turns the window into a short hands-on tutorial:
press to talk, hold to talk, send, and rewind. The installer finishes as soon
as Hum is open; the setup window opens at each launch until you finish it.

A new install keeps only its last take (the audio, what the model heard and
what Hum wrote, replaced by the next take) and no transcript history; more of
either in Settings › Recordings. It starts with fillers removed, and a few examples to learn
from: "Kubernetes" in the dictionary, and two replacements, a plain one
(Excalibur → Excalidraw) and a regular expression (`\bwink(?:y|ie)? face\b`
→ `;)`). An existing config is never changed.

Run it again, or `hum setup`, to change the model or hotkey or to
update; settings you did not change are kept. `hum doctor` checks the
model, permissions, daemon and microphone and says how to fix what is off.

### Requirements

- macOS 14 (Sonoma) or later on Apple Silicon. Intel Macs may build, but
  transcription runs on the CPU and is slow.
- 1-3 GB of disk for the model, and about 1 GB for the developer tools if
  they are not installed.
- Network access during install only; after that it runs offline, except
  for one update check a day (see Updates).

### Install by hand

From a checkout, `./install.sh` runs the same guided setup on it. The steps
it runs are also scripts of their own:

```sh
scripts/fetch-deps.sh          # transcribe.cpp v0.6.0 xcframework into Vendor/, SHA-256 checked
scripts/fetch-model.sh         # Cohere Transcribe 2 Q8 into ~/.local/share/hum/models (or: q4, cohere-q8, parakeet-v3, whisper-turbo)
scripts/make-cert.sh           # one-time self-signed "hum-dev" identity
scripts/install.sh             # build dist/Hum.app, copy to ~/Applications
open ~/Applications/Hum.app
```

- The models are listed, with pinned revisions and checksums, in
  `scripts/models.sh`. `HUM_MODEL_DIR` changes the download directory;
  `hum config set model PATH` points hum at a model.
- `scripts/build-app.sh` builds and signs `dist/Hum.app` without
  installing; `scripts/install.sh --no-build` installs what is already there.
  `HUM_SIGN_IDENTITY` picks a different signing identity.
- The installer runs without questions when there is no terminal or with
  `HUM_YES=1`, taking the recommended answers; `HUM_MODEL` (a model
  id or a path), `HUM_LANGUAGE`, `HUM_HOTKEY`, `HUM_LOGIN` and
  `HUM_CERT` (1 or 0) override them. `HUM_SRC` changes where the
  source goes.

### First launch

Hum needs Accessibility (hotkey tap and Cmd-V) and Microphone; a new install's
setup window asks for both.
Both grants are keyed to the `hum-dev` signature (`dictate-dev` on installs from before the rename), so rebuilds keep them.
Until Accessibility is granted the menu bar dot is dimmed; the app retries
every 2 s, so no restart is needed. No config file is required: opened with
none, Hum writes the new-install settings above (`hum config starter` does
the same) and opens the setup window.

### Updates

hum installs the newest release (a `vX.Y.Z` tag), and checks GitHub for
a newer one when it starts and once a day. When there is one, a dot appears
beside the menu bar icon, the menu offers **Update to X.Y.Z…**, and a popover
under the icon shows what is new with **Update Now**, which opens your
terminal running `hum update`. It never updates without you.

Hum was called dictate before 0.2.0. Updating from dictate moves its
settings, models and recordings to the `hum` folders. macOS then asks again
for Microphone and Accessibility, because it treats Hum as a new app. The
`dictate` command keeps working and runs `hum`.

```sh
hum update           # get the newest release, rebuild, reinstall, restart
hum update --check   # only say whether there is one
```

Settings, models and recordings are kept. The check sends nothing about you
(an anonymous request for the latest release); `"checkForUpdates": false` in
the config turns it off. A checkout on a branch (working on hum itself)
follows its upstream instead of releases.

Releases are cut from main with `scripts/release.sh X.Y.Z` (needs `gh`): it
runs the tests, tags, and publishes notes made from the `feat:`/`fix:` lines
since the last release.

### Uninstall

```sh
hum uninstall
```

It removes the app, its login item, the `hum` command and its
permissions, and asks before deleting the models, your settings, your
recordings and history, the signing certificate and the downloaded source.

## Use

- Hotkey (default Control+Space) starts recording; the menu bar heart turns
  coral and pulses with your voice (still under Reduce Motion).
- Same hotkey stops, transcribes, and pastes. The next recording can start
  while the last is still decoding; transcripts land in the order their
  recordings stopped, pasted wherever the cursor is then, even mid-recording.
- Or hold the hotkey to talk: held past `holdToTalkAfterSeconds` (default
  0.4), letting go stops. A quicker tap toggles as above, and so does a
  slower press with nothing said in it (up to 2 s); 0 turns holding off.
  A lone-modifier toggle key (below) only taps.
- While another app has secure input on (a password field, Terminal's
  Secure Keyboard Entry), macOS hides every key from the hotkey tap. The
  idle dot dims, its tooltip says so, and the log names the app holding it.
- Escape while recording cancels and never reaches the frontmost app. Past
  `cancelConfirmAfterSeconds` (default 10) the first Escape only arms (dot
  turns yellow); a second within 2 s cancels. Set 0 for single-press.
- Two quick taps of the same Control key on its own also cancel a toggle
  recording, at once and however long it is (the audio is kept, as with
  Escape). It works only once the key that started it is let go (a slow
  silent press that went on recording counts), never while holding to talk
  or with `holdHotkey`, and a late double tap never reaches the next
  recording. Each tap must be under 0.22 s with the second press within
  0.32 s of the first release, and nothing else in between: no other key
  (Control+Space included), click or modifier, and not one tap from each
  side. Holding Control, Control shortcuts and taps across two recordings
  never count. `doubleTapControlCancels: false` turns it off; it is off on
  its own when a hotkey is a lone Control key.
- `pasteLastHotkey` (e.g. `"control+option+v"`; default none) pastes the
  last transcript again at the cursor. It only pastes, never sends,
  whatever modifiers are held. It needs a key, not a lone modifier.
- Long recordings are transcribed in pieces of at most `chunkSeconds`
  (default 30), cut at the quietest moment near the end of each piece, so
  pieces decode while you are still talking. (Cohere Transcribe 1 also
  drifts and repeats itself on a single pass much past half a minute.)
  The limit counts the audio after long pauses are shortened (see
  `maxPauseSeconds`), so a piece with long pauses in it covers more of the
  recording and there are fewer cuts: the model tends to end a sentence at
  each one.
- Once a piece is `eagerCutSeconds` long (default 8; 0 turns it off), it
  also ends at your next pause of 0.3 s or more, so it decodes while you
  keep talking. What is left to decode when you stop is then usually under
  about 10 s, so the wait after stop stays short however long you talk.
  Pieces end only in real quiet, never mid-word; with no such pause the
  `chunkSeconds` cut still comes.
- Each cut is checked by decoding about 8 s of audio across it (cut at
  quiet points on both sides). If that decode runs on without ending a
  sentence there, the full stop the first piece ended with is taken out (or
  becomes the comma the check heard), a word or two it heard at the cut
  that neither piece kept (often a trailing "and") goes back in, and the
  next piece's first word is lowercased, unless it is "I" or a name the
  check also capitalizes. If the
  check cannot be lined up with both pieces' words, the cut is left as it
  is. Cuts are checked while you talk, so this rarely adds to the wait after
  stop; the log line shows how many were checked, how long that took, and
  how many were joined.
  Pieces are decoded while you are still talking, so stopping leaves only the
  last one: the wait after stop stays about a second however long you talk.
  Set 0 to disable. A piece the model loops on (one phrase over and over
  until its token cap) is decoded again in halves; a piece that still fails
  shows as `[…]` and the rest of the recording is kept.
- A piece with no speech in it (silence, room noise, key clicks) is not
  decoded; on those the model makes up "Thank you." and the like. When a
  whole recording has none, nothing is pasted: the `nothing` sound plays,
  the pill says No speech (grey) or Too quiet (tangerine) for a moment, and the log gets a line with the
  recording's loudness and input, to tell a dead mic from quiet speech.
- `maximumSeconds` (default 600) stops and transcribes a recording left
  running. `maximumWarnSeconds` (default 30) before that, the `warn` sound
  plays and the indicator turns purple; 0 turns the warning off.
- The last `keepRecordings` (default 5; a new install starts at 0, so none are
  kept until you choose a number) recordings are kept in
  `~/.local/state/hum/recordings/` as `<time>.wav` with a `.txt` beside
  it, owner-readable only; cancelled ones and one cut short by quitting
  included. `last.wav` and `last.txt` link to the newest. While recording,
  the new audio is appended to `<time>.wav.part` every 2 s (a rewind cuts it
  back to match) and the text so far is saved after each piece decodes, so a
  crash or forced quit loses at most the last 2 s of audio. The next launch
  turns that file into a playable `.wav`, links `last.wav` to it and logs
  it. The finished recording is written whole and swapped in atomically.
  Menu bar > Copy Last Transcript copies the text again; Settings ›
  Recordings and menu bar > Recordings… copy an older one's text or decode
  it again. 0 keeps none.
- The menu's top line says whether the model is loaded (Ready), unloaded
  (Inactive, the next recording loads it), Recording or Transcribing.
- Menu bar > Settings… (Cmd-, while the menu is open) opens a window for
  everything in the config file: General, Appearance (theme, app icon, menu
  bar icon, the bird, the pill's waveform, corners, transparency, colours,
  and font and size for its words and key hints, any font in Font Book or a
  font file chosen from disk, with a preview that plays on hover), Shortcuts, Transcription (with Download Models…, the
  installer's own list, checksums checked), Dictionary, Recordings and
  Updates. Each control writes only its own key, so hand edits and keys it
  does not show are kept.
- Menu bar > Recordings… (Cmd-R while the menu is open) opens a window
  with the kept recordings, kept current while it is open. For the one picked it shows Original (the
  model's own words, from the history; "History off" or "Not in history"
  when there is none) and Formatted (after the rules), which you can edit
  and Save to its `.txt`; picking another recording or closing the window
  with edits not saved asks first. It plays the audio, and Copy, Paste (back into
  the app you came from; it never sends), Retry (decode again; the text is
  also copied) and Teach act on it.
- Teach (Cmd-T, or right-click picked words): put the caret in a word that
  came out wrong in Formatted or Original, or pick several, and type how
  it should be spelled. Picks grow to whole words, and Heard can be edited.
  Nothing is learned on its own: Teach shows the one edit it would make, a
  `dictionary` term when fuzzy matching would catch the words, otherwise a
  `replacements` entry, and how many of your last 200 dictations in the
  history it would change, with a few of the changed words. Teach writes
  only that key of the config file (other keys and a symlink are kept; a
  file that does not parse is refused) and fixes the words in this
  recording's text, saving it unless it had other unsaved edits; the
  fixed words light up in Hum's mint for a moment. With
  `history` off the preview covers only that recording. The words checked
  never go to the log.
- `history` (default true; a new install starts with it off) appends a line to
  `~/.local/state/hum/history.jsonl` (owner-readable only) for each
  dictation delivered: `raw` (the model's text), `text` (after the text
  rules), `final` (what was pasted, when fitting it to the cursor changed
  it), `rules` (the config keys of the rules that changed it), plus `time`,
  `source` (`hotkey`, `listen`, `retranscribe`), `delivery`, `app`,
  `appName`, `seconds`, `input`, `model` and `recording` (the saved audio,
  while it is kept). Clipboard text a spoken "paste" fills in is not
  written. To find what the model or a rule got wrong:
  `jq 'select(.rules | index("oxfordComma"))' ~/.local/state/hum/history.jsonl`.
  Hotkey lines also have `latencyMs`, the time from the stop key to the
  paste key actually being sent (or the copy); `delivery` is what happened
  in the end (`paste` when a pending send was let go). `hum stats`
  prints its median, 90th percentile and mean for the last day, 7 days and
  30 days and by recording length. The log gets one line per dictation with
  the same timings and no text: `stop key to paste, ms: handled +2, mic
  closed +9, decoded +412, on main +413, paste +415, return +520, modifier
  up +180; model warm, mic ready 95 ms after the start key`.
- `checkForUpdates` (default true): look for a new release on launch and once
  a day; false turns it off. The only other network calls are model
  downloads you start yourself (Settings › Transcription › Download Models).
- `latencyBudgetMs` (default 1000) is the slowest acceptable median latency
  over the last 20 dictations. Past it the log says so (and again when it is
  back under), and `hum stats` exits 1. 0 turns the check off.
- `logTimingDetails` (default false) adds numbers for tuning to the log,
  nothing about what was said: "quiet N ms before the stop key" on each stop
  timing line (how long you had been silent when you pressed stop), and an
  "at stop" line with how many seconds were left to decode, how many early
  cuts (`eagerCutSeconds`) were made while you talked, and the longest pause
  in what was left. The older `logQuietBeforeStop` turns it on too.
- Pauses longer than `maxPauseSeconds` (default 0.6) are shortened to it before
  decoding, since the model spends as long on silence as on speech. The two
  ends of a shortened pause are blended over 15 ms so the join does not
  click. The log line shows how much audio was left. Set 0 to keep every
  pause.
- `mode: "hold"` records only while the key is held. `holdHotkey` adds a
  second key that is always push-to-talk, e.g. `"right_command"` or `"fn"`,
  alongside the toggle key.
- A single modifier as the hotkey (`"fn"`, `"right_command"`) counts only
  when pressed on its own, so Right-Command+C still copies. As a toggle key
  it acts on release, after a quick tap (under 0.5 s) with no other key or
  click in between. As a hold key it starts recording on press, so nothing is
  lost waiting; if another key or a click follows within 1 s, it was a
  shortcut and that recording is dropped without a sound or a saved copy.
  After 1 s of holding, a stray key is ignored and the recording goes on.
- `modifiers` maps a modifier held while the transcript is delivered to an
  action: `paste`, `copy` (clipboard only) or `send` (paste, then Return).
  Default `{"shift": "copy", "control": "send"}`; `option` and `command` are
  also accepted. Hold the modifier while pressing the stop key, or any time
  before the text lands; the hotkey still matches with a delivery modifier held.
  A modifier that is part of the hotkey (`control` with `control+space`) is
  down at every stop, so it counts only if you keep holding it after the stop
  (toggle press or push-to-talk release) for at least
  `ownModifierGraceSeconds` (default 0.4) and until the text lands. Let go
  sooner and the text lands as soon as it is ready.
  When that modifier is all that decides between a paste and a send (say
  `"control": "send"`), the text is pasted the moment it is decoded and only
  the Return waits: it goes at the end of the grace if the modifier is
  still down, and never sooner than 0.12 s after the paste. Letting go
  before then, typing or clicking, starting another recording or another app
  coming to the front means no Return. The pill's waveform is swept with
  mint while a Return is pending. This applies only to plain text going to the app it was recorded
  for, with nothing else pasting; otherwise (a spoken "paste" filling in
  copies, Shift held for a copy) the delivery waits out the grace as before,
  and later text waits behind a pending Return.
  If a different app is frontmost when the text is ready than when the
  recording stopped, it is copied instead of pasted (or sent) and the `copied`
  sound plays; focus is not moved back. Paste it where you meant with Cmd-V.
  `restoreClipboard: false` leaves the transcript on the clipboard after
  pasting; with it on, `restoreClipboardAfterSeconds` (1.5) is how long the
  transcript stays there first, so a clipboard history manager can catch it.
  Anything copied during that wait is left in place.
  `casing` is `model` (as transcribed), `lower` (everything lowercase;
  dictionary terms keep their casing) or `sentence` (first letter uppercased).
  `endPeriod: false` drops the period that ends the transcript; periods inside
  it, `?`, `!` and `...` stay. Menu bar > Style sets both, and
  `oxfordComma`, in the config file, as Settings › Transcription does.
- `cursorContext` (default true) reads the text just before the cursor
  through Accessibility before pasting. Right after a word, a digit or
  punctuation (`,` `.` `?` `!` `;` `:` or a closing quote or bracket) the
  transcript gets a leading space, unless it starts with punctuation itself.
  In the middle of a sentence (the last mark before the cursor is not `.`,
  `?`, `!`, a new line or the start of the field) its first word is
  lowercased, except "I", acronyms and mixed case ("API", "JavaScript"),
  dictionary terms, and code. Apps that do not expose the text (many
  terminals, Electron apps) get the transcript as it is, unless the last
  thing to happen there was a paste of ours with no key or click since:
  then that transcript is what is before the cursor. A first word is
  only lowercased when the spelling checker knows the lowercase form, so
  "Paris" and "Monday" keep their capital; names that are also words ("Bob",
  "Sam") do not, unless they are in `dictionary`.
- `muteSpeakersWhileRecording: true` mutes the speakers for the recording so
  music or a call does not reach the mic, and restores them after.
- `indicatorPosition` anchors the waveform pill: `bottom` (default), `top`,
  `top-left`, `top-right`, `bottom-left` or `bottom-right`, `indicatorMargin`
  points from the edge. Drag the pill to put it anywhere; the dragged spot
  sticks until `indicatorPosition` changes.
  Drag either side of the pill to widen or narrow it (150 to 420 points)
  for more or less waveform; its height, corners and text stay as set. The
  width is kept too, and a double-click on a side puts it back.
- Settings › General › While recording › Show picks the bird (default), the
  pill or nothing; in the config that is `indicator` (false: nothing) and
  `pillBird` (false: the pill). With the bird, the pill's position, corners,
  glass and colours are greyed out; the waveform style, font and key hints
  apply to both.
- `pillBird` (default true) shows the hummingbird instead of the pill while
  you record. It opens where the pill would sit on the screen you are
  typing on (the pointer's, if no window has focus) and stays there, flapping slowly and faster as you talk, bobbing
  and tilting a little, facing the side of the screen with more room. It is
  white in dark mode and black in light mode. A short waveform shows
  just above it while you talk, no pill around it. Its heart bursts out
  from one dot once it is in, with a first strong beat, then beats coral
  while you talk. Bring the pointer
  near and it leans toward it a few points. Point at it and the take's time
  fades in behind the bird by its tail; the waveform and the time hold still
  while the bird bobs, and nothing sits between the bird and its waveform.
  Scrolling on the bird is scrolling the waveform: a rewind, as above, with
  no glass: the whole take and your words, in the bird's colour. Each state
  shows on the bird itself: a cancel armed turns its heart and waveform amber
  with an outlined ⎋ by its tail, the limit near turns them violet with the
  countdown, no input flattens the waveform to a dotted line with "No input",
  and nothing heard greys it with "No speech" or "Too quiet". Tap the bird
  to stop; drag it to move it, and it opens at that spot on whichever screen
  it opens on, until `indicatorPosition` changes. At the stop the coral
  flushes once out from the heart through the body, the head first and the
  wingtips last, and a wave passes along the waveform while it transcribes.
  When the text lands the waveform fills mint and the bird fades out with it
  (after a send it nods forward as it goes; "Copied" if the text went to the
  clipboard); a cancel sinks the waveform flat as the bird drops away. It is
  in Settings › Appearance › Bird, with `birdClock`: `always` (default) shows
  the time behind the bird by its tail all take, `hover` only while you point at it, and
  `birdSide`: `above` (default) flies the bird over its waveform, `below` puts the
  waveform over the bird; near the top or bottom of the screen it flips to fit. With
  Reduce Motion it stays still and the flush does not show.
- `birdMatchesBackground` (default true; Settings › Appearance › Bird › Match
  the background, or the menu bar menu's Accessibility › Match the
  Background) makes the bird and its waveform black or white for what is
  actually under them, so they show on a white page in dark mode; the state
  colours deepen over light to stay readable. Where what is under them still
  fights the ink (text, a light/dark edge), a soft, grainy cloud in the ground's
  own colour gathers behind the bird, its waveform and its time, and goes as
  the text lands. It needs Screen Recording:
  turning it on makes a real screen-capture request, so macOS lists Hum under
  Screen Recording and asks; if it is still off, that list opens to switch it on. Hum then looks at the patch round the bird,
  its waveform and its time as it appears, when you drop it, and about once a second: a still
  about a hundred cells across, of everything but Hum's own windows, never a recording.
  Without the permission it keeps to light and dark mode. A new install
  asks once, after Accessibility, and the installer says why first; an
  existing setup is never asked unprompted.
- `pillKeyHints` (default true) shows a small capsule by the pill while
  recording with the stop key and Escape (⌃␣ transcribe, ⎋ cancel by
  default), by the pill or the bird, its corners matching the pill's;
  it sits under the pill, or over it when the pill is too low.
- `pillWave` picks the pill's waveform: `mosaic` (default), `halftone`, `bars`,
  `silk`, `weave`, `steps` or `waterfall`; the menu bar menu's Appearance
  picks it too, each with a small picture of it. While recording the
  waveform runs from the start, scrolling by faintly in silence. `pillFont` (default
  Charter; `system` for the system font) is a family as Font Book names it, or the path of a font file (`/…` or `~/…`),
  loaded for Hum alone. `menuBarIcon` is `waveform` (default; five
  bars with the state's light), `bird`, `dot` (the classic ring, a coral dot while
  recording, amber with a cancel armed, violet near the limit, half full
  while transcribing, mint as the text lands) or `hidden` (open Hum again to
  reach Settings). `pillCorners` is `capsule` (default), `rounded` or
  `square`. `pillTransparent: false` makes the pill solid; while it is on,
  `pillTransparency` (5 to 80, default 30) is how much of the desktop shows
  through. `pillColors` sets any of `background`, `waveform`, `recording`,
  `transcribing`, `copied`, `cancelArmed` and `sendArmed` to an sRGB hex such
  as `"#FF5A4E"`; unset ones keep the stock colours.
- Settings › General has Show in Finder and Open for the config file.
- `sounds: false` silences everything. Settings › Sound › Play sounds and
  menu bar › Mute Sounds both switch it; `soundPack` names a sound per event
  (`start`, `stop`, `cancel`, `arm`, `warn`, `copied`, `nothing`), each a name from /System/Library/Sounds
  or a file path; `null` skips that one.
- A floating pill above the Dock shows a live waveform while recording
  (`indicator: false` hides it). Its dot and a word or symbol say what is
  going on: the time recorded so far (0:14), a ⎋ badge after a first Escape on a long recording (VoiceOver
  says "Press Escape again to cancel"), a
  countdown in the last `maximumWarnSeconds`, "No input" (or the mic it
  switched to) when the input goes silent, "Copied" when
  focus moved and the text went to the clipboard, "Too quiet" when there
  was sound but no words came through (check the microphone, as for No
  input), and "No speech" when nothing rose above the room. From the
  stop the frozen waveform dims with a highlight passing through it while it
  transcribes, with its time counting up in hundredths (0.42s). While a send waits
  on Control, mint sweeps through the waveform, and so it does during a
  longer decode once Control has been held past the grace (letting go turns
  it back); with Reduce Motion the bars
  hold an even mint instead. Once the paste has gone, green fills the
  waveform from the left and holds for half a second; once a send's Return
  has gone, the waveform is green and the pill's edge lights green too. Both
  keep the decode clock stopped where the text landed. It redraws only while
  something moves.
- To take back the last thing you said without stopping, swipe left on the
  pill. It widens to show the whole take, and the red line follows your
  fingers, gliding and coasting like any Mac scroll; the cut itself settles
  into a pause or quiet moment right by it. The greyed part to its right is
  what goes. Under it are the words you said, ending under the end of the
  take. They hold still while the line moves: the ones the cut takes turn
  grey where they are, so you can see where you are cutting. When there are
  more words than fit, they glide along once the cut goes back past the
  ones in view. The part not yet transcribed is transcribed when the pill widens, about a
  second. The model gives no word timings, so each word's place is estimated
  from where you were speaking. It holds as long as your fingers stay on the
  trackpad. Lift them and the cut is made 0.9 s after any coasting ends
  (touching again within that keeps editing), or stopping makes it. Holding
  the mouse button on the pill holds it too, and dragging moves the line.
  Swipe back to the end to cut nothing. Pieces already transcribed past the
  cut are dropped, and whatever you say next carries on from the line.
- Microphone: menu bar > Microphone. The pick is stored in app defaults;
  `microphone` in config is the fallback when nothing is picked.
  `preferBuiltInMic: true` records from the built-in mic instead of a
  Bluetooth headset that is also playing the sound, so music or a call in
  the headset does not drop to call quality while the mic is open. A pick in
  the menu or `microphone` still wins.
- If the input goes dead mid-recording (exact digital silence for 0.5 s
  after sound, or 3 s from the start), it is reopened up to 3 times; after
  that, or at once if the device was unplugged, the recording carries on
  from the system default input, then the built-in mic, keeping what was
  already recorded. The log names each switch. A muted input is left alone.
- The model loads on first use (about 1 s) and unloads after `unloadAfterSeconds`
  idle, so the resident process is a few MB between sessions. Idle counts
  from the end of the last recording or decode, cancelled and too-short
  recordings included; it never unloads under a recording or a queued
  decode. Under memory pressure an idle model goes at once. A new `model`
  path takes effect after the decodes in flight. Left unset, `model` is
  Cohere Transcribe 2 Q8, or the first Cohere Transcribe when only that is
  downloaded (an install from before 2 was the default).
- `transcriptStyle` (default `clean`; `default` is the model's own): `clean` has the
  model leave out fillers ("um", "uh") and some repetitions and false
  starts; `verbatim` keeps them. Menu bar > Remove Fillers switches between
  the two (a dash while it is the model's own). Only models with transcript styles read it
  (Cohere Transcribe 2); for others it is ignored, with a line in the log.
- `dictionary` is a list of correct spellings (names, tools, jargon). Each
  is matched fuzzily against the transcript after recognition, ignoring
  case, spaces and punctuation, so `"Neovim"` fixes "neo vim" and "Neo-Vim",
  and `"GGUF"` fixes "G G U F". `dictionaryThreshold` (default 0.8) is the
  minimum similarity; near misses are logged. The model itself cannot be
  biased (transcribe.cpp takes no prompt or vocabulary for Cohere), so this is a
  post-pass.
- `replacements` run after the dictionary: whole-word, case-insensitive,
  in order; set `"regex": true` on an entry to use a regular expression.
  Use these for rewrites that are not spelling fixes, e.g. "pie" -> "Pi".
- `codeNotation` (default true) writes spoken code talk as typed, after the
  replacements. Big-O: "O of n" -> `O(n)`, "O n log n" -> `O(n log n)`,
  "O of n squared" -> `O(n^2)`, "2 to the n" -> `2^n`, also `plus`, `times`,
  `factorial`, `square root of`; the phrase ends at the first word that is not
  math, so "big O notation" stays, and a spelled "one" alone only counts at
  the end of a clause or before a word like "time" or "lookups" ("oh of one
  thing" stays). Arithmetic: "4 minus 52" -> `4 - 52`, "i mod n" ->
  `i % n`, "x plus y times 2" -> `x + y * 2`, "x squared" -> `x^2` in a
  sum, "negative 48" -> `-48`; an operator needs an operand on each side, so
  "5 plus years" and "C plus plus" stay. Variables: a letter right after a type word
  ("the string s", "pointers i and j", "target k") is put in backticks, and
  so is every later standalone use of it. Letters never introduced that way
  ("plan B", "C") are left alone.
  Comparisons: "is less than" -> `<`, "is greater than or equal to" -> `>=`,
  "equals" / "is equal to" -> `==`, "is not equal to" / "does not equal" ->
  `!=`, "is at most" / "is at least" -> `<=` / `>=` (not after a number, so
  "5 at least" stays), "is set to" -> `=`; an undeclared capital letter does
  not compare ("Plan B is at least 2 hours" stays). Indexing, for a declared
  variable: "s of i" / "s at i" -> `s[i]`, "s of i plus 1" -> `s[i + 1]`.
  An expression that uses a declared variable is put in backticks whole:
  "s of i equals s of j" -> `` `s[i] == s[j]` ``. `codeSpans: true` puts
  every expression in backticks (`` `4 - 52` ``, `` `O(n)` ``), for Markdown.
  Identifiers: "camel case max depth" -> `` `maxDepth` ``, also "pascal
  case", "snake case", "kebab case" and "screaming snake case" / "constant
  case". The name runs to punctuation, a small word ("to", "and", "is", "the"
  ...) or four words, so "camel case max depth grows" takes "grows" too: pause
  with a comma, or end the name with "to", "and" and the like. A later "max
  depth" is written `` `maxDepth` `` as well. After "the", "a" or "in" the
  style is being talked about ("the camel case style", "I prefer snake case
  names") and nothing changes. A spoken identifier is an operand:
  "camel case max depth equals 2" -> `` `maxDepth == 2` ``.
  Code talk: a function declared like a variable ("the function f") or a
  spoken identifier before "of" is called, "f of x and y" -> `f(x, y)`
  ("foo of x" stays: say "camel case foo of x"); "x dot length" -> `x.length`
  after a letter, declared name or identifier (not "polka dot", "x dot
  product"), and `x.length` the model writes is an operand; "count plus
  equals 1" -> `count += 1`, also `-=`, `*=`; "i plus plus" -> `i++` (not
  "C plus plus"); "and" / "or" between two comparisons -> `&&` / `||`
  ("i is less than j and j is less than n" -> `i < j && j < n`, but "x
  equals 1 and we stop" keeps "and"), and "not v of i" -> `!v[i]` only in
  such a join.
  Math: "theta of n" / "omega of n" -> `Θ(n)` / `Ω(n)` like Big-O; "log
  base 2 of n" -> `log_2 n`; "n choose k" -> `C(n, k)` (not "I choose 2");
  "x sub i" -> `x_i` after a letter; "sum from i equals 1 to n of x sub i"
  -> `Σ_{i=1}^n x_i` ("product" -> `Π`; the "of" part is needed);
  "is approximately" -> `≈` between operands; "2.5 times 10 to the minus
  3" -> `2.5e-3` after a plain number, and "x to the minus 1" -> `x^-1`.
  Symbols: "x arrow y" -> `x -> y`, "x fat arrow x plus 1" -> `x => x + 1`
  (between operands, so "follow the arrow" and "an arrow function" stay);
  "std double colon vector" -> `std::vector` between two names (not after
  "a", "use" and the like); "dot dot dot" or the model's ". . ." -> `...`;
  "open paren a plus b close paren times c" -> `(a + b) * c`, "b open
  bracket i close bracket" -> `b[i]`, and around any words, "open paren in
  dollars close paren" -> `(in dollars)` (also "brace"), when the close
  follows within 16 words and "the", "a", "missing" do not come before.
- `units` (default true) abbreviates units after a number, as a technical
  writer would: "5 megabytes" -> `5 MB` (KB to PB, KiB to TiB), "200
  milliseconds" -> `200 ms` (also µs, ns), "3 gigahertz" -> `3 GHz` (Hz to
  GHz), "100 megabits per second" -> `100 Mbps` (kbps, Gbps, MB/s), and
  the model's own "4MB" -> `4 MB`. A percent after a number is the sign,
  spelled or not: "five percent" -> `5%`, "twenty-five percent" -> `25%`,
  "two point five percent" -> `2.5%`; "a few percent" stays words.
  Seconds, minutes, hours, bytes and bits stay words ("wait 5 minutes", "a
  10 gigabit network"), and so does a unit with no number ("a few megabytes"). The model writes "3x" itself.
- `quotes` (default true) puts quote marks where you say them: "Locke's
  quote blank slate unquote idea" -> `Locke's "blank slate" idea`, "she
  said, quote, I'm done, end quote" -> `she said, "I'm done"`; "close quote"
  and "open quote" work too. The quote needs its end word: a lone "quote"
  stays a word, as do "a quote", "the quote" and "quote unquote".
- `punctuation` (default true) writes a spoken colon or semicolon as the
  mark: "three things colon first the plan semicolon second" -> `three
  things: first the plan; second`, and between numbers "3 colon 1" -> `3:1`.
  The noun stays a word: "a semicolon", "the colon", "colon cancer".
- `oxfordComma` (default true) adds the serial comma to a list: "apples,
  pears and plums" -> `apples, pears, and plums`, "cooked, cleaned or
  slept" -> `cooked, cleaned, or slept`. The words around "and" must match
  the word before the comma, so an opening phrase is left alone:
  "Yesterday, I went home and slept", "If it works, ship it and tell me".
- `writingMode` (default false; menu bar > Style > Writing Mode, or
  Settings > Transcription) is for prose: the neatest text over the fastest.
  Rules that rewrite words are off: code notation (the spoken ellipsis and
  "open paren ... close paren" stay), paths, units and spelled ratios,
  bullet and numbered lists, the built-in sound-alikes, and spoken "paste".
  Casing, punctuation and spoken colons, quotes, the Oxford comma, your
  dictionary, replacements and sound-alikes, "new line" and "new paragraph"
  stay, and per-app profiles cannot turn the rewrites back on. On the audio,
  pauses reach the model whole, and the recording is split early only at a
  pause of a second or more, not 0.3 s, with each split's sentence break
  checked by a decode that heard both sides. On a 37 s letter with short
  pauses inside sentences it kept three sentences whole that normal mode
  split, and finished as quickly.
- `paths` (default true) writes a spoken path as one: "home slash developer
  slash side slash obsidian dash plugins" -> `~/Developer/side/obsidian-plugins`,
  "slash etc slash hosts" -> `/etc/hosts`, "dot slash build" -> `./build`,
  "dot dot slash shared" -> `../shared`, and inside a path "config dot
  json" -> `config.json`, "dot config" -> `.config`, "dash" and
  "underscore" -> `-` and `_`. A path from home ("home" or "tilde") or the
  root is looked up on disk as it is written, so each folder gets the
  spelling it has: "developer" -> `Developer`, "obsidian plugins" ->
  `obsidian-plugins`, "my notes" -> `My Notes`, "dot files" -> `dotfiles`.
  What is not on disk is written as spoken, with the model's capital on a
  plain word dropped ("Obsidian" -> `obsidian`). "a slash b" between two
  words is `a/b` ("read/write", "and/or", "50/50"); "the slash command",
  "a forward slash" and "type slash and then" stay prose.
- `homophones` (default true) respells two words the model hears right but
  writes as the everyday word: "right" -> `write` where the words around it
  say so ("a dual right problem", "read and right", "right to the file",
  "let me right a test"; "you're right" and "the right file" stay), and
  "cash" -> `cache` unless the words around it say money ("pay in cash",
  "cash out", "petty cash"). The model's ".file" for a spoken "dotfile" is
  written `dotfile`.
- `homophonePairs` adds your own sound-alike words, with no patterns to
  write: `{ "heard": "sink", "meant": "sync", "near": ["data", "calendar",
  "job"] }` changes "sink" only in a sentence that has one of the `near`
  words; `{ "heard": "cue", "meant": "queue", "unless": ["actor", "stage"]
  }` changes it always, except in a sentence with an `unless` word. With
  neither it always changes; with both it needs a `near` word and no
  `unless` word. Words match whole and in any case, a leading capital is
  kept, and `heard` can be a phrase. Other forms ("sinks", "sinking") are
  their own entries. These run before the built-in pair rules and whether
  or not `homophones` is on.
- `layout` (default true) turns spoken layout into lines, after
  `codeNotation`. "bullet sort, next bullet scan" -> `- Sort` and `- Scan`
  on their own lines ("bullet", "new bullet", "next bullet", "bullet
  point"); "number 1 sort, number 2 scan" -> `1. Sort`, `2. Scan`; "new
  line" and "new paragraph" break the line once or twice ("new line, new
  line" leaves a blank line; at the very end the text ends with the
  break), and the commas and periods the model puts around them go. A
  list needs two
  items or more, numbered from 1, and ends at "new paragraph" or the end;
  text before it gets a colon, items drop their period and, unless `casing`
  is "lower", start with a capital. A word before or after that makes the
  trigger a noun leaves it alone: "the next bullet in the list", "bullet
  points are", "the number one reason", "a new line", "start a new line of
  work", "new line character", "the trailing newline".
- Saying "paste" on its own inserts a copy from the clipboard history at
  that spot: the first "paste" in a recording is the newest copy, the next
  the one before it, and so on, starting over each recording.
  `pasteOrder: "oldest"` instead pastes the last N copies oldest first, for
  N commands. The command must stand apart: a pause the model marks with
  punctuation, the start or end, or a spoken "new line" on each side
  ("Here is the error. Paste. And ...", "new line, paste, new line"), so
  "copy and paste it", "paste the link below" and "this paste with" stay.
  A paste you make by hand while recording (Cmd-V, or Ctrl-V in a
  terminal) counts too: after it that recording's first spoken "paste" is
  the copy before the one you pasted, unless you copy something new.
  The copy goes in as it was, after every other rule. The history is the
  daemon's own (macOS has none to read): the last 20 copies since launch
  (text, images, files; none over 64 MB, and images and files together
  under `clipboardRichMiB`, default 192, dropping the oldest), in memory only, skipping items password managers mark
  concealed or transient and hum's own pastes; the log gives counts,
  never contents. With fewer copies than commands the extra ones insert
  nothing. An image or file is pasted on its own between the text around
  it, with Ctrl-V in a terminal (where Claude Code and the like take an
  image) and Cmd-V elsewhere; a copied transcript leaves images out. Saved
  transcripts, Copy Last Transcript, `hum fix`,
  `transcribe` and `listen` show `[paste]` where a copy would go.
- Menu bar > Dictionary… (Cmd-D while the menu is open) opens Settings ›
  Dictionary: words and replacements save as you edit them (keys come out
  sorted and pretty-printed, a symlinked file stays a link).
- Settings › Dictionary (menu bar > Cheat Sheet…) lists each phrase in
  `cheatSheet` with what saying it gives now. Handy for a spoken grammar
  built from regex rules, such as emoticons:
  `"cheatSheet": ["smile face", "wink tongue face"]` shows `:)` and `;P`
  beside them. Under Built in, grouped, each with a Copy button, are the
  shorthands (layout, "paste", Big-O, comparisons, names, code, math,
  units), each run through the post-processing now; groups whose flag is
  off drop out.
- `profiles` (default none) changes things for one app, by bundle ID, for
  text that app gets:
  `{"com.mitchellh.ghostty": {"dictionary": ["kubectl"], "casing": "lower",
  "endPeriod": false, "punctuation": false, "codeSpans": true,
  "trailingSpace": true, "send": false}}`. Any of `dictionary` (added to the
  global terms), `replacements` (after the global ones), `casing`,
  `endPeriod`, `punctuation`, `codeNotation`, `codeSpans`, `oxfordComma`,
  `units`, `layout`, `quotes`, `paths`, `homophones`, `trailingSpace`,
  `cursorContext` and `send` (`false`: a send there is a plain paste, no
  Return). The app is the one frontmost when the recording stopped; the
  profile is laid over the menu's Style pick. A profile that does not parse
  is logged and skipped; the rest of the config still loads. The saved
  `.txt` keeps the global rules; the delivered text and its history line
  follow the profile. To find an app's bundle ID: `osascript -e 'id of app
  "Ghostty"'`.
- Config keys that are missing take their defaults, so `{}` is valid.
  The file is watched (also through a symlink into a dotfiles repo): edits
  apply as soon as it is saved, without a restart, and hotkey changes
  rebind. An edit made while recording or decoding applies once that is done.

Commands:

```sh
hum                    # daemon (what launchd runs)
hum transcribe f.wav   # offline check without the mic (--live: play it in at real time)
hum listen             # record until you stop talking, print the text
hum fix "neo vim"      # apply dictionary + replacements to text
hum mics               # list input devices
hum stats              # stop-key-to-paste times; exits 1 over latencyBudgetMs
hum settings [page]    # open Settings in the running app (general, appearance, …)
hum config             # config path and effective values
hum config set hotkey option+space   # set one key (checked before it is written)
hum model [file.gguf]  # load a model and say what it is and where it runs
hum doctor             # check config, model, permissions, daemon and microphone
hum setup              # the guided installer again: model, hotkey
hum update             # get the newest release (--check: only say if there is one)
hum uninstall          # remove hum, asking about models, settings and recordings
```

`hum listen` is for other programs (Recall's spoken review): it records
from the same microphone as the daemon, stops after speech and then
`--silence-ms` (2000) of quiet (speech is sound well above the room's own
noise, measured as it records, so a fan or air conditioner does not keep it
open; `--levels` prints each 100 ms block's level and the threshold to stderr), gives up after `--nothing-ms` (8000) with
nothing heard, and stops at `--limit-ms` (60000) regardless. Quiet is
anything under the speech threshold. SIGUSR1, or a headset's mute gesture
(an AirPods press, macOS 14's input mute handler; `--levels` prints `muted`), stops it and
transcribes what was recorded, like the hotkey's second press. It writes `ready`
to stderr once the mic is live, `stopped` once it is released (before
transcribing) and the transcript to stdout (empty when
nothing was said). SIGTERM or SIGINT stops it at once with no output (exit
143 or 130); errors are one line on stderr with exit 1. No sounds, pill, or
paste, and it runs alongside the daemon.

Logs: `~/.local/state/hum/hum.log` when not started from a terminal.

## Layout

- `Sources/hum/` — the app: hotkey tap, mic capture, model wrapper, paste.
- `Tests/humTests/` — `swift test`: tables for the text rules (code
  notation, emoticon replacements), the speech gate, chunking and loop cuts.
  `swift test --filter ModelTests` also decodes system-voice speech with the
  real model, whole and as a live recording, and checks the text is the same.
- `Vendor/TranscribeCpp/` — upstream Swift binding, vendored verbatim (Apache 2.0).
- `Vendor/TranscribeCpp.xcframework/` — prebuilt native library, not tracked; `scripts/fetch-deps.sh`.
- `Resources/Info.plist` — bundle metadata and the microphone usage string.
- `scripts/` — fetch deps, fetch model, make signing cert, build bundle,
  install, and `benchmark.sh`: speech made with `say`, decoded whole and
  `--live`, the text compared byte for byte with saved baselines and the
  times printed (`--baseline` saves them; `--daemon-log` adds the daemon's
  paste and Return timings, numbers only). Synthetic speech has no room
  noise, so it checks speed and the text pipeline, not the speech gate.

## Model

[`handy-computer/cohere-transcribe-2.0-gguf`](https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf)
on Hugging Face, converted from Cohere's Apache-2.0 release
([`CohereLabs/cohere-transcribe-2.0`](https://huggingface.co/CohereLabs/cohere-transcribe-2.0)).
It needs transcribe.cpp 0.5.1 or later. On 200 FLEURS English clips it made
about a quarter fewer word errors than the first version
([`cohere-transcribe-03-2026`](https://huggingface.co/handy-computer/cohere-transcribe-03-2026-gguf),
3.9% against 5.2%) and decoded about 10% faster; the first version is still
offered by the installer.
The installer pins the revision and verifies SHA-256 for every model it
offers (`scripts/models.sh`). Other transcribe.cpp GGUFs load too (Parakeet,
Whisper and more under [`handy-computer`](https://huggingface.co/handy-computer));
the text rules were tuned on Cohere's output.

## License

MIT, see [`LICENSE`](LICENSE). The vendored `Vendor/TranscribeCpp/` binding
keeps its own Apache 2.0 license.
