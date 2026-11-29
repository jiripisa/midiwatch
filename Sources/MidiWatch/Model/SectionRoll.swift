import MidiWatchCore
import MidiWatchLayout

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
        // A keyboard alone shows the keys of now, and lies.
        let scrollBack = settings.rollOpen ? section.scrollBack : 0
        return RollInputs(
            source: section.roll,
            keys: scrollBack > 0 ? [] : section.content.keys,
            isRollOpen: settings.rollOpen,
            orientation: settings.rollOpen ? settings.view : .rising,
            window: settings.window,
            keyRange: settings.range.notes(played: section.playedNotes),
            grid: time.grid,
            now: time.now,
            scrollBack: scrollBack,
            dim: isDimmed(section, of: panel) ? Theme.dimmed : 1,
            isLive: isLive(section, of: panel)
        )
    }
}
