# MidiWatch (working name): design

Native macOS 27 app that shows incoming MIDI messages from selected devices in a user-friendly form.

Provenance: **[U]** stated by the user, **[A]** proposed and accepted by the user, **[C]** the writer's call, open to correction.

## 1. Intent and why

[U] The user runs a dawless studio around an iConnectivity mioXL, plus USB controllers connected to the same Mac and configured there with their editors. The app serves two jobs:

- **Studio overview:** a view on a studio monitor of everything flowing through the mioXL, e.g. what a MIDI Cake plays or which notes Hapax MIDI effects generate.
- **Detective:** turn the filter on a TEO-5 or touch a controller and see at once what was sent.

The app is developed on one Mac and runs on another (the studio Mac). The development Mac has no mioXL, so hardware checks happen in the studio.

## 2. Goals, non-goals, anti-goals

Goals:
- [U] Listen to several devices at once without losing notes or messages.
- [U] Newest MIDI and UI frameworks; macOS 27 only.
- [U] Show activity as keyboards, knobs, trails, lamps and symbols rather than raw numbers.

Non-goals [C]: sending MIDI, recording or exporting MIDI files, MIDI routing, older macOS. [A] Messages an editor sends *to* a device are not monitored, only incoming ones.

Anti-goals [C]: losing messages silently; slow drawing affecting capture; converting values so that they differ from what the device sent.

## 3. Devices and monitoring

- [A] **One panel = one MIDI port (CoreMIDI source).** The user can rename a port ("TEO-5").
- [U] The user picks ports to monitor from a list of everything available. [A] The list is grouped by device and can be checked in bulk. [C] It includes virtual sources and updates when devices come and go.
- [U] The Ports panel can be hidden, because the user mostly keeps one setup and does not need to see it all the time. [C] It is a standard macOS sidebar with the toolbar toggle and shortcut; the canvas takes over its space, and the state is remembered. It is visible on first launch, when nothing is selected yet. Hiding it does not affect monitoring.
- [C] Selection, names, filters and mute/hide states persist per port, keyed by the CoreMIDI unique ID; the port name together with the device name is the fallback, used only when unambiguous. A selected port that disappears has its panel dimmed and its sounding notes ended; it reconnects automatically. Nothing is selected on first launch.
- [U] The user can start and stop monitoring and reset the displayed data.

| Action | What is shown | What keeps running |
|---|---|---|
| Mute [U/A] | the panel/section stays, nothing in it changes | capture and state; after unmute the keys and knobs are right at once |
| Hide [U/A] | minimised to a strip with an activity lamp ([C] a clock alone does not light it, as it would never go out) | everything |
| Filter [U/A] | selected message types disappear | capture; enabling a type brings its history back |
| Stop [U/A] | the canvas freezes, sounding notes are ended | nothing is captured |
| Reset [U/A] | empty canvas; panels return with the next message | monitoring if it was on; names and settings stay |

[A] Monitoring captures everything from the selected ports. Mute, filter and hide change only what is visible.

