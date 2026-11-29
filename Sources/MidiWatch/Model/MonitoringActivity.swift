import Foundation

/// Keeps the system from slowing the app down while it monitors: App Nap would stall the engine,
/// and messages would be lost. The system may still go to sleep, and the display too, unless
/// `keepsDisplayAwake`.
@MainActor
final class MonitoringActivity {

    private let begin: (ProcessInfo.ActivityOptions) -> any NSObjectProtocol
    private let end: (any NSObjectProtocol) -> Void
    private var monitoring: (any NSObjectProtocol)?
    private var display: (any NSObjectProtocol)?

    init(
        begin: @escaping (ProcessInfo.ActivityOptions) -> any NSObjectProtocol,
        end: @escaping (any NSObjectProtocol) -> Void
    ) {
        self.begin = begin
        self.end = end
    }

    /// The system's activity.
    convenience init() {
        self.init(
            begin: { ProcessInfo.processInfo.beginActivity(options: $0, reason: "Monitoring MIDI") },
            end: { ProcessInfo.processInfo.endActivity($0) }
        )
    }

    /// Whether monitoring is on.
    var isOn = false {
        didSet { update() }
    }

    /// Whether the display stays awake while monitoring is on.
    var keepsDisplayAwake = false {
        didSet { update() }
    }

    private func update() {
        hold(&monitoring, isOn, [.userInitiatedAllowingIdleSystemSleep, .latencyCritical])
        hold(&display, isOn && keepsDisplayAwake, .idleDisplaySleepDisabled)
    }

    private func hold(_ token: inout (any NSObjectProtocol)?, _ isHeld: Bool, _ options: ProcessInfo.ActivityOptions) {
        if isHeld, token == nil {
            token = begin(options)
        } else if !isHeld, let held = token {
            end(held)
            token = nil
        }
    }
}
