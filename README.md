# Mouth Keyboard

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Latest release](https://img.shields.io/github/v/release/SubjectCarterSoftware/mouth-keyboard?display_name=tag)](https://github.com/SubjectCarterSoftware/mouth-keyboard/releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)](#requirements)

Local-first voice writing with a built-in buddy for macOS.

Mouth Keyboard turns speech into text anywhere on your Mac. Use it as plain dictation when you want a raw transcript, or say "buddy" to route the transcript through the built-in assistant for cleanup and rewriting.

## Demo

[![Watch the Mouth Keyboard demo on YouTube](https://img.youtube.com/vi/mV1iYwyAS8I/maxresdefault.jpg)](https://youtu.be/mV1iYwyAS8I)

<p align="center">
  <a href="https://github.com/SubjectCarterSoftware/mouth-keyboard/releases/latest/download/MouthKeyboard.dmg">
    <img src="https://img.shields.io/badge/Download-MouthKeyboard.dmg-2ea44f?style=for-the-badge&logo=apple&logoColor=white" alt="Download MouthKeyboard.dmg">
  </a>
</p>

<p align="center">
  <img src="assets/Pill_recording_state.png" alt="Mouth Keyboard recording pill" width="228">
</p>

## Features

- Local Parakeet model (via FluidAudio, on the Neural Engine) for transcription
- Assistant actions run through a signed-in command-line agent you already have: Claude Code, Codex, or Antigravity
- Context pass-through from copied text, selected text, and the last transcript
- Local history tracking
- Note saving
- Custom vocabulary packs
- Word replacements
- Preferred microphone selection

## Install

1. Download `MouthKeyboard.dmg` from the [latest release](https://github.com/SubjectCarterSoftware/mouth-keyboard/releases/latest).
2. Open the disk image.
3. Drag `MouthKeyboard.app` into `Applications`.
4. Launch Mouth Keyboard from `Applications`.

Grant Microphone and Accessibility permissions, choose your shortcuts, then click **Finish Setup** on Preferences. Parakeet downloads in the background. You can check its progress in **Settings → Advanced**.

## Usage

Use your shortcut, speak, and release. Mouth Keyboard transcribes locally and sends the result to your clipboard or active app.

Say "buddy" anywhere in the message when you want the assistant to rewrite or refine the transcript before output.

The assistant runs through a command-line agent that is already installed and signed in on your Mac: Claude Code (`claude`), Codex (`codex`), or Antigravity (`agy`). Pick one under **Settings → Advanced → Assistant CLI**, along with its model, thinking level and access. "No access" (text in, text out) is the default and recommended. The settings screen shows the exact command it runs, lets you edit it, and has a Test button. Each request starts the CLI once, sends your text and the instructions on standard input, and waits up to 30 seconds. If the CLI is missing, signed out, or too slow, the raw transcript is pasted instead.

While recording, click the Screenshot button (or press your **Take screenshot** key) to trigger macOS's own region screenshot, the same as pressing Cmd+Ctrl+Shift+4. Drag to copy a region to the clipboard and queue one screenshot, or press Escape to cancel. No Screen Recording permission is needed. This relies on the system "Copy picture of selected area to the clipboard" shortcut being enabled (System Settings → Keyboard → Keyboard Shortcuts → Screenshots) and on the Accessibility permission that auto-paste already uses. Voice recording continues during selection. Set **Take screenshot** in **Settings → Hotkeys** to use a single key or a key combination; the shortcut is active only during recording and is unassigned by default. If you finish recording during selection, the app waits for the capture or cancellation before processing your transcript.

While recording, click the orange Restart button (or press Ctrl-R, which you can change under **Settings → Hotkeys**; it is active only during recording) to discard what you have said so far and keep recording. Screenshots you have already copied are kept. On the Done pill, **Copy** copies the text and **Copy screenshots** copies the collected images or files.

First-launch setup sets the screenshot key on its **Shortcuts** step. It is optional, and you can leave it blank and use the Screenshot button.

## Privacy

- Audio is captured only while you are recording.
- Transcription runs locally on your Mac.
- Plain dictation never leaves your Mac. Assistant requests send their text to the signed-in CLI you pick (Claude Code, Codex, or Antigravity), which sends it to that vendor under your own account.
- Mouth Keyboard stores no API keys.

See [PRIVACY.md](PRIVACY.md) for details.

## Requirements

- macOS 14 or later
- Apple silicon for the downloadable DMG
- Microphone permission
- Accessibility permission for auto-paste

## Build From Source

Build the debug app:

```bash
./scripts/build-app.sh
```

Build the local DMG installer:

```bash
./scripts/build-dmg.sh
```

The DMG is written to `dist/MouthKeyboard.dmg`. Release packaging and notarization notes are in [docs/RELEASING.md](docs/RELEASING.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, signing, build, and test guidance.

## License

[MIT](LICENSE)
