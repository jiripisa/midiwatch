# MidiWatch — Development Workflow, Build & Distribution

## 1. Toolchain & Project Layout

- Xcode (Swift 6; the command line tools alone are not enough, `actool` compiles the
  app icon), macOS 27+. No Xcode project: Swift Package Manager builds the code,
  `build.sh` assembles the `.app` bundle.

```
midiwatch/
├── Package.swift
├── Sources/MidiWatchCore/      # logic without UI or CoreMIDI
├── Sources/MidiWatchCapture/   # receives from CoreMIDI
├── Sources/MidiWatchLayout/    # where things are drawn (pure)
├── Sources/MidiWatch/          # the app: SwiftUI, AppKit, Metal (thin layer)
├── Tests/                      # Swift Testing, a target for each module
├── Resources/               # Info.plist, entitlements, AppIcon.png (1024 px), AppIcon.icon
├── scripts/make_appcast.py  # Sparkle feed, called by build.sh dist
├── scripts/virtual-sources.swift  # virtual MIDI sources to try the app with
├── docs/                    # GitHub Pages website + manual
├── build.sh                 # debug | release | dist | clean
└── run.sh                   # debug (logs in terminal) | release (open .app)
```

## 2. Build (`build.sh`)

| Command | Result |
|---|---|
| `./build.sh` / `./build.sh debug` | `swift build` → `build/debug/MidiWatch.app` (ad-hoc signed) |
| `./build.sh release` | same with `-c release` → `build/release/MidiWatch.app` |
| `./build.sh dist` | release build → **Developer ID signing (hardened runtime)** → notarized + stapled app → **DMG** → notarized + stapled DMG → `docs/appcast.xml` |
| `./build.sh clean` | removes `build/` and `.build/` |

### 2.1 App-bundle assembly (all modes)

Executable → `Contents/MacOS`, `Resources/Info.plist` → `Contents/`,
`Resources/AppIcon.icon` (Icon Composer document, with `Resources/AppIcon.png` copied
into a temporary copy) → `Assets.car` + `AppIcon.icns` (`actool`, needs full Xcode;
missing icon files or a failed compile stop the build), Sparkle.framework →
`Contents/Frameworks` (XPC services removed; the app is unsandboxed), its
licence text → `Contents/Resources/Sparkle-LICENSE.txt`, PkgInfo,
then an ad-hoc signature with the entitlements. New resource files must be
copied in `build.sh` explicitly.

### 2.2 Distribution (`dist`)

1. Sign Sparkle's parts inside-out, then the app with the first "Developer ID
   Application" identity in the Keychain, hardened runtime, timestamp.
2. Notarize the zipped app (`notarytool --keychain-profile notary --wait`), staple it.
3. Build `build/MidiWatch.dmg` (app + Applications symlink), sign, notarize, staple.
4. `scripts/make_appcast.py` signs the stapled DMG with Sparkle's `sign_update`
   (EdDSA private key from the login Keychain) and writes `docs/appcast.xml`:
   version, release notes from the CHANGELOG section, the GitHub Release
   download URL, length and signature. Create the GitHub Release (DMG uploaded
   as `MidiWatch-<version>.dmg`) **before** pushing the appcast, so the feed
   never points at a missing file.

A notarization `HTTP status code: 403. A required agreement is missing or has
expired` is an account issue: accept the updated agreement at
developer.apple.com/account.

### 2.3 One-time signing setup (per machine)

1. A **Developer ID Application** certificate in the login keychain.
2. A stored notarization profile named `notary` (or set `NOTARY_PROFILE`):
   ```
   xcrun notarytool store-credentials notary \
     --apple-id <apple-id-email> --team-id <TEAMID> --password <app-specific-password>
   ```
3. The Sparkle EdDSA key: `.build/artifacts/sparkle/Sparkle/bin/generate_keys`
   keeps the private key in the login Keychain and prints the public key that
   lives in `Info.plist` (`SUPublicEDKey`). Back it up
   (`generate_keys -x <file>`, kept offline): without it no update can ever be
   signed for existing installs again.

### 2.4 Entitlements & sandbox policy

The app ships **unsandboxed** (`com.apple.security.app-sandbox = false`),
which is fine for Developer ID / DMG distribution; Gatekeeper needs the
hardened runtime and notarization. Add entitlements to
`Resources/MidiWatch.entitlements` only when a feature needs them.

## 3. Run (`run.sh`)

- `./run.sh debug` *(default)* — rebuilds when anything under `Sources/` or
  `Resources/` is newer than the binary, registers the bundle with Launch
  Services, then runs the binary in the terminal: logs stream live, Ctrl+C quits.
- `./run.sh release` — rebuilds if stale, then `open`s the app.

## 4. Development Methodology

- Logic goes into `MidiWatchCore` or `MidiWatchLayout`, test first (`swift test`);
  the UI has tests without a screen, and is looked at in pictures and in the app.
- Conventional Commits without a scope: `feat: …`, `fix: …`, `test: …`,
  `docs: …`; a release is `chore(release): v1.2.0 — …`.
- `main` is always green: builds, tests pass, the app launches.

### Versioning & releases

- The version lives in `Resources/Info.plist` (`CFBundleShortVersionString`
  and `CFBundleVersion`), semantic versioning, starting at 0.1.0.
- Releases follow the project skill `.claude/skills/release/SKILL.md`.
- Pushes to GitHub happen only after explicit confirmation.

## 5. Measuring and checking without devices

| What | How |
|---|---|
| Four virtual devices, dense notes, or the load of the load test | `swift scripts/virtual-sources.swift [scenario \| dense \| load] [seconds]` |
| Pictures of the window, the panels and the rolls | `MIDIWATCH_PICTURES=<directory> swift test --filter Pictures` |
| The scenario's clock and messages, with the app's engine | `MIDIWATCH_SOURCES=1 swift test --filter VirtualSourcesTests` |
| Frame times, main thread, received and lost messages | `MIDIWATCH_FRAME_LOG=<directory>`, written when the app quits (`FrameLog.swift`) |
| Another settings directory, so that the user's settings stay untouched | `MIDIWATCH_SETTINGS_DIR=<directory>` |
