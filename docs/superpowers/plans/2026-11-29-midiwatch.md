# MidiWatch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native macOS 27 app that shows incoming MIDI from selected ports as panels with keyboards, piano rolls, knobs, clock and transport, without losing messages.

**Architecture:** CoreMIDI's receive block copies packets into one lock-free ring per port. A dedicated thread drains the rings into pure processing code and bounded history. The UI pulls snapshots per frame; SwiftUI draws the window, Metal draws keyboards and rolls.

**Tech Stack:** Swift 6.4, SwiftPM, SwiftUI, Metal, CoreMIDI (`MIDIEventList`), Synchronization, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-29-midiwatch-design.md`; look: `docs/design/README.md`, `docs/design/direction-1-*.png`.

## Global Constraints

- macOS 27 only; `swift-tools-version: 6.4`; Swift 6 language mode; no Xcode project.
- English UI. Never sends MIDI to any endpoint. Tests use virtual sources created by the test only, never connected hardware.
- Receive block: no locks, allocation, logging, reference counting work or UI.
- Each port is read in its native protocol (`kMIDIPropertyProtocolID`, default 1.0).
- Mute, filter and hide affect display only. The only discards are the history caps: 100,000 messages and 16 MB SysEx per port.
- Clock and Active Sensing are not stored in history.
- The app never starts monitoring by itself and is not a login item.
- Shaders: Swift string compiled with `device.makeLibrary(source:)`. The Metal Toolchain is not installed on the development Mac (`.metal` in SwiftPM fails there); runtime compilation was verified.
- Where the images and the spec differ, the spec wins.
- Commit messages carry no AI attribution. Check `git status` before each commit. Never push without asking.

## Review Focus

1. A device is unplugged, or Stop is pressed, while notes are held: they end at that moment and no key stays lit (Tasks 5, 9).
2. Packets still in a ring at Stop or Reset: they never appear after the next Start (Task 9).
3. Two identical controllers, or a port back with a new unique ID: settings are not mixed up; the name fallback applies only when unambiguous (Task 10).
4. NRPN out of order: LSB before MSB, interleaved channels, null parameter 127/127 (Task 4).
5. Timestamp 0 or in the future: treated as now, so trails have no negative or huge length (Task 3).

## File Structure

```
Sources/MidiWatchCore/      Model.swift, PacketRing.swift, CaptureSource.swift, UMPDecoder.swift, ParameterAssembler.swift, SysExAssembler.swift,
                            NoteTracker.swift, ClockTracker.swift, History.swift, PortState.swift, MonitorEngine.swift,
                            Settings.swift, ControllerNames.swift
Sources/MidiWatchCapture/   MIDISources.swift, MIDICapture.swift
Sources/MidiWatchLayout/    KeyboardLayout.swift, RollLayout.swift, BeatGrid.swift, KnobLayout.swift
Sources/MidiWatch/          App, Model/MonitorModel.swift, Metal/{Shaders,RollRenderer,RollView}.swift,
                            Views/{Sidebar,Canvas,Panel,Section,Knob,Indicators,Log,Filter}*.swift, Theme.swift
Tests/                      MidiWatchCoreTests, MidiWatchCaptureTests, MidiWatchLayoutTests, MidiWatchTests (renderer, model)
```

Core and Layout import neither CoreMIDI nor UI frameworks. Capture depends on Core; Layout on Core; app on all.

---

### Task 1: Skeleton and targets

**Files:** Create the skeleton in the project root; modify `Package.swift`, `.gitignore`.

- [ ] **Step 1:** Run the `new-macos-app` skill up to its step 5 (ask its questions; it needs the user). Minimum macOS 27, location = the current folder. `scaffold.py` refuses a non-empty folder, so render into a scratchpad folder and copy the files in without touching `docs/superpowers` and `docs/design`. Tell the user before choosing a public repo or website that `docs/` would then be public, including these documents.
- [ ] **Step 2:** Add targets `MidiWatchCapture`, `MidiWatchLayout`, and their test targets plus `MidiWatchTests`, as in File Structure.
- [ ] **Step 3:** Run `swift test`, `./build.sh debug`. Expected: pass, an app in `build/debug/MidiWatch.app`.
- [ ] **Step 4:** `git init -b main`, `git status`, commit `chore: app skeleton`. No push.

### Task 2: Messages and UMP decoding

**Files:** Create `Model.swift`, `UMPDecoder.swift`; test `UMPDecoderTests.swift`.

**Interfaces, produces:**

```swift
public struct PortID: Hashable, Codable, Sendable { public let rawValue: Int32 }
public struct ChannelKey: Hashable, Comparable, Sendable { public let group, channel: UInt8 }   // 0-based
public struct ControlValue: Equatable, Sendable { public let raw: UInt32; public let bits: UInt8; public var normalized: Double }
public enum ParameterID: Hashable, Sendable { case nrpn(UInt16), rpn(UInt16) }
public enum MessageKind: String, CaseIterable, Codable, Sendable {
  case notes, controllers, pitchBend, aftertouch, program, clock, transport, sysEx, other }
