import Testing
@testable import MidiWatchCore

@Suite("MidiWatchCore")
struct MidiWatchCoreTests {

    @Test("Greeting names the app")
    func greetingNamesTheApp() {
        #expect(MidiWatchCore.greeting(appName: "MidiWatch") == "Welcome to MidiWatch")
    }
}
