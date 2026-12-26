# Changelog

## 0.1.1 — 2026-12-26

- The Ports list shows only the ports that are there. A selected port whose device is away stays selected and is monitored again when the device is back.

## 0.1.0 — 2026-11-30

- Monitor any number of MIDI ports at once, real and virtual, MIDI 1.0 and 2.0. Nothing is sent.
- Panels appear with a port's first message and can be muted, hidden and filtered by message type.
- Sections for each channel and for all channels together, with lit keys in the proportions of a real piano.
- Piano rolls with sharp-edged trails, upwards or left to right, over 2 to 32 s, with a beat grid from the main clock. Left to right, the roll fills from the keys and scrolls once it is full.
- Knobs for controllers, NRPN and RPN, which you can name; indicators for pitch bend, aftertouch and program change.
- A steady tempo, measured over four beats, beat lamp and transport of each clock.
- A log of each port with the raw messages behind composed lines, SysEx content, and the names of system messages.
- The log says what is missing: "Interruption" where a device was away or monitoring was stopped, how many messages were lost where they came faster than they could be taken in, and SysEx that did not complete.
- A device that was unplugged goes on by itself when it is back.
- While monitoring, the Mac does not go to sleep by itself; the display can be kept awake, too.
- Follow activity scrolls to what happens, and a list of the ports lets you select, name and filter them.
- If saved settings cannot be used, the app says so and where they are kept.