public enum MIDIMessage: Equatable, Sendable {
  case noteOn(ChannelKey, note: UInt8, velocity: ControlValue), noteOff(ChannelKey, note: UInt8, velocity: ControlValue)
  case polyPressure(ChannelKey, note: UInt8, ControlValue), channelPressure(ChannelKey, ControlValue)
  case controller(ChannelKey, number: UInt8, ControlValue), parameter(ChannelKey, ParameterID, ControlValue)
  case program(ChannelKey, UInt8), pitchBend(ChannelKey, ControlValue)
  case clock, start, continuePlay, stop, songPosition(UInt16), activeSensing
  case sysExFragment(group: UInt8, status: UInt8, bytes: [UInt8]), sysEx([UInt8]), other([UInt32]) 
  public var kind: MessageKind? ; public var channel: ChannelKey? }   // kind is nil for activeSensing
public struct RawPacket: Sendable { public var timestamp: UInt64; public var wordCount: UInt8; public var words: (UInt32, UInt32, UInt32, UInt32) }
public enum UMPDecoder { public static func decode(_ p: RawPacket) -> MIDIMessage? }              // nil: utility/NOOP
```

- [ ] **Step 1: Failing tests** (one `@Test` each; 1.0 unless noted):
  - `0x20903C64` -> `noteOn(ch 0, 60, raw 100 bits 7)`; `0x20903C00` -> `noteOff`.
  - Protocol 2.0 note on (type 4) with velocity 0 stays `noteOn`.
  - `0x21B74A58` -> group 1, channel 7, CC 74 = 88.
  - `0x20E00048` -> pitch bend raw 9216 (bits 14).
  - Type 4 registered/assignable controller -> `.parameter` with bits 32, index = bank * 128 + index.
  - `0x10F80000` clock, `FA` start, `FB` continue, `FC` stop, `FE` activeSensing (kind nil), `0x10F21000` -> song position 16 (LSB + MSB * 128).
  - Type 3 -> `sysExFragment`; type 0 -> nil; per-note controller and type 5 -> `.other` with all words.
  - `ControlValue(raw: 127, bits: 7).normalized == 1`.
- [ ] **Step 2:** Run `swift test --filter UMPDecoder`; expected FAIL.
- [ ] **Step 3:** Implement. **Step 4:** Run; expected PASS. **Step 5:** Commit `feat: decode UMP messages`.

### Task 3: Ring and CoreMIDI capture

**Files:** Create in Core `PacketRing.swift`, `CaptureSource.swift` (protocol, `MIDISourceInfo`, `clampTimestamp`); in Capture `MIDISources.swift`, `MIDICapture.swift`; tests `PacketRingTests.swift`, `MIDICaptureTests.swift`.

**Interfaces, produces:**

```swift
public final class PacketRing: @unchecked Sendable {          // single producer, single consumer
  public init(capacity: Int = 32_768)                         // power of two
  public func push(_ p: RawPacket) -> Bool                    // false = full, increments lost
  public func drain(_ body: (RawPacket) -> Void) -> Int
  public func discardAll() ; public var lost: Int { get } }
public struct MIDISourceInfo: Identifiable, Hashable, Sendable {
  public let id: PortID; public let portName, deviceName: String; public let isOnline: Bool }
public enum MIDISources { public static func all() -> [MIDISourceInfo] }
public protocol CaptureSource: AnyObject, Sendable {
  func connect(_ port: PortID) throws -> PacketRing; func disconnect(_ port: PortID); func disconnectAll() }
