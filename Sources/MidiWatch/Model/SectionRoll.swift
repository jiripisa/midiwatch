import MidiWatchCore
import MidiWatchLayout

extension SectionModel {
    /// The keys it shows. A range that is set does not change with the notes.
    var range: RollRange {
        settings.range == .automatic ? settings.range.shown(playedOctaves) : settings.range.shown(PlayedOctaves())
    }
}

extension MonitorModel {

    /// Whether time moves in a section: monitoring runs, and neither it nor its panel is muted.
    func isLive(_ section: SectionModel, of panel: PanelModel) -> Bool {
        isRunning && !panel.settings.isMuted && !section.settings.isMuted
    }

    /// Whether a section is muted or offline.
    func isDimmed(_ section: SectionModel, of panel: PanelModel) -> Bool {
        !panel.isOnline || panel.settings.isMuted || section.settings.isMuted
    }

    /// What the keyboard and the roll of a section show now; for each frame.
    func rollInputs(_ section: SectionModel, of panel: PanelModel) -> RollInputs {
        let settings = section.settings
        let time = displayTime(section)
        // A keyboard alone shows the keys of now.
        let scrollBack = settings.rollOpen ? section.scrollBack : 0
        return RollInputs(
            source: section.roll,
            keys: scrollBack > 0 ? [] : section.content.keys,
            isRollOpen: settings.rollOpen,
            orientation: settings.view,
            window: settings.window,
            range: section.range,
            grid: time.grid,
            now: time.now,
            // Before the first note there is nothing to show, which begins now.
            origin: section.content.firstNote ?? time.now,
            scrollBack: scrollBack,
            dim: isDimmed(section, of: panel) ? Theme.dimmed : 1,
            isLive: isLive(section, of: panel)
        )
    }
}
