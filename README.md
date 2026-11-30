# MidiWatch

See every MIDI message your devices send.

MidiWatch shows the MIDI that your devices send, from as many ports at once as you like: lit
keyboards and piano rolls, a knob for each controller (NRPN and RPN as one), clock and transport,
and a log with the raw messages. It only listens: it never sends MIDI to anything.

Website and manual: https://jiripisa.github.io/midiwatch/

## Use

1. Select the ports to watch in the Ports list at the left, and press Start (or Cmd-Return).
2. A port's panel appears with its first message; each channel gets a section with keys and knobs.
3. The icons of a panel filter it, show its log, mute it or hide it. The roll icon opens a piano roll.
4. "Follow activity" scrolls to where something happens; "Clock" chooses the clock of the grid.
5. Stop freezes the canvas, Reset empties it. Nothing starts by itself: it waits for Start.

Requirements: macOS 27 or later on an Apple Silicon Mac. MidiWatch keeps its settings in `~/Library/Application Support/MidiWatch/settings.json`.

Native macOS app (SwiftUI), built with Swift Package Manager and shell scripts; no Xcode project.

## Build and run

You need Xcode (the command line tools alone cannot compile the app icon).

```
./run.sh            # debug build, runs in the terminal with logs (Ctrl+C quits)
./run.sh release    # optimized build, opens the app
swift test          # tests
./build.sh dist     # signed, notarized DMG (needs a Developer ID, see development_workflow.md)
```

To try it without any device, `swift scripts/virtual-sources.swift` plays four virtual devices for a
minute. It makes virtual sources only and opens no destination.

Details: [development_workflow.md](development_workflow.md).

## License

MIT, see [LICENSE](LICENSE).