[U] The app does not start with the computer, and launching it does not start monitoring: it waits until the user presses Start. The saved port selection is restored. [C] While monitoring, the Mac does not go to sleep by itself, as it would receive nothing then; its display may (controller's ruling, 2026-11-30: no message may be lost). [C] A setting "Keep display awake while monitoring" is off by default; full screen is the standard macOS one.

[C] Restarting after Stop continues in the same panels; the log marks the gap. Reset also clears history.

## 4. Canvas, panels, sections

- [U] After monitoring starts the canvas is empty. A port's panel appears with its first message. [C] Active Sensing does not create a panel; a message hidden by the filter does not either. The filter, and an activity lamp, are therefore also in the port list, so a port whose messages are all filtered never looks dead.
- [U] A panel has an **All** section and a section for each of channels 1-16 that received a message.
- [A] Sections are stacked, not tabbed. A new channel arrives expanded. [C] All is minimised while only one channel is present and expands when a second arrives, unless the user set it. Rolls start closed. A section is either expanded or hidden (minimised); there is no third collapsed state.
- [C] Muting or hiding a channel section affects only that section. All is a section of its own with its own mute and hide. The filter belongs to the panel and applies to every section.
- [C] Clock, transport and SysEx belong to the panel, not to a channel.
- [A] **All** is a merged view: one keyboard and one roll for all channels, coloured by channel. Each channel has one fixed colour across the app. A key sounding on several channels is split into coloured stripes. A knob belongs to a channel + CC pair.
- [A] Panels keep stable positions and the canvas scrolls; quiet panels do not shrink by themselves. A "Follow activity" toggle scrolls to the panel where something just happened.
- [A] Panel header: port name, clock lamp and BPM, transport, and controls for filter, log, mute and hide.

## 5. What is displayed

**Notes**
- [U] Incoming notes show a keyboard with the sounding keys lit. [A] Key brightness = velocity. The range starts at what is played and grows; it can be switched to 88 keys or all 128. [U] Keys have the real proportions of a piano, also black against white. [A] They never stretch: a key is at most 110 pt long, and the automatic range has as many whole octaves (at least two) as that takes for the width; it does not shrink while playing.
- [U] An icon expands the keyboard into a piano roll with trails: length = gate, brightness = velocity.
- [U] Two views: **rising** (trails run up from the keys) and **left to right** (keys on the left, notes added like in the Ableton Live note editor). [U] Like a clip being recorded in Ableton, the left-to-right view first fills: the section's first note is at the keys, a thin line at "now" moves to the right, and when it reaches the right edge the strip moves to the left. [A] From then on it scrolls continuously, with "now" at the right edge. A pause or Stop and Start do not begin it anew, Reset does; it cannot be scrolled back before that. [A] If the main clock had a beat at most 50 ms before the first note, the roll begins with that beat. After Stop the user can scroll back through the roll's history, as far as the kept messages reach. The user called these horizontal and vertical. [A] The view is switched per section.
- [A] The window spans 2-32 s. With a running clock the grid follows beats, otherwise seconds. The grid uses one app-wide main clock, chosen by the user (default: the first port with a clock), so all rolls line up ([A] left to right only once they scroll: while they fill, each begins with its own first note); each port still has its own BPM and lamp. [C] "Running" means ticks are arriving; Start resets the bar position. If the main clock is lost, the grid falls back to seconds until it returns. A held note grows until its note off.
- [C] Note on with velocity 0 is a note off. A repeated note on for a sounding note closes the earlier trail. CC 120 and 123 close all trails of the channel. Sustain (CC 64) does not lengthen the gate.

**Controllers**
- [U] Each received CC gets a knob that turns and shows its current value. [A] It shows the number, the standard name if one exists and the value. The last moved knob is highlighted. Knobs are ordered by number. Names can be overwritten and are stored with the port.
- [A] NRPN is composed into one knob ("NRPN 123 = 456"). [C] RPN likewise; CC 6/38/96/97 without a selected parameter are ordinary CCs. The log shows the composed line, expandable to the raw CCs.
- [A] Pitch bend, aftertouch and program change have small indicators of their own; polyphonic aftertouch changes key brightness.

**Clock and transport**
- [U] With incoming clock the panel shows BPM and a lit lamp. [A] The lamp blinks on the beat and goes dark after 1 s without clock. [C] BPM is computed from CoreMIDI timestamps, averaged over four beats (the line through the last 97 ticks; from 25 ticks on while it fills), with one decimal. While the tempo changes, over less, down to one beat. A gap, a Start and a jump of the tempo begin anew; the last tempo stays until there is another one.
- [U] Play, stop and similar messages appear as icons or lit symbols. [A] Play or Stop stays lit, Continue flashes as Play, Song Position shows as bar/beat ([C] 4/4 assumed).

**Log**
- [A] Expandable per-panel list: time, channel, number, value. SysEx is listed with its length and content. [C] One that did not complete (its start or end did not come) is listed too, as far as it arrived.
- [A] It keeps the last 100,000 messages per port. Clock is not stored. [C] Neither is Active Sensing. SysEx content is capped at 16 MB per port, oldest dropped first.

**Filter types** [A]: notes, CC/NRPN, pitch bend, aftertouch, program change, clock, transport, SysEx.

**MIDI 2.0** [C]: state is keyed by UMP group + channel; the group is shown only if a port uses more than one. Knobs and the log show values in native resolution. Registered/assignable controllers behave as RPN/NRPN knobs. Per-note controllers, per-note pitch bend and other message types appear only in the log, under an "other" filter type.

## 6. Constraints

- macOS 27, Swift 6, SwiftUI; verified toolchain: Xcode 27.2, Swift 6.4.2, SDK 27.2.
- [A] Delivered to the studio Mac as a signed, notarized DMG. The studio Mac must run macOS 27.
- [C] Project skeleton, build and release come from the user's `new-macos-app` skill (SwiftPM, `build.sh`, `run.sh`); it asks about repo, license, website and updates. SwiftPM does not necessarily compile `.metal` files in command-line builds; verify early and, if needed, compile in `build.sh` or at runtime.
- [C] UI language: English.
- [A] CoreMIDI's receive block runs on a high-priority CoreMIDI thread and is marked realtime: no locks, allocation or UI work there.
- What the mioXL does not route to the Mac cannot be shown.

## 7. Architecture

[U] Architecture must be designed carefully so nothing is lost across several devices.

```
CoreMIDI receive block -> lock-free ring per port -> processing off the main thread -> state + history
   (copy only)             (counts overflow)          (parse UMP, NRPN, BPM, notes)         |
                                                                       UI pulls a snapshot per frame
```

- [A] Receive through `MIDIInputPortCreateWithProtocol` / `MIDIEventList`. Each port is read in its own protocol (`kMIDIPropertyProtocolID`), since CoreMIDI otherwise converts. [C] A protocol change on a live endpoint is observed and the port reconnected.
- [A] If a ring overflows, the panel shows the number of lost messages. [C] The log says it where they were lost, and what was sounding or unfinished ends there.
- [A] SwiftUI for the window, controls, knobs and texts; Metal for keyboards and rolls.
- [C] Separate modules: capture, processing (pure, fed by recorded or synthetic events), rendering layout (pure), UI.
- [C] Drawing target: 10 open rolls at 60 fps at 4K on an Apple Silicon Mac, checked by the developer with synthetic load; the studio Mac model is unknown.
- [C] Acceptance, with virtual sources: 16 ports at 1,000 messages/s each plus one burst of 10,000 messages/s lose nothing, also while the main thread is blocked for 5 s. Each ring holds at least 2 s at 10,000 messages/s.

## 8. Approaches

- **A. SwiftUI Canvas for everything:** least code; the main thread draws all rolls and may stutter with ten open.
- **B. SwiftUI + Metal (picked by the user):** many rolls smooth, natural glow, exact lengths and cheap zoom/view changes; more code up front, shaders, harder debugging.
- **C. SwiftUI + AppKit/Core Animation:** simpler start, system-driven animation; thousands of layers under load, expensive glow, awkward zoom and clock grid.

Why B: many ports at once, precise gates, velocity glow (glow later reduced on the user's request), two views and a clock grid. Performance comparisons are reasoned, not measured.

## 9. Visual design

- [U] This description goes to Codex, which proposes the look and produces images of the UI and an app icon. The user picks from three options.
- [C] The three options are complete directions (UI image + matching icon); UI and icon may be mixed. The canvas must work as an always-on studio monitor display. Codex chooses panel arrangement. 

**Picked [U]: direction 1, "Night Signal", with its icon** (the user answered "A"; read as the first direction). References: `docs/design/direction-1-ui.png`, `docs/design/direction-1-icon.png`, colours and the 16-channel palette in `docs/design/README.md`.

- Arrangement: a spacious grid of panels with large ivory keys, trails and arc knobs on charcoal; hidden panels as strips at the bottom. [U] Trails are crisp; only sounding notes have a small glow.
- [C] Borrowed from direction 3: the large value readout and the full frame around the last moved knob.
- [C] The images set the mood; this document wins where they differ. Known errors to fix: finished trails must detach from the keys after note off; lit keys and knob angles must match the data; the main-clock choice, keyboard range and section lamps are missing; the clock lamp and transport belong on every panel that receives them.
- [C] The icon gets a clean-up pass (uneven key shapes at the bottom) and is compiled with `actool` from opaque full-bleed art.

## 10. Left to the builder

Ring implementation, snapshot mechanism, Metal pipeline, exact sizes, animation timing, channel palette within the picked direction, test structure.
