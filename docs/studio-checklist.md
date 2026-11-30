# Studio checklist

To try MidiWatch on the studio Mac with the real devices. It takes about an hour, plus the hour of
step 20. MidiWatch only listens: it never sends MIDI to any device. Write down what you see where a
box stays empty. A "lost" label or a "Not connected" label on a panel or in the Ports list is always
a finding. Start monitoring with the Start button; it never starts by itself.

**Before**

1. Open the Apple menu, About This Mac. *See:* macOS 27. [ ]
2. Install MidiWatch from its DMG and open it. *See:* the Ports list at the left, an empty canvas,
   the Start button off, no panel. [ ]
3. Look through the Ports list. *See:* the mioXL's ports grouped under it, each USB controller, and
   nothing selected. Double-click a port to give it a name such as "TEO-5". [ ]
4. Select the ports you use and press Start. *See:* the canvas stays empty until the first message. [ ]

**Devices**

5. Play a Hapax pattern with notes on several channels. *See:* a panel appears with its first note;
   keys and trails in a colour for each channel, All with all of them, velocities as brightness. [ ]
6. Start, stop and continue the Hapax clock at a tempo you know. *See:* the tempo you set, within
   0.1 and steady, from a few beats after the clock began; the lamp on the beat, the play and stop
   symbols. Change the tempo. *See:* the new one within two beats. Open two rolls. *See:* both grids
   agree. [ ]
7. Play the MIDI Cake. *See:* the same notes and gates as on the device, on its own panel. [ ]
8. With the TEO-5 sending CC, turn its filter. *See:* a "CC" knob with the number in the TEO-5's
   manual moves with the hardware knob, and ends on the same value. [ ]
9. With the TEO-5 sending NRPN, if you use that mode, turn the filter. *See:* one knob "NRPN ..." with
   a fine value, not separate CC 99, 98, 6 and 38 knobs; in the log, a composed line that opens into
   its raw CCs. [ ]
10. With a USB controller's editor open (do not save anything in it), move each control. *See:* what
    it sends arrives while the editor is open too, with no "Not connected". [ ]
11. Filter out Clock in one panel, and Notes in another. *See:* they vanish; turn them on again.
    *See:* the history is back. Mute and Hide a panel, then undo. *See:* it is right at once. [ ]
12. Turn on Follow activity and play devices that are out of sight. *See:* the canvas scrolls to them;
    scroll by hand. *See:* it waits 2 s before it scrolls by itself again. [ ]
13. Open a log with a real mouse, then with a trackpad. Scroll up. *See:* it stays where you are while
    new lines come. Scroll to the end. *See:* it follows again. [ ]

**Interruptions (while monitoring; hold a note when you can)**

14. Unplug the USB cable of the mioXL or a controller, wait 5 s, plug it in again. *See:* its panel
    dims, the held note ends, the panel goes on by itself with the same name and settings, and the
    log shows an "Interruption" line. A device whose ports stay in the Ports list while it is
    unplugged (dimmed there) does the same. If you unplug it in the middle of a SysEx dump, the log
    has a line "SysEx, unfinished". [ ]
15. Quit the mioXL's editor and open it again. *See:* nothing changes, or a short "Interruption" and
    then messages again. [ ]
16. Quit other MIDI applications, then run `killall MIDIServer` in Terminal (the system starts it
    again). *See:* as in step 14; no crash. If nothing comes back after 30 s, write it down and quit
    and open MidiWatch. [ ]
17. Unplug a USB controller and plug it into another USB port. *See:* the same panel goes on with its
    name and settings. Known limit: if macOS lists it under a changed device name with a new ID, it
    is a new port and must be selected again. [ ]
18. Known limit, only to see it, if a device of yours can be switched between MIDI 1.0 and 2.0 (skip
    it if that is a stored setting you do not want to change): switch it while it plays. Messages of
    the moment of the change are dropped by CoreMIDI; the rest goes on, after an "Interruption". [ ]

**Long run and the Mac**

19. Let the display sleep (do not turn on "Keep display awake while monitoring" for this), wake it,
    then put the Mac to sleep for a minute with the Apple menu and wake it. *See:* monitoring goes on
    after each; after the Mac's sleep the devices' ports come back by themselves, perhaps with an
    "Interruption". (By itself the Mac does not go to sleep while MidiWatch monitors.) [ ]
20. App Nap. The counters are compared with the virtual sources, so this needs the Xcode command
    line tools (`xcode-select --install`) and a clone of MidiWatch's repository; go into its folder in
    Terminal (`cd`). Quit MidiWatch, then:
    `open --env MIDIWATCH_FRAME_LOG="$HOME/midiwatch-log" /Applications/MidiWatch.app`
    Run `swift scripts/virtual-sources.swift scenario 20` once, select the four "Virtual" ports while
    it runs, and let it end; they stay selected. Now press Start, and run
    `swift scripts/virtual-sources.swift scenario 3600`. Hide MidiWatch (Cmd-H) until the script has printed
    its numbers (an hour). Show MidiWatch again and quit it. *See:* for each of the four ports,
    `midiwatch-log/summary.txt` in your home folder has, "in the log" plus "left it", as many messages
    as the script printed without its clock, and "0 lost". [ ]
21. VoiceOver (Cmd-F5): move into a panel. *See:* it reads the port's name, its state, the
    sections, the controls and the knobs' values in words. Turn VoiceOver off again. [ ]
22. Quit MidiWatch and open it again. *See:* your selection and names are there, and monitoring is
    off until you press Start. [ ]

Result: ___ of 22. Remarks:
