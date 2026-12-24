import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: MainWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        mainWindow = MainWindowController(actions: AppActions())
        if AppEnvironment.isDemo { registerMainWindowScenes() }
        if AppEnvironment.isDemo { DemoHarness.run(mainWindow: mainWindow) }
    }
}