public final class MIDICapture: CaptureSource { public init(onSetupChanged: @escaping @Sendable () -> Void) }
public func clampTimestamp(_ t: UInt64, now: UInt64) -> UInt64
```

Atomics from `Synchronization`; a preallocated buffer. One packet in an event list may hold several UMPs: split by message type into one `RawPacket` each. Two input ports (1.0, 2.0); connect each source to the one matching its protocol, reconnect if the property changes. `MIDIPortConnectSource`'s refCon is an unretained pointer to the ring; release a ring only after disconnecting.

- [ ] **Step 1: Failing tests:** order kept over 100,000 items between two threads; full ring returns false and `lost == 1`; capacity holds 20,000 packets (2 s at 10,000/s); `discardAll` empties; `clampTimestamp(0, now: 5) == 5`, `clampTimestamp(9, now: 5) == 5`, `clampTimestamp(3, now: 5) == 3`.
- [ ] **Step 2:** Loopback test: create a virtual source, send 10,000 numbered note and CC messages through `MIDIReceivedEventList`, some batched several UMPs per packet; assert all arrive in order, unconverted, `lost == 0`. Also a 2.0 virtual source whose 32-bit value arrives unchanged.
- [ ] **Step 3:** Run; expected FAIL. **Step 4:** Implement. **Step 5:** Run; expected PASS. Commit `feat: lossless MIDI capture`.

### Task 4: Parameter and SysEx assembly

**Files:** Create `ParameterAssembler.swift`, `SysExAssembler.swift`; tests.

**Interfaces, produces:** `struct ParameterAssembler { mutating func feed(_ m: MIDIMessage) -> MIDIMessage? }` returns `.parameter` (bits 14) when composed; `isParameterController(_:) -> Bool` tells whether the raw CC is hidden from knobs. `struct SysExAssembler { mutating func feed(_ m: MIDIMessage) -> [UInt8]? }`.

- [ ] **Step 1: Failing tests:** 99=0, 98=123, 6=3, 38=72 ends as `.nrpn(123)` = 456; an update after 6 alone gives MSB * 128; 38 before 6 combines; 96/97 change by one; RPN 101/100; 127/127 selects nothing and a following CC 6 is an ordinary CC; interleaved channels do not mix; CC 6 with nothing selected is ordinary. SysEx: fragments start/continue/end joined; a new start drops an unfinished one; interleaved groups do not mix.
- [ ] **Step 2:** Run, FAIL. **Step 3:** Implement. **Step 4:** Run, PASS. **Step 5:** Commit `feat: assemble NRPN, RPN and SysEx`.

### Task 5: Notes

**Files:** Create `NoteTracker.swift`; test.

**Interfaces, produces:**

```swift
public struct NoteSpan: Equatable, Sendable { public let note: UInt8; public let channel: ChannelKey
  public let velocity: Double; public let start: Double; public var end: Double? }   // seconds
public struct NoteTracker: Sendable {
  public mutating func noteOn(_ c: ChannelKey, _ n: UInt8, velocity: Double, at: Double)
  public mutating func noteOff(_ c: ChannelKey, _ n: UInt8, at: Double)
  public mutating func endAll(_ c: ChannelKey? = nil, at: Double)
  public func sounding(_ c: ChannelKey? = nil) -> [NoteSpan]
  public func spans(in r: ClosedRange<Double>, channel: ChannelKey? = nil) -> [NoteSpan]
  public mutating func prune(before: Double) }
