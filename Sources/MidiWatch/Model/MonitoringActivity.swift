import Foundation

/// Keeps the system from slowing the app down while it monitors: App Nap would stall the engine,
/// and messages would be lost. The display and the system may still go to sleep.
@MainActor
final class MonitoringActivity {

    private let begin: (ProcessInfo.ActivityOptions) -> any NSObjectProtocol
    private let end: (any NSObjectProtocol) -> Void
    private var token: (any NSObjectProtocol)?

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
    var isOn: Bool {
        get { token != nil }
        set {
            if newValue, token == nil {
                token = begin([.userInitiatedAllowingIdleSystemSleep, .latencyCritical])
            } else if !newValue, let token {
                end(token)
                self.token = nil
            }
        }
    }
}
