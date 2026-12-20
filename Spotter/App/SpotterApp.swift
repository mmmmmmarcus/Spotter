import SwiftUI

@main
enum SpotterBootstrap {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().first == UpdateInstaller.argument {
            exit(UpdateInstaller.run(arguments: CommandLine.arguments))
        }
        SpotterApp.main()
    }
}

struct SpotterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // Spotter has no menu-bar icon of its own; this empty scene exists only to carry the app menu's commands.
    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { AppCore.shared.showSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
                CommandGroup(after: .appInfo) {
                    Button("Capture Screenshot") {
                        AppCore.shared.plugins.perform(.captureScreenshot)
                    }
                }
            }
    }
}
