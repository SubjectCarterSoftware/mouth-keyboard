# Contributing

Thanks for considering a contribution to Mouth Keyboard.

## Setup

Requirements:

- macOS 14 or later
- Xcode with macOS app development support
- Swift Package Manager access to the dependencies pinned in `Package.resolved`

Clone the repository, open `MouthKeyboard.xcodeproj`, and use the shared
`MouthKeyboard` scheme for normal development.

## Signing

The repository uses `Config/Signing.xcconfig` for shared signing defaults. If
you need a personal Apple Developer Team ID, create this ignored local file:

```xcconfig
// Config/Signing.local.xcconfig
DEVELOPMENT_TEAM = YOURTEAMID
```

Do not commit local signing files, certificates, provisioning profiles, or
export options.

## Build

Use the repository build script:

```bash
./scripts/build-app.sh
```

The debug app is written to:

```text
build/DerivedData-app/Build/Products/Debug/MouthKeyboard.app
```

Build products under `build/` and release artifacts under `dist/` are local
artifacts and should not be committed.

## Tests

Run the normal unit suite with the `MouthKeyboard` scheme:

```bash
xcodebuild test -scheme MouthKeyboard
```

The default scheme runs `MouthKeyboardTests` only. It is dependency-injected and
does not trigger microphone, accessibility, or automation OS prompts.

Do not run UI tests as part of normal development. They launch the real
app and may require approving OS prompts. Run them only at a machine where you
can approve prompts, using the `MouthKeyboardManualUI` scheme.

Assistant tests never launch a command-line agent; the process runner is
injected. To try a real CLI, use the Test button under Settings, Advanced,
Assistant CLI.

## Pull Requests

Before opening a pull request:

- Run the focused tests for the code you changed.
- Update docs when behavior, setup, permissions, or privacy behavior changes.
- Keep generated build output, local models, secrets, and signing files out of
  the diff.
- Note any manual testing that could not be automated, especially permission,
  microphone, clipboard, or accessibility flows.
