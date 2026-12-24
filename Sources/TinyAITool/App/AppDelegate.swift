import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: MainWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        mainWindow = MainWindowController(actions: AppActions())
        registerMarkdownScenes()
        if AppEnvironment.isDemo { DemoHarness.run(mainWindow: mainWindow) }
    }
}
