import CoreMIDI
import Foundation

/// The thread on which CoreMIDI delivers its notifications.
///
/// CoreMIDI delivers all notifications of a process, to every client, through the run loop of the
/// thread that used CoreMIDI first; listing the sources is enough to be that thread. (Measured on
/// macOS 27.2. The header promises "a thread chosen by the implementation" for
/// `MIDIClientCreateWithBlock`.) If that is a thread of Swift concurrency or of a dispatch queue,
/// which has no run loop, no notification ever arrives; if it is the main thread, they wait while
/// it is busy. So everything in this module that uses CoreMIDI starts this thread first.
enum MIDINotifications {

    static func startThread() { _ = isStarted }

    private static let isStarted: Bool = {
        let isBound = DispatchSemaphore(value: 0)
        let thread = Thread {
            // A run loop without any source would return at once.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            _ = MIDIGetNumberOfSources()
            isBound.signal()
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        thread.name = "MidiWatch MIDI notifications"
        thread.qualityOfService = .userInitiated
        thread.start()
        isBound.wait()
        return true
    }()
}
