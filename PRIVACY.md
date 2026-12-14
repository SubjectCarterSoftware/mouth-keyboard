# Privacy

Mouth Keyboard is designed as a local-first macOS voice writing app. Speech
transcription runs on your Mac; assistant rewrites go through a command-line
agent you choose and are described below.

## Microphone Audio

Audio is captured only when you activate dictation with the configured shortcut.
The app uses a local Parakeet speech model, run through FluidAudio on your Mac,
for transcription. Audio is not sent to a cloud service for transcription by
Mouth Keyboard. The model is downloaded once from Hugging Face; only the model
files are fetched, and no audio is uploaded.

## Text And Clipboard

Transcribed text is copied to the clipboard and may be auto-pasted when
Accessibility permission is enabled. Clipboard-aware features may read clipboard
text to provide context, but clipboard contents marked as concealed or sensitive
are not read or persisted.

Depending on app settings and feature use, generated text, notes, preferences,
and related app state may be stored locally in Application Support.

## Copied Images And Files

While a recording is running, images (like screenshots) and files copied in
Finder are read from the clipboard so they can be pasted alongside your
dictated text — this only happens during an active recording, and copies
marked as concealed (e.g. password manager entries) are always ignored.
Copied images are held in memory and briefly written to a temporary folder
solely so they can be pasted as files; that folder is cleaned up automatically
after an hour. Other copied files are never read or duplicated — only their
location on disk is referenced. These images and files are saved with a
transcript in history only when both history and the "Save copied images"
setting are on, and even then only images are copied into history (other
files remain a path reference). None of this is sent to any model or network.

## Assistant Requests

Plain dictation never leaves your Mac. When you say your assistant's name, the
transcript and all of the captured context available at that moment (text you
selected, text on the clipboard, and your previous transcript) are sent, even
when the request does not use them; the model decides what is relevant.
Clipboard items marked concealed by password managers are never included. The
text goes to a command-line agent that you installed and signed in to
yourself: Claude Code, Codex, or Antigravity, whichever you choose in Settings. Mouth Keyboard runs that tool on your Mac, one request at a time,
and passes the text on standard input. From there the tool sends it to its
vendor (Anthropic for Claude Code, OpenAI for Codex, Google for Antigravity)
under your own account, and that vendor's privacy and retention terms apply.
Mouth Keyboard does not store or see any API key or login for these services.

Requests run inside an empty folder that Mouth Keyboard owns
(`~/Library/Application Support/MouthKeyboard/AssistantWorkspace`). The default
"No access" setting asks the tool to work with text only; "Read-only" and
"Full access" let the tool read or change files and run commands, and are
off unless you turn them on. Copied images and files are never sent.

If no assistant request is made, nothing is sent to any CLI.

## Speech Model

The Parakeet speech model is downloaded once from its upstream model source and
stored locally. It can be removed from the app's settings.

## Telemetry

This project does not currently include analytics or telemetry code. If that
changes, this document should be updated before release.