```

Spans in chunks of 512 so that a window query never copies the whole history.

- [ ] **Step 1: Failing tests:** gate length; repeated note on closes the earlier span; note off without note on ignored; `endAll` closes everything at the given time; same note on two channels is independent; a long held note that began before the window is returned; prune keeps open spans; `spans(in:)` over 50,000 spans returns only the window.
- [ ] **Step 2-5:** FAIL, implement, PASS, commit `feat: track notes`.

### Task 6: Clock, transport and grid time

**Files:** Create `ClockTracker.swift`; test.

**Interfaces, produces:** `struct ClockTracker { mutating func tick(at: Double); mutating func start(at:); mutating func continuePlay(at:); mutating func stop(at:); mutating func songPosition(_ p: UInt16); func bpm(now: Double) -> Double?; func isRunning(now: Double) -> Bool; func beatFlash(now: Double) -> Bool; var transport: Transport; var position: (bar: Int, beat: Int)?; func beats(in: ClosedRange<Double>) -> [(time: Double, isBar: Bool)] }`, `enum Transport { case none, playing, stopped }`.

- [ ] **Step 1: Failing tests:** 24 ticks per beat at 120 -> 120.0; jittered ticks +-1 ms stay within 0.5 BPM; nil before 25 ticks; running ends 1 s after the last tick; a gap does not skew later BPM; start resets to bar 1 beat 1 and counts 4/4; continue keeps the position; song position 16 -> bar 2 beat 1; stop keeps clock running.
- [ ] **Step 2-5:** FAIL, implement, PASS, commit `feat: clock and transport`.

### Task 7: History and log

**Files:** Create `History.swift`; test.

**Interfaces, produces:** `struct LogEntry { let id: Int; let time: Double; let message: MIDIMessage; let rawIDs: [Int]; let isGap: Bool }`, `struct History { init(maxMessages: Int = 100_000, maxSysExBytes: Int = 16 << 20); mutating func append(...) ; func entries(matching: Set<MessageKind>, limit: Int, before id: Int?) -> [LogEntry]; var oldestTime: Double? }`.

- [ ] **Step 1: Failing tests:** 100,001st message drops the oldest; clock and Active Sensing never stored; SysEx over 16 MB drops the oldest SysEx content but keeps its line with the length; a composed NRPN line references its raw CCs; paging with `before`; a gap entry; filter returns history again after re-enabling a kind.
- [ ] **Step 2-5:** FAIL, implement (circular buffer), PASS, commit `feat: bounded history`.

### Task 8: Port state

**Files:** Create `PortState.swift`, `ControllerNames.swift`; test.

**Interfaces, consumes** Tasks 2, 4-7. **Produces:**

```swift
public struct KnobKey: Hashable, Sendable { public let channel: ChannelKey; public let control: Control }  // .cc(UInt8) | .parameter(ParameterID)
public struct KnobState: Sendable { public let key: KnobKey; public var value: ControlValue; public var lastMoved: Double }
public struct ChannelState: Sendable { public var knobs: [KnobState]; public var pitchBend: ControlValue?
  public var pressure: ControlValue?; public var polyPressure: [UInt8: ControlValue]; public var program: UInt8?; public var lastActivity: Double }
public struct PortState: Sendable {
  public var channels: [ChannelKey: ChannelState]; public var notes: NoteTracker; public var clock: ClockTracker; public var history: History
  public var seenKinds: [MessageKind: Double]; public var lost: Int
  public mutating func apply(_ p: RawPacket, seconds: Double)
  public mutating func endAllNotes(at: Double) }
