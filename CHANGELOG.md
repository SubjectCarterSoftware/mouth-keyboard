# Changelog

All notable public release changes should be documented here.

## 0.1.5

- Finish setup on Preferences after Permissions and Shortcuts. The speech model
  downloads in the background, so you can close setup immediately.
- Dictation now uses NVIDIA Parakeet for local English transcription. Check
  download progress in Settings → Advanced.
- Assistant requests now use your signed-in Claude Code, Codex or Antigravity
  CLI. Choose the CLI, model and access level in Settings → Advanced → Assistant CLI.
  If the assistant fails, Mouth Keyboard returns the raw transcript.
- Capture a region of the screen while recording with the Screenshot button
  or a custom shortcut. Restart a recording with Ctrl-R and keep your screenshots.
- Copy text and screenshots separately from the Done pill.

## 0.1.4

- Images copied while a recording is running (e.g. a Cmd+Ctrl+Shift+4
  screenshot) and files copied in Finder are now pasted together right after
  your dictated text, with a short badge on the recording pill showing how
  many are queued. Hovering the badge while recording or processing lets you
  drop just the newest item or clear the whole queue with the ✕ — cleared
  items are never pasted, saved to history, or offered from "Copy Last
  Images & Files". This only happens for plain dictation, not assistant
  rewrites. Screenshots are saved alongside the transcript in history as PNG
  copies (other files are recorded by path only), viewable and clickable from
  the history detail view, with a "Copy with images" action alongside the
  existing copy. Controlled by a new "Paste copied images" preference in
  Settings > General (on by default) and a "Save copied images" preference in
  Settings > Historical Transcripts (on by default).
- The app now quietly restarts itself during natural away windows (screen
  lock, screensaver, or 30+ minutes without input) once it has been running
  for at least 4 hours, so long sessions always start from a clean slate.
  Restarts are skipped while a dictation, model download, or prewarm is in
  flight or while the Settings/Guides window is open, and the fresh instance
  finishes prewarming before you return.
- Added a "Transcripts & Notes" onboarding step to enable transcript history
  and note saving during setup. Note saving now has an explicit on/off toggle
  in Settings > Note Saving and defaults its destination to
  `~/Documents/Mouth Keyboard Notes` (existing configured destinations are
  preserved and remain enabled).
- Added a "Reduce system audio while recording" preference (Settings >
  General, on by default): halves the system output volume while the
  microphone is recording and restores it afterward. Manual volume changes
  made mid-recording are left untouched, and an interrupted recording is
  repaired on the next launch.
- Renamed the app from TypeLessBuddy to Mouth Keyboard. The repository now
  lives at `SubjectCarterSoftware/mouth-keyboard` (old GitHub URLs redirect),
  and the bundle identifier changed to `com.elicarter.MouthKeyboard`, so macOS
  treats this as a new app. If you are upgrading from a TypeLessBuddy install:
  - Re-grant Microphone and Accessibility permissions on first launch.
  - To keep downloaded models, notes, and history, move the old data folder
    before launching:
    `mv ~/Library/Application\ Support/TypeLessBuddy ~/Library/Application\ Support/MouthKeyboard`
  - Preferences and any saved cloud API key are not carried over; reconfigure
    them in Settings.
- Prepared repository hygiene and contributor documentation for open-source
  publication.

## 0.1.0

- Initial public release pending.
