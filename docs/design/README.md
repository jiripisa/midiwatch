# MidiWatch visual directions

Three original proposals for the approved spec; no app code or spec changes. All use a native toolbar, device sidebar, system-material navigation, SF Pro/SF Mono typography and SF Symbols as implementation targets. Channel palettes below run **1–16**, in order; hex values are design targets.

## 1 — Night Signal

A quiet charcoal observatory makes incoming notes luminous and immediately visible. Large keyboards and bold arc knobs support distance viewing, while an adjacent log supports investigation.

**Arrangement:** Tall Hapax left; MIDI Cake above TEO-5 right; Faderfox strip below. Spacious density, chunky ivory keys, crisp glowing trails, large circular dials.

**Background:** #10151B; panels #1A222C. **Accent:** #5DDBBD.

**Channels:** #5DDBBD #F2B85D #69B8FF #F27D97 #A6D96A #DF98E8 #67D9E8 #EE936B #91A6FF #B7A0FF #D6D36C #82C5A2 #EA92C0 #B3C4D8 #C9A078 #F0D7AE.

**Best:** Always-on studio overview, with a nearby detective view. **Weakness:** Large controls reduce simultaneous port capacity.

[Window](direction-1-ui.png) · [Icon](direction-1-icon.png)

## 2 — Paper Trace

A light instrument folio presents activity as precise marks on porcelain. Broad timing views and aligned values favour close inspection, with strong headings and coloured notes carrying the overview.

**Arrangement:** Full-width Hapax, MIDI Cake and TEO-5 rows; Faderfox strip last. Dense, shallow outlined keyboards, restrained rectangular trails, fine needle dials; TEO-5 log beside its controls.

**Background:** #F5F3ED; panels #FFFEFA. **Accent:** #3858B8.

**Channels:** #3858B8 #B76A12 #007C83 #B44552 #627B23 #7153AA #2375A1 #B95C2E #52679A #A33C85 #887113 #35785D #985C75 #536B76 #80614A #777B42.

**Best:** Timing comparison and detailed troubleshooting in daylight. **Weakness:** Pale trails and compact controls lose visibility across a dim studio.

[Window](direction-2-ui.png) · [Icon](direction-2-icon.png)

## 3 — Signal Columns

A petroleum instrument wall gives each port a persistent vertical territory. Large readouts expose the last control movement while tall note views remain visible alongside it.

**Arrangement:** TEO-5, Hapax and MIDI Cake columns; Faderfox strip underneath. Medium density, dark inset keys, narrow luminous trails, vertically stacked rotary controls and an integrated log.

**Background:** #10262C; panels #17343A. **Accent:** #FF826C.

**Channels:** #6AD7F0 #FF826C #91CF9A #B9A4EB #E9A6C2 #A9CD74 #7CB7E8 #D99D68 #82C9B5 #EBCB68 #CAACE0 #F0A39A #9FBEE0 #C7C29A #A9D9D0 #D5B3A0.

**Best:** Spotting controller changes without losing the ensemble. **Weakness:** Narrow columns constrain horizontal history and log width.

[Window](direction-3-ui.png) · [Icon](direction-3-icon.png)

## Image audit

All six were visually inspected; corrections used 2/1/1 UI regenerations. Icons have opaque square edges, no tile borders, and remain recognizable at 32 px.

Remaining inaccuracies: note patterns differ; some lit keys do not align with held trails; keyboard geometry and knob angles remain schematic. Directions 1–2 have ambiguous beat scales. Section activity lamps, idle-port clock/transport indicators, main-clock selection and keyboard-range controls are omitted. Native materials, glyphs and fonts are approximations; colours are not calibrated.

Maximum resolution was requested; the tool returned 1536×1024 UI images. Icons were resampled to 1024×1024. [Prompts](prompts.json) record built-in generation and corrections.