public enum ControllerNames { public static func standard(_ cc: UInt8) -> String? }   // 74 -> "Brightness"
```

- [ ] **Step 1: Failing tests:** a CC creates a knob; the same CC on two channels gives two knobs; NRPN makes one knob and no knobs for 99/98/6/38; knobs sorted by number; CC 120 and 123 end the channel's notes only; CC 64 does not extend a note; Active Sensing leaves the state empty; notes pruned together with the history; `group` distinguishes channels.
- [ ] **Step 2-5:** FAIL, implement, PASS, commit `feat: port state`.

### Task 9: Monitor engine

**Files:** Create `MonitorEngine.swift`; tests in `MidiWatchCaptureTests` (with a fake and with virtual sources).

**Interfaces, produces:**

```swift
public final class MonitorEngine: Sendable {
  public init(capture: any CaptureSource)
  public func setSelection(_ ports: Set<PortID>) ; public func start() ; public func stop() ; public func reset()
  public func portDisappeared(_ p: PortID) ; public func portReappeared(_ p: PortID)
  public var isRunning: Bool { get }
  public func summaries() -> [PortSummary]                   // cheap, per frame
  public func read<T>(_ p: PortID, _ body: (PortState) -> T) -> T?   // short lock, no copy of history
}
public struct PortSummary: Sendable { public let id: PortID; public let version: Int; public let lastActivity: Double; public let firstSeen: Double?; public let isOnline: Bool; public let lost: Int }
```

The engine is in Core and does not import CoreMIDI. A dedicated thread polls every 2 ms; state behind a `Mutex` per port; it is never held while drawing.

- [ ] **Step 1: Failing tests:** messages reach state; stop ends held notes and later packets are ignored; packets left in the ring at stop or reset never appear after start; reset empties state and keeps running if it ran; restart adds a gap entry; disappearance ends notes and dims (`isOnline`), reappearance reconnects; deselecting a port disconnects it; overflow appears as `lost`.
- [ ] **Step 2: Load test:** 16 virtual sources at 1,000 messages/s for 10 s plus one 10,000 messages/s burst, with the main thread blocked for 5 s: all sequence numbers present, `lost == 0` on every port.
- [ ] **Step 3-5:** FAIL, implement, PASS, commit `feat: monitor engine`.

### Task 10: Settings and view model

**Files:** Create `Settings.swift` (Core), `Model/MonitorModel.swift` (app); tests.

**Interfaces, produces:** `struct PortSettings: Codable { var displayName: String?; var enabledKinds: Set<MessageKind>; var isMuted, isHidden: Bool; var sections: [String: SectionSettings]; var controlNames: [String: String] }`, `struct SectionSettings { var isMuted, isHidden: Bool?; var rollOpen: Bool; var view: RollOrientation; var window: Double; var range: KeyRange }` (`isHidden` nil = automatic), `enum RollOrientation { case rising, leftToRight }`, `enum KeyRange { case automatic, full88, full128 }`, `struct AppSettings { selectedPorts; sidebarVisible; followActivity; keepDisplayAwake = false; mainClock: PortID?; subscript(PortID) }` with `func resolve(_ source: MIDISourceInfo, among all: [MIDISourceInfo]) -> PortID?`. `@MainActor @Observable final class MonitorModel` with `panels`, `start()`, `stop()`, `reset()`, refreshed by a display link only when a `version` changed.

- [ ] **Step 1: Failing tests:** round trip; name fallback when exactly one saved port of that name is absent and one new port has it; two identical controllers never swap; launch state is stopped with the selection restored; sidebar visible on first launch, then remembered; main clock defaults to the first port with a clock; a panel appears only with an enabled kind; all kinds filtered -> no panel but activity in the port list; All hidden with one channel, shown with the second, untouched after the user set it; muting a channel leaves All live; a muted view keeps its last values and is correct at once after unmute.
- [ ] **Step 2-5:** FAIL, implement (JSON in Application Support, written atomically, defaults on a damaged file), PASS, commit `feat: settings and view model`.

### Task 11: Layout

**Files:** Create the four Layout files; tests.

**Interfaces, produces:** `KeyboardLayout(range: ClosedRange<UInt8>, size: CGSize, orientation:)` with `rect(for note:) -> CGRect`, `isBlack`; `autoRange(played: ClosedRange<UInt8>) -> ClosedRange<UInt8>` (whole octaves, minimum two); `RollLayout(...).trails(spans:now:) -> [TrailRect]` (`rect`, `channel`, `brightness`); `BeatGrid.lines(clock:window:)`; `KnobLayout.angle(_ normalized: Double) -> Double` over 270 degrees; stripes for one key on several channels.

- [ ] **Step 1: Failing tests:** rising: a held trail touches the keys, a finished one has detached by exactly the time since note off; left to right: now at the right edge, keys on the left, pitch aligned with the key rects; length proportional to gate; brightness = velocity with a floor of 0.2; window 2-32 s clamped; seconds grid without a clock, beats with; 0.5 -> 12 o'clock; two channels on one key give two stripes; the 128 and 88 ranges.
- [ ] **Step 2-5:** FAIL, implement, PASS, commit `feat: layout`.

### Task 12: Metal renderer

**Files:** Create `Metal/Shaders.swift`, `RollRenderer.swift`, `RollView.swift`, `Theme.swift`; test `RollRendererTests.swift`.

**Interfaces, produces:** `final class RollRenderer { init(device: MTLDevice) throws; func draw(_ scene: RollScene, into: MTLTexture, commandBuffer:) }`, `struct RollScene` (keys, trails, grid lines, size, scale), `struct RollView: NSViewRepresentable`. One instanced rounded-rect pipeline with glow; note and beat labels as a SwiftUI overlay. Pause drawing when nothing moves. Colours from the README: background `#10151B`, panels `#1A222C`, accent `#5DDBBD`, the 16 channel colours of direction 1.

- [ ] **Step 1: Failing tests (offscreen):** shader source compiles; a full-velocity trail's centre pixel has the channel colour; velocity 0.3 is darker than 1.0; a split key shows both colours; the empty scene is the background; drawing 5,000 trails takes under 4 ms GPU time.
- [ ] **Step 2-5:** FAIL, implement, PASS, commit `feat: Metal renderer`. If Metal is unavailable, show a text message instead of crashing.

### Task 13: Window, Ports panel, canvas

**Files:** Create sidebar and canvas views; modify App and ContentView.

- [ ] **Step 1:** `NavigationSplitView` with a hideable Ports sidebar (toolbar toggle, standard shortcut, remembered). Groups by device with a tri-state checkbox, port checkboxes, rename, activity lamp, filter button.
- [ ] **Step 2:** Toolbar: Start, Stop, Reset, Follow activity, main clock menu. Settings window: keep display awake (off by default; `ProcessInfo.beginActivity` with `.idleDisplaySleepDisabled`, only while monitoring).
- [ ] **Step 3:** Canvas: adaptive grid with stable panel order (first seen), scrolling, hidden panels as strips at the bottom with a lamp; empty state with a Start hint; Follow activity scrolls to the most recently active panel, at most once per second, not while the user scrolls.
- [ ] **Step 4:** Tests for panel order, follow throttling and group selection in `MonitorModel`. Run `swift test`; PASS.
- [ ] **Step 5:** Build, launch by full path, screenshot the window by its PID with virtual test sources; compare with `direction-1-ui.png`; commit `feat: window, ports and canvas`.

### Task 14: Panels and sections

**Files:** Create panel, section, knob, indicator, log and filter views.

- [ ] **Step 1:** Header: name, clock lamp (blinks on the beat) and BPM with one decimal, transport, lost count if > 0, filter, log, mute, hide; dimmed when offline.
- [ ] **Step 2:** Sections stacked: All, then channels; keyboard; roll toggle, orientation, window and range menus; per-channel colour; scroll back in the roll after Stop.
- [ ] **Step 3:** Knobs with number, name (editable), large value, full frame on the last moved; pitch bend, aftertouch, program indicators.
- [ ] **Step 4:** Log: time, channel, number, value; NRPN rows expand to raw CCs; SysEx with length and hex; follows the end unless scrolled; loads in pages.
- [ ] **Step 5:** Accessibility labels and values for lamps, knobs and transport. Tests for value formatting (pitch bend 9216 -> `+1024`, 2.0 values in native resolution, group shown only if more than one).
- [ ] **Step 6:** `swift test`, launch, screenshots of every state (muted, hidden, filtered, offline, both roll views); commit `feat: panels and sections`.

### Task 15: Icon

- [ ] **Step 1:** Ask Codex to clean up `docs/design/direction-1-icon.png` (even key shapes; opaque, full-bleed 1024 x 1024); show it to the user for approval.
- [ ] **Step 2:** Replace the skeleton's `iconutil` step with `actool` from an Icon Composer document, as in `../devpulse/build.sh` lines 101-136, and set `CFBundleIconName`.
- [ ] **Step 3:** Build; check `Assets.car` is in the bundle and the Finder icon has no white frame; commit `feat: app icon`.

### Task 16: Proof and handover

- [ ] **Step 1:** Add `scripts/virtual-sources.swift` that creates virtual sources playing the spec's scenario (notes on several channels, CC, NRPN, clock, SysEx). It only creates virtual sources; it never opens a destination.
- [ ] **Step 2:** Release build: 10 open rolls at 4K for 60 s; record frame times. Target 60 fps. Report the measured number, also if it fails.
- [ ] **Step 3:** Repeat the Task 9 load test against the running release app with the window in front; `lost` must be 0.
- [ ] **Step 4:** Write `docs/studio-checklist.md` for the studio Mac: macOS 27, mioXL ports visible, Hapax notes and clock, MIDI Cake, TEO-5 filter in CC and in NRPN mode, a USB controller with its editor open, unplug and replug.
- [ ] **Step 5:** README, CHANGELOG, then ask the user before `./build.sh dist` (signing and notarization upload the app to Apple) and before any push.
